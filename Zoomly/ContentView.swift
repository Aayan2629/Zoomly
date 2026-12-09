// ContentView.swift
// ---------------------------------------------------------------------------
// The home screen:
//   1. A two-item permission checklist that updates live (no guessing whether it worked)
//   2. A big Record button (Stop while recording)
//   3. After a recording, it switches to the preview with auto zoom
// ---------------------------------------------------------------------------

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var recorder: Recorder
    @State private var opened: Recording?

    var body: some View {
        Group {
            if let recording = opened {
                PreviewView(recording: recording) { opened = nil }
                    .id(recording.id)
            } else {
                HomeView(openRecording: openRecording)
            }
        }
        // As soon as a recording finishes, show it.
        .onChange(of: recorder.lastRecording) { _, new in
            if let new { opened = new }
        }
    }

    private func openRecording() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.directoryURL = Recorder.recordingsFolder
        if panel.runModal() == .OK, let url = panel.url {
            opened = Recording.load(videoURL: url)
        }
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject private var recorder: Recorder
    var openRecording: () -> Void

    // Re-checked every second, so the ticks appear the moment you flip a switch.
    @State private var screenOK = Recorder.hasScreenPermission
    @State private var clicksOK = ClickTracker.hasPermission
    @State private var askedForScreen = false
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 84, height: 84)
                Text("Zoomly")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                Text("Record your screen. Every click zooms in by itself.")
                    .foregroundStyle(.secondary)
            }

            permissions

            recordButton

            if case let .failed(message) = recorder.state {
                Text(message)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            Button("Open a recording…", action: openRecording)
                .buttonStyle(.link)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(poll) { _ in
            screenOK = Recorder.hasScreenPermission
            clicksOK = ClickTracker.hasPermission
        }
    }

    // MARK: Permission checklist

    private var permissions: some View {
        VStack(spacing: 0) {
            PermissionRow(
                title: "Screen Recording",
                detail: "So Zoomly can record your screen.",
                granted: screenOK,
                actionTitle: askedForScreen ? "Reopen Zoomly" : "Allow"
            ) {
                if askedForScreen {
                    // macOS only applies this permission after a restart.
                    AppRelauncher.relaunch()
                } else {
                    Recorder.requestScreenPermission()
                    Recorder.openScreenSettings()
                    askedForScreen = true
                }
            }
            Divider().padding(.leading, 52)
            PermissionRow(
                title: "Input Monitoring",
                detail: "So the zoom knows where you click. Zoomly only sees clicks, never typing.",
                granted: clicksOK,
                actionTitle: "Allow"
            ) {
                ClickTracker.requestPermission()
                ClickTracker.openSettings()
            }
        }
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: 480)
    }

    // MARK: Record / Stop

    @ViewBuilder
    private var recordButton: some View {
        switch recorder.state {
        case .recording(let since):
            Button {
                Task { await recorder.stop() }
            } label: {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Label("Stop  \(Self.clock(context.date.timeIntervalSince(since)))", systemImage: "stop.fill")
                        .monospacedDigit()
                        .frame(minWidth: 200)
                }
            }
            .controlSize(.extraLarge)
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .keyboardShortcut(.space, modifiers: [])
        case .starting, .stopping:
            ProgressView().controlSize(.large).frame(height: 44)
        default:
            Button {
                Task { await recorder.start() }
            } label: {
                Label("Record", systemImage: "record.circle")
                    .frame(minWidth: 200)
            }
            .controlSize(.extraLarge)
            .buttonStyle(.borderedProminent)
            .disabled(!screenOK)
            .keyboardShortcut(.space, modifiers: [])
        }
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct PermissionRow: View {
    var title: String
    var detail: String
    var granted: Bool
    var actionTitle: String
    var action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title2)
                .foregroundStyle(granted ? .green : .secondary)
                .frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text("Allowed").foregroundStyle(.green).fontWeight(.medium)
            } else {
                Button(actionTitle, action: action)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .animation(.snappy, value: granted)
    }
}
