import AppKit
import CyncKit
import SwiftUI

struct ColorControlsView: View {
    let bulb: CyncBulb
    let onColorTempChange: (Int) -> Void
    let onRGBChange: (CyncRGB) -> Void

    @State private var selectedTab: CyncColorMode
    @State private var colorTempDraft: Double
    @State private var customColor: Color

    private struct TempPreset: Identifiable {
        let id = UUID()
        let label: String
        let kelvin: Int
        let tint: Color
    }

    private let tempPresets: [TempPreset] = [
        TempPreset(label: "Candle", kelvin: 2000, tint: Color(red: 1.0, green: 0.62, blue: 0.27)),
        TempPreset(label: "Warm", kelvin: 2700, tint: Color(red: 1.0, green: 0.78, blue: 0.50)),
        TempPreset(label: "Neutral", kelvin: 4000, tint: Color(red: 1.0, green: 0.94, blue: 0.85)),
        TempPreset(label: "Daylight", kelvin: 6500, tint: Color(red: 0.82, green: 0.91, blue: 1.0))
    ]

    private let rgbSwatches: [(name: String, rgb: CyncRGB)] = [
        ("Red", CyncRGB(red: 255, green: 24, blue: 24)),
        ("Orange", CyncRGB(red: 255, green: 115, blue: 0)),
        ("Amber", CyncRGB(red: 255, green: 185, blue: 0)),
        ("Yellow", CyncRGB(red: 255, green: 240, blue: 40)),
        ("Lime", CyncRGB(red: 140, green: 255, blue: 30)),
        ("Green", CyncRGB(red: 0, green: 230, blue: 70)),
        ("Teal", CyncRGB(red: 0, green: 225, blue: 180)),
        ("Cyan", CyncRGB(red: 0, green: 195, blue: 255)),
        ("Blue", CyncRGB(red: 20, green: 90, blue: 255)),
        ("Indigo", CyncRGB(red: 95, green: 40, blue: 255)),
        ("Purple", CyncRGB(red: 180, green: 30, blue: 255)),
        ("Magenta", CyncRGB(red: 255, green: 20, blue: 170))
    ]

    init(
        bulb: CyncBulb,
        onColorTempChange: @escaping (Int) -> Void,
        onRGBChange: @escaping (CyncRGB) -> Void
    ) {
        self.bulb = bulb
        self.onColorTempChange = onColorTempChange
        self.onRGBChange = onRGBChange
        _selectedTab = State(initialValue: bulb.state.colorMode)
        _colorTempDraft = State(initialValue: Double(bulb.state.colorTempPercent))
        _customColor = State(initialValue: Color(
            red: Double(bulb.state.rgb.red) / 255.0,
            green: Double(bulb.state.rgb.green) / 255.0,
            blue: Double(bulb.state.rgb.blue) / 255.0
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if bulb.capabilities.supportsColorTemp && bulb.capabilities.supportsRGB {
                Picker("Mode", selection: $selectedTab) {
                    Text("White").tag(CyncColorMode.white)
                    Text("Color").tag(CyncColorMode.rgb)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if selectedTab == .white && bulb.capabilities.supportsColorTemp {
                whiteControls
            } else if bulb.capabilities.supportsRGB {
                rgbControls
            }
        }
        .onChange(of: bulb.state.colorTempPercent) { _, newValue in
            colorTempDraft = Double(newValue)
        }
        .onChange(of: bulb.state.colorMode) { _, newValue in
            selectedTab = newValue
        }
    }

    private var whiteControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Color Temperature")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(CyncLightState(colorTempPercent: Int(colorTempDraft.rounded())).colorTempKelvin)K")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 1.0, green: 0.62, blue: 0.27),
                        Color(red: 1.0, green: 0.94, blue: 0.85),
                        Color(red: 0.78, green: 0.89, blue: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 6)
                .clipShape(Capsule())

                Slider(
                    value: Binding(
                        get: { colorTempDraft },
                        set: { newVal in
                            colorTempDraft = newVal
                            let intVal = Int(newVal.rounded())
                            if intVal != bulb.state.colorTempPercent || bulb.state.colorMode != .white {
                                onColorTempChange(intVal)
                            }
                        }
                    ),
                    in: 0...100,
                    step: 1
                )
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                ForEach(tempPresets) { preset in
                    let pct = CyncLightState.colorTempPercent(fromKelvin: preset.kelvin)
                    Button {
                        colorTempDraft = Double(pct)
                        onColorTempChange(pct)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(preset.tint)
                                .frame(width: 8, height: 8)
                            Text(preset.label)
                                .font(.caption2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(.quaternary.opacity(0.6))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var rgbControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(rgbSwatches, id: \.name) { swatch in
                    let isSelected = bulb.state.colorMode == .rgb && bulb.state.rgb == swatch.rgb
                    Button {
                        customColor = Color(
                            red: Double(swatch.rgb.red) / 255.0,
                            green: Double(swatch.rgb.green) / 255.0,
                            blue: Double(swatch.rgb.blue) / 255.0
                        )
                        onRGBChange(swatch.rgb)
                    } label: {
                        Circle()
                            .fill(Color(
                                red: Double(swatch.rgb.red) / 255.0,
                                green: Double(swatch.rgb.green) / 255.0,
                                blue: Double(swatch.rgb.blue) / 255.0
                            ))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .strokeBorder(isSelected ? Color.primary : Color.white.opacity(0.25), lineWidth: isSelected ? 2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(swatch.name)
                }
            }

            HStack {
                ColorPicker(
                    "Custom Color",
                    selection: Binding(
                        get: { customColor },
                        set: { newColor in
                            customColor = newColor
                            if let rgb = newColor.toCyncRGB(),
                               rgb != bulb.state.rgb || bulb.state.colorMode != .rgb {
                                onRGBChange(rgb)
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .font(.caption)
                Spacer()
                Text("RGB(\(bulb.state.rgb.red), \(bulb.state.rgb.green), \(bulb.state.rgb.blue))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension Color {
    func toCyncRGB() -> CyncRGB? {
        let nsColor = NSColor(self)
        guard let rgbColor = nsColor.usingColorSpace(.sRGB) else { return nil }
        let r = UInt8(max(0, min(255, Int((rgbColor.redComponent * 255.0).rounded()))))
        let g = UInt8(max(0, min(255, Int((rgbColor.greenComponent * 255.0).rounded()))))
        let b = UInt8(max(0, min(255, Int((rgbColor.blueComponent * 255.0).rounded()))))
        return CyncRGB(red: r, green: g, blue: b)
    }
}
