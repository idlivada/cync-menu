import CyncKit
import SwiftUI

struct BulbRowView: View {
    let bulb: CyncBulb
    let onTogglePower: (Bool) -> Void
    let onBrightnessChange: (Int) -> Void
    let onColorTempChange: (Int) -> Void
    let onRGBChange: (CyncRGB) -> Void

    @State private var isExpanded = false

    private var hasExpandedControls: Bool {
        bulb.capabilities.supportsBrightness
            || bulb.capabilities.supportsColorTemp
            || bulb.capabilities.supportsRGB
    }

    private var indicatorColor: Color {
        guard bulb.state.isOn else { return Color.secondary.opacity(0.35) }
        switch bulb.state.colorMode {
        case .rgb:
            return Color(
                red: Double(bulb.state.rgb.red) / 255.0,
                green: Double(bulb.state.rgb.green) / 255.0,
                blue: Double(bulb.state.rgb.blue) / 255.0
            )
        case .white:
            let t = Double(bulb.state.colorTempPercent) / 100.0
            let r = 1.0 - (0.18 * t)
            let g = 0.72 + (0.20 * t)
            let b = 0.36 + (0.64 * t)
            return Color(red: r, green: g, blue: b)
        }
    }

    private var statusSubtitle: String {
        guard bulb.state.isOn else { return "Off" }
        var parts: [String] = []
        if bulb.capabilities.supportsBrightness {
            parts.append("\(bulb.state.brightness)%")
        }
        if bulb.state.colorMode == .rgb && bulb.capabilities.supportsRGB {
            parts.append("Color")
        } else if bulb.capabilities.supportsColorTemp {
            parts.append("\(bulb.state.colorTempKelvin)K")
        }
        return parts.isEmpty ? "On" : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    if hasExpandedControls {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(indicatorColor)
                            .frame(width: 11, height: 11)
                            .shadow(color: bulb.state.isOn ? indicatorColor.opacity(0.6) : .clear, radius: 3)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(bulb.name)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text(statusSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 4)

                        if hasExpandedControls {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle("", isOn: Binding(
                    get: { bulb.state.isOn },
                    set: { onTogglePower($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    if bulb.capabilities.supportsBrightness {
                        HStack(spacing: 8) {
                            Image(systemName: "sun.min")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Slider(
                                value: Binding(
                                    get: { Double(max(1, bulb.state.brightness)) },
                                    set: { newVal in
                                        let intVal = Int(newVal.rounded())
                                        if intVal != bulb.state.brightness || !bulb.state.isOn {
                                            onBrightnessChange(intVal)
                                        }
                                    }
                                ),
                                in: 1...100,
                                step: 1
                            )
                            .controlSize(.small)

                            Image(systemName: "sun.max")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Text("\(bulb.state.isOn ? bulb.state.brightness : 0)%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)
                        }
                    }

                    if bulb.capabilities.supportsColorTemp || bulb.capabilities.supportsRGB {
                        ColorControlsView(
                            bulb: bulb,
                            onColorTempChange: onColorTempChange,
                            onRGBChange: onRGBChange
                        )
                    }
                }
                .padding(.top, 4)
                .padding(.leading, 18)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 4)
    }
}
