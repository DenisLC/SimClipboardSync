//
//  ClipboardMonitor.swift
//  SimClipboardSync
//
//  Created by Amr Mohamed on 30/03/2026.
//  Fixed by Gesbert Denis on 2026-03-31 - UTF-8 encoding, hash stability, atomic clipboard operations
//

import SwiftUI
import AppKit
import Combine
import CommonCrypto

@MainActor
class ClipboardMonitor: ObservableObject {
    @Published var isAutoSyncEnabled: Bool = false {
        didSet {
            if isAutoSyncEnabled {
                startMonitoring()
            } else {
                stopMonitoring()
            }
        }
    }
    
    private var macTimer: Timer?
    private var simTimer: Timer?
    
    private var lastMacChangeCount: Int = 0
    private var lastSyncedHash: String = ""
    private var lastSimHash: String = ""
    private var isSyncing: Bool = false
    
    init() {
        // Initialize with current Mac clipboard state
        lastMacChangeCount = NSPasteboard.general.changeCount
        if let content = NSPasteboard.general.string(forType: .string) {
            lastSyncedHash = sha256Hash(content)
        }
    }
    
    private func startMonitoring() {
        // Reset state
        lastMacChangeCount = NSPasteboard.general.changeCount
        if let content = NSPasteboard.general.string(forType: .string) {
            let hash = sha256Hash(content)
            lastSyncedHash = hash
            lastSimHash = hash
        }
        
        // Poll Mac clipboard every 0.5s (cheap)
        macTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor [self] in
                self.checkMacClipboard()
            }
        }
        
        // Poll Simulator clipboard every 1.0s (spawns simctl process)
        simTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor [self] in
                self.checkSimulatorClipboard()
            }
        }
    }
    
    private func stopMonitoring() {
        macTimer?.invalidate()
        macTimer = nil
        simTimer?.invalidate()
        simTimer = nil
    }
    
    private func checkMacClipboard() {
        let currentChangeCount = NSPasteboard.general.changeCount
        
        // Only proceed if clipboard has changed
        guard currentChangeCount != lastMacChangeCount else { return }
        lastMacChangeCount = currentChangeCount
        
        guard !isSyncing else { return }
        
        guard let content = NSPasteboard.general.string(forType: .string), !content.isEmpty else {
            return
        }
        
        let contentHash = sha256Hash(content)
        
        guard contentHash != lastSyncedHash else { return }
        
        // Sync to Simulator
        isSyncing = true
        syncToSimulator(content: content)
        lastSyncedHash = contentHash
        lastSimHash = contentHash  // Prevent re-detection from Simulator
        isSyncing = false
    }
    
    private func checkSimulatorClipboard() {
        guard !isSyncing else { return }
        
        guard let content = readFromSimulator(), !content.isEmpty else {
            return
        }
        
        let contentHash = sha256Hash(content)
        
        // Skip if unchanged
        guard contentHash != lastSimHash else { return }
        lastSimHash = contentHash
        
        // Skip if this is content we just synced (loop prevention)
        guard contentHash != lastSyncedHash else { return }
        
        // Sync to Mac (atomic operation)
        isSyncing = true
        setMacClipboard(content: content)
        lastMacChangeCount = NSPasteboard.general.changeCount
        lastSyncedHash = contentHash
        isSyncing = false
    }
    
    private func syncToSimulator(content: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "pbcopy", "booted"]
        
        // Ensure UTF-8 locale for the process
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANG"] = "en_US.UTF-8"
        process.environment = environment
        
        let pipe = Pipe()
        process.standardInput = pipe
        
        do {
            try process.run()
            if let data = content.data(using: .utf8) {
                pipe.fileHandleForWriting.write(data)
                pipe.fileHandleForWriting.closeFile()
            }
            process.waitUntilExit()
        } catch {
            print("Failed to sync to Simulator: \(error)")
        }
    }
    
    private func readFromSimulator() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "pbpaste", "booted"]
        
        // Ensure UTF-8 locale for the process
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANG"] = "en_US.UTF-8"
        process.environment = environment
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        
        do {
            try process.run()
            process.waitUntilExit()
            
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
    
    private func setMacClipboard(content: String) {
        // Atomic clipboard operation - declare once, don't clear first
        NSPasteboard.general.declareTypes([.string], owner: nil)
        NSPasteboard.general.setString(content, forType: .string)
    }
    
    /// Generate stable SHA256 hash for content comparison
    /// Using SHA256 instead of hashValue ensures consistency across runs
    private func sha256Hash(_ string: String) -> String {
        guard let data = string.data(using: .utf8) else { return "" }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        
#if os(macOS)
        data.withUnsafeBytes { buffer in
            _ = CC_SHA256(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
#endif
        
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }
}
