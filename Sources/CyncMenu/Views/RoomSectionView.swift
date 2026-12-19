import CyncKit
import SwiftUI

struct RoomSectionView: View {
    let room: CyncRoom
    let store: CyncStore

    @State private var isExpanded = true

    private var roomBulbs: [CyncBulb] {
        store.bulbs(in: room)
    }

    private var isOn: Bool {
        store.roomIsOn(room)
    }

    private var onCount: Int {
        roomBulbs.filter { $0.state.isOn }.count
    }

    private var supportsBrightness: Bool {
        roomBulbs.contains { $0.capabilities.supportsBrightness }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(room.name)
                                .font(.system(size: 13, weight: .semibold))
                            Text("\(onCount) of \(roomBulbs.count) on")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle("", isOn: Binding(
                    get: { isOn },
                    set: { store.setRoomPower(room, isOn: $0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }

            if supportsBrightness && isOn {
                HStack(spacing: 8) {
                    Image(systemName: "sun.min")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Slider(
                        value: Binding(
                            get: { Double(max(1, store.roomBrightness(room))) },
                            set: { newVal in
                                let intVal = Int(newVal.rounded())
                                if intVal != store.roomBrightness(room) {
                                    store.setRoomBrightness(room, brightness: intVal)
                                }
                            }
                        ),
                        in: 1...100,
                        step: 1
                    )
                    .controlSize(.small)

                    Text("\(store.roomBrightness(room))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
                .padding(.leading, 18)
            }

            if isExpanded && !roomBulbs.isEmpty {
                Divider()
                    .opacity(0.5)

                VStack(spacing: 2) {
                    ForEach(roomBulbs) { bulb in
                        BulbRowView(
                            bulb: bulb,
                            onTogglePower: { store.setBulbPower(bulb.id, isOn: $0) },
                            onBrightnessChange: { store.setBulbBrightness(bulb.id, brightness: $0) },
                            onColorTempChange: { store.setBulbColorTemp(bulb.id, percent: $0) },
                            onRGBChange: { store.setBulbRGB(bulb.id, rgb: $0) }
                        )
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(.quaternary.opacity(0.35))
        )
    }
}
