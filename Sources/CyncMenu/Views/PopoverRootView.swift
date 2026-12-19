import AppKit
import CyncKit
import SwiftUI

struct PopoverRootView: View {
    let store: CyncStore
    @State private var showingSettings = false

    var body: some View {
        Group {
            if store.authPhase != .signedIn {
                LoginView(store: store)
            } else if showingSettings {
                SettingsView(store: store) {
                    showingSettings = false
                }
            } else {
                lightsMainView
            }
        }
        .frame(width: 350)
    }

    private var lightsMainView: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if let error = store.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(error)
                        .font(.caption)
                        .lineLimit(3)
                    Spacer()
                    Button {
                        store.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.12))
                Divider()
            }

            if store.isLoading && store.bulbs.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading your Cync lights...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if store.bulbs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "lightbulb.slash")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No Cync lights found")
                        .font(.subheadline.weight(.medium))
                    Text("Make sure your bulbs are added to your primary GE Cync app account.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Refresh") {
                        Task { await store.refreshDevices() }
                    }
                    .controlSize(.small)
                }
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.topLevelRooms) { room in
                            if !store.bulbs(in: room).isEmpty {
                                RoomSectionView(room: room, store: store)
                            }
                        }

                        if !store.unassignedBulbs.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(store.topLevelRooms.isEmpty ? "Lights" : "Other Lights")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)

                                ForEach(store.unassignedBulbs) { bulb in
                                    BulbRowView(
                                        bulb: bulb,
                                        onTogglePower: { store.setBulbPower(bulb.id, isOn: $0) },
                                        onBrightnessChange: { store.setBulbBrightness(bulb.id, brightness: $0) },
                                        onColorTempChange: { store.setBulbColorTemp(bulb.id, percent: $0) },
                                        onRGBChange: { store.setBulbRGB(bulb.id, rgb: $0) }
                                    )
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(.quaternary.opacity(0.35))
                            )
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: 460)
            }

            Divider()
            footerBar
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(connectionDotColor)
                .frame(width: 8, height: 8)
                .help(connectionTooltip)

            Text("Cync Lights")
                .font(.headline)

            Spacer()

            if !store.bulbs.isEmpty {
                Button(store.anyLightOn ? "All Off" : "All On") {
                    store.setAllPower(!store.anyLightOn)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }

            Button {
                Task { await store.refreshDevices() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)
            .help("Refresh devices")
            .disabled(store.isLoading)

            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var footerBar: some View {
        HStack {
            Text("\(store.onLightCount) of \(store.bulbs.count) lights on")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var connectionDotColor: Color {
        switch store.connectionState {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .disconnected: return .gray
        case .failed: return .red
        }
    }

    private var connectionTooltip: String {
        switch store.connectionState {
        case .connected: return "Connected to Cync Cloud"
        case .connecting: return "Connecting..."
        case .reconnecting: return "Reconnecting..."
        case .disconnected: return "Disconnected"
        case .failed(let reason): return "Connection failed: \(reason)"
        }
    }
}
