// StylePanel.swift
// ---------------------------------------------------------------------------
// The "Style" sidebar: pick a background, then adjust padding, corners and shadow.
// Every change shows up in the preview straight away (and in the export).
// ---------------------------------------------------------------------------

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StylePanel: View {
    @Binding var style: FrameStyle

    private let columns = Array(repeating: GridItem(.fixed(40), spacing: 8), count: 5)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Style")
                    .font(.title3.weight(.semibold))

                // MARK: Background
                VStack(alignment: .leading, spacing: 10) {
                    Text("Background").font(.subheadline.weight(.semibold))

                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        // "No frame" swatch
                        Swatch(selected: style.backdrop == .none, help: "No background") {
                            ZStack {
                                Color(nsColor: .controlBackgroundColor)
                                Image(systemName: "nosign").foregroundStyle(.secondary)
                            }
                        } action: { style.backdrop = .none }

                        ForEach(Presets.all) { preset in
                            Swatch(selected: style.backdrop == .gradient(preset.id), help: preset.name) {
                                LinearGradient(
                                    colors: [preset.start.color, preset.end.color],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                            } action: { style.backdrop = .gradient(preset.id) }
                        }

                        // Your own picture
                        Swatch(selected: isImage, help: "Choose a picture…") {
                            ZStack {
                                if case .image(let name) = style.backdrop,
                                   let picture = NSImage(contentsOf: BackdropImages.url(for: name)) {
                                    Image(nsImage: picture).resizable().scaledToFill()
                                } else {
                                    Color(nsColor: .controlBackgroundColor)
                                    Image(systemName: "photo.badge.plus").foregroundStyle(.secondary)
                                }
                            }
                        } action: { chooseImage() }
                    }

                    // One solid colour
                    ColorPicker(selection: solidColor, supportsOpacity: false) {
                        Text("Solid colour")
                    }
                }

                // MARK: Sliders
                Group {
                    LabeledSlider(title: "Padding", value: $style.padding, range: 0...0.15)
                    LabeledSlider(title: "Corners", value: $style.cornerRadius, range: 0...0.04)
                    LabeledSlider(title: "Shadow", value: $style.shadow, range: 0...1)
                }
                .disabled(style.isPlain)
                .opacity(style.isPlain ? 0.45 : 1)

                Button("Reset to default") { style = FrameStyle() }
                    .buttonStyle(.link)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background.secondary)
    }

    private var isImage: Bool {
        if case .image = style.backdrop { return true }
        return false
    }

    /// Reads and writes the solid colour as a SwiftUI Color.
    private var solidColor: Binding<Color> {
        Binding(
            get: {
                if case .color(let c) = style.backdrop { return c.color }
                return Color(red: 0.12, green: 0.14, blue: 0.28)
            },
            set: { newColor in
                let ns = NSColor(newColor).usingColorSpace(.sRGB) ?? .black
                style.backdrop = .color(RGB(r: ns.redComponent, g: ns.greenComponent, b: ns.blueComponent))
            }
        )
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture for the background"
        guard panel.runModal() == .OK, let url = panel.url,
              let name = try? BackdropImages.add(url) else { return }
        style.backdrop = .image(name)
    }
}

/// A square background thumbnail with a highlight ring when selected.
private struct Swatch<Content: View>: View {
    var selected: Bool
    var help: String
    @ViewBuilder var content: () -> Content
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12),
                                      lineWidth: selected ? 2.5 : 1)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct LabeledSlider: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(((value - range.lowerBound) / (range.upperBound - range.lowerBound) * 100).rounded()))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
        }
    }
}

extension RGB {
    var color: Color { Color(red: r, green: g, blue: b) }
}
