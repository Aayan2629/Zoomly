// FrameStyle.swift
// ---------------------------------------------------------------------------
// How the finished video is framed: what's behind your screen recording, how
// much space around it, how round its corners are, and how strong its shadow is.
//
// It's plain data (a struct), saved between launches, so every new recording
// starts with the look you used last.
// ---------------------------------------------------------------------------

import CoreImage
import Foundation

/// A colour as red/green/blue from 0 to 1. Codable, so it can be saved.
struct RGB: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    /// From a hex number like 0x5EEAD4 (the same format as CSS colours).
    init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    func ciColor(alpha: Double = 1) -> CIColor {
        CIColor(red: r, green: g, blue: b, alpha: alpha)
    }
}

/// One of Zoomly's built-in gradient backgrounds.
struct GradientPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let start: RGB  // top-left colour
    let end: RGB    // bottom-right colour
    let glow: RGB   // soft light in the upper-left corner, for depth
}

/// What sits behind the recording.
enum Backdrop: Codable, Hashable {
    case none                 // no frame at all: just the (zoomed) screen
    case gradient(String)     // a GradientPreset id
    case color(RGB)           // one solid colour
    case image(String)        // a picture you chose (file name inside Zoomly's own folder)
}

struct FrameStyle: Codable, Hashable {
    var backdrop: Backdrop = .gradient("dusk")
    var padding: Double = 0.06        // space around the screen, as a share of the video size (0…0.15)
    var cornerRadius: Double = 0.012  // corner roundness, as a share of the video width (0…0.04)
    var shadow: Double = 0.6          // shadow strength (0…1)

    /// True when there's no frame, so the video comes out as just the screen.
    var isPlain: Bool { backdrop == .none }

    // MARK: Remember the last look

    private static let key = "frameStyle"

    static func load() -> FrameStyle {
        guard let data = UserDefaults.standard.data(forKey: key),
              let style = try? JSONDecoder().decode(FrameStyle.self, from: data) else { return FrameStyle() }
        return style
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

// MARK: - Built-in gradients (Zoomly's own palette)

enum Presets {
    static let all: [GradientPreset] = [
        GradientPreset(id: "dusk",   name: "Dusk",   start: RGB(0x2B2D6E), end: RGB(0xE07A5F), glow: RGB(0xF2CC8F)),
        GradientPreset(id: "night",  name: "Night",  start: RGB(0x0C0F24), end: RGB(0x2A2F63), glow: RGB(0x5EEAD4)),
        GradientPreset(id: "mint",   name: "Mint",   start: RGB(0x0D3B3A), end: RGB(0x5EEAD4), glow: RGB(0xD9FFF5)),
        GradientPreset(id: "grape",  name: "Grape",  start: RGB(0x2D1B69), end: RGB(0xA78BFA), glow: RGB(0xF0ABFC)),
        GradientPreset(id: "ocean",  name: "Ocean",  start: RGB(0x0F4C75), end: RGB(0x3BB4C1), glow: RGB(0xBBE1FA)),
        GradientPreset(id: "sunset", name: "Sunset", start: RGB(0xFF6B6B), end: RGB(0xFFD166), glow: RGB(0xFFF1C1)),
        GradientPreset(id: "peach",  name: "Peach",  start: RGB(0xE5989B), end: RGB(0xFFCDB2), glow: RGB(0xFFF0E6)),
        GradientPreset(id: "candy",  name: "Candy",  start: RGB(0xFF7EB3), end: RGB(0x7AD7F0), glow: RGB(0xFFFFFF)),
        GradientPreset(id: "forest", name: "Forest", start: RGB(0x14532D), end: RGB(0x86EFAC), glow: RGB(0xECFCCB)),
        GradientPreset(id: "slate",  name: "Slate",  start: RGB(0x1F2937), end: RGB(0x64748B), glow: RGB(0xE2E8F0)),
    ]

    static func named(_ id: String) -> GradientPreset? { all.first { $0.id == id } }
}

// MARK: - Your own background pictures

enum BackdropImages {
    /// Zoomly's private folder for background pictures you add. Copies live here so they
    /// keep working even after the original file moves (the App Sandbox wouldn't let us
    /// reopen the original later).
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Zoomly/Backgrounds", isDirectory: true)
    }

    static func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    /// Copies a picture you picked into Zoomly's folder and returns its new name.
    static func add(_ source: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString + "." + (source.pathExtension.isEmpty ? "png" : source.pathExtension)
        try FileManager.default.copyItem(at: source, to: url(for: name))
        return name
    }
}
