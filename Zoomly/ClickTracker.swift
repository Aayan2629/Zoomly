// ClickTracker.swift
// ---------------------------------------------------------------------------
// Listens for mouse clicks anywhere on the Mac while you record.
//
// It uses a "listen-only event tap" (CGEventTap). That needs the Input Monitoring
// permission, which App Store apps ARE allowed to ask for (unlike full Accessibility).
// Listen-only means Zoomly can see clicks but can never block or fake them.
//
// Each click is stamped with CACurrentMediaTime(): the same clock the recorder
// uses for "recording started", so clicks line up with the video exactly.
// ---------------------------------------------------------------------------

import AppKit
import CoreGraphics
import QuartzCore

final class ClickTracker {
    /// Raw clicks: (clock time in seconds, x, y in 0...1 from the top-left).
    /// Only touched on the main thread (the tap runs on the main run loop).
    private(set) var rawClicks: [(time: Double, x: Double, y: Double)] = []

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    // MARK: Permission (Input Monitoring)

    /// True if Zoomly may listen to clicks. Never shows a prompt.
    static var hasPermission: Bool { CGPreflightListenEventAccess() }

    /// Asks macOS for Input Monitoring. Adds Zoomly to the list in System Settings
    /// so the person only has to flip one switch.
    @discardableResult
    static func requestPermission() -> Bool { CGRequestListenEventAccess() }

    /// Opens System Settings straight to Privacy & Security → Input Monitoring.
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Start / stop

    /// Starts listening. Returns false if permission is missing.
    func start() -> Bool {
        stop()
        rawClicks.removeAll()

        // Which events we care about: left and right mouse button presses.
        let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
                 | (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)

        // The callback is a plain C function, so it can't capture `self` like a normal
        // Swift closure. We pass `self` through the `userInfo` pointer instead
        // (exactly how you'd pass a context struct to a callback in C).
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo {
                let tracker = Unmanaged<ClickTracker>.fromOpaque(userInfo).takeUnretainedValue()
                tracker.handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event) // listen-only: always pass the event on untouched
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false // usually means Input Monitoring isn't switched on
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
    }

    /// Converts raw clicks into video-time clicks, given the clock time the video started.
    func clicks(sinceVideoStart videoStart: Double) -> [Click] {
        rawClicks
            .map { Click(time: $0.time - videoStart, x: $0.x, y: $0.y) }
            .filter { $0.time >= 0 }
    }

    // MARK: Event handling

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches taps off if they're ever slow; switch it straight back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown, .rightMouseDown:
            let now = CACurrentMediaTime()
            // Click position in global screen points, origin at the top-left of the main display.
            let p = event.location
            let screen = CGDisplayBounds(CGMainDisplayID())
            guard screen.width > 0, screen.height > 0 else { return }
            let x = (p.x - screen.minX) / screen.width
            let y = (p.y - screen.minY) / screen.height
            // Only keep clicks on the recorded (main) display.
            guard (0...1).contains(x), (0...1).contains(y) else { return }
            // Ignore clicks on Zoomly itself (its window, the Stop button, the menu bar menu).
            // Those windows are left out of the video, so zooming on them makes no sense,
            // and the click on Stop used to leave the video ending zoomed in.
            guard !Self.isClickOnZoomly() else { return }
            rawClicks.append((now, x, y))
        default:
            break
        }
    }

    /// True if the window under the mouse belongs to Zoomly (this app).
    /// Asks macOS which window is at the mouse position, then who owns that window.
    private static func isClickOnZoomly() -> Bool {
        let windowNumber = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        guard windowNumber > 0,
              let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowNumber))
                as? [[String: Any]],
              let ownerPID = info.first?[kCGWindowOwnerPID as String] as? Int32
        else { return false }
        return ownerPID == getpid()
    }

    deinit { stop() }
}
