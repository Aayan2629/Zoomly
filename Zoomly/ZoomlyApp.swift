// ZoomlyApp.swift
// ---------------------------------------------------------------------------
// The app's starting point (like main() in C). It creates:
//   - the main window (home screen → preview after you record)
//   - a menu bar icon, so you can stop recording without finding the window
// ---------------------------------------------------------------------------

import AppKit
import SwiftUI

@main
struct ZoomlyApp: App {
    @StateObject private var recorder = Recorder()

    var body: some Scene {
        WindowGroup("Zoomly") {
            ContentView()
                .environmentObject(recorder)
                .frame(minWidth: 760, minHeight: 540)
        }
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(recorder)
        } label: {
            Image(systemName: recorder.isRecording ? "record.circle.fill" : "record.circle")
        }
    }
}

/// The little menu under the menu bar icon.
struct MenuBarContent: View {
    @EnvironmentObject private var recorder: Recorder

    var body: some View {
        if recorder.isRecording {
            Button("Stop recording") { Task { await recorder.stop() } }
                .keyboardShortcut("s")
        } else {
            Button("Start recording") { Task { await recorder.start() } }
                .keyboardShortcut("r")
                .disabled(!Recorder.hasScreenPermission)
        }
        Divider()
        Button("Show Zoomly") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
        Button("Quit Zoomly") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension Recorder {
    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }
}

enum AppRelauncher {
    /// Quits and reopens Zoomly. macOS only applies a new Screen Recording
    /// permission after the app restarts, so this saves a trip to the Dock.
    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
