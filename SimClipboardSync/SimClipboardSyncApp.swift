//
//  SimClipboardSyncApp.swift
//  SimClipboardSync
//
//  Created by Amr Mohamed on 30/03/2026.
//  Fixed by Gesbert Denis on 2026-03-31 - UTF-8 encoding consistency
//

import SwiftUI

@main
struct SimClipboardSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var clipboardMonitor = ClipboardMonitor()
    
    var body: some Scene {
        MenuBarExtra("SimPastboard", systemImage: menuBarIcon) {
            Toggle("Auto-Sync", isOn: $clipboardMonitor.isAutoSyncEnabled)
            
            if clipboardMonitor.isAutoSyncEnabled {
                Text("Syncing automatically...")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Divider()
            
            Button("Paste to Simulator") {
                pastToSimulator()
            }
            .disabled(clipboardMonitor.isAutoSyncEnabled)
            
            Button("Copy from Simulator") {
                copyFromSimulator()
            }
            .disabled(clipboardMonitor.isAutoSyncEnabled)
            
            Divider()
            
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("Q")
        }
    }
    
    private var menuBarIcon: String {
        clipboardMonitor.isAutoSyncEnabled
        ? "arrow.triangle.2.circlepath.doc.on.clipboard"
        : "document.on.document.fill"
    }
    
    private func pastToSimulator() {
        guard
            let string = NSPasteboard.general.string(forType: .string),
            !string.isEmpty
        else {
            return
        }
        
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "pbcopy", "booted"]
        
        // Ensure UTF-8 locale for the process
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANG"] = "en_US.UTF-8"
        process.environment = environment
        
        // Suppress kernel warnings to stderr
        process.standardError = FileHandle.nullDevice
        
        let pipe = Pipe()
        process.standardInput = pipe
        
        do {
            try process.run()
            if let data = string.data(using: .utf8) {
                pipe.fileHandleForWriting.write(data)
                pipe.fileHandleForWriting.closeFile()
            }
            process.waitUntilExit()
        } catch {
            print("Failed to sync: \(error)")
        }
    }
    
    private func copyFromSimulator() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "pbpaste", "booted"]
        
        // Ensure UTF-8 locale for the process
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANG"] = "en_US.UTF-8"
        process.environment = environment
        
        // Suppress kernel warnings to stderr
        process.standardError = FileHandle.nullDevice
        
        let pipe = Pipe()
        process.standardOutput = pipe
        
        do {
            try process.run()
            process.waitUntilExit()
            
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let string = String(data: data, encoding: .utf8), !string.isEmpty {
                // Atomic clipboard operation
                NSPasteboard.general.declareTypes([.string], owner: nil)
                NSPasteboard.general.setString(string, forType: .string)
            }
        } catch {
            print("Failed to copy: \(error)")
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide dock icon for menu bar only app
        NSApp.setActivationPolicy(.accessory)
    }
}
