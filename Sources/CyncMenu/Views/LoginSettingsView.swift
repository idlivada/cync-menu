import AppKit
import CyncKit
import SwiftUI

struct LoginView: View {
    let store: CyncStore

    @State private var email = ""
    @State private var password = ""
    @State private var twoFactorCode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to GE Cync")
                        .font(.headline)
                    Text("Use your primary Cync account")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            switch store.authPhase {
            case .signedOut:
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Email", text: $email)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.emailAddress)

                    SecureField("Password", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { await store.signIn(email: email, password: password) }
                        }

                    Button {
                        Task { await store.signIn(email: email, password: password) }
                    } label: {
                        HStack {
                            if store.isLoading {
                                ProgressView().controlSize(.small)
                            }
                            Text(store.isLoading ? "Signing In..." : "Sign In")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isLoading || email.isEmpty || password.isEmpty)
                }

            case .awaitingTwoFactor(let pendingEmail):
                VStack(alignment: .leading, spacing: 10) {
                    Text("Enter the 6-digit verification code emailed to \(pendingEmail).")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("6-digit code", text: $twoFactorCode)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { await store.verifyTwoFactor(code: twoFactorCode) }
                        }

                    Button {
                        Task { await store.verifyTwoFactor(code: twoFactorCode) }
                    } label: {
                        HStack {
                            if store.isLoading {
                                ProgressView().controlSize(.small)
                            }
                            Text(store.isLoading ? "Verifying..." : "Verify Code")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isLoading || twoFactorCode.trimmingCharacters(in: .whitespaces).isEmpty)

                    HStack {
                        Button("Back") {
                            twoFactorCode = ""
                            store.cancelTwoFactor()
                        }
                        .buttonStyle(.link)
                        .font(.caption)

                        Spacer()

                        Button("Resend Code") {
                            Task { await store.resendTwoFactorCode() }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                        .disabled(store.isLoading)
                    }
                }

            case .signedIn:
                EmptyView()
            }

            if let error = store.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Text("Credentials are stored securely in macOS Keychain.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }
}

struct SettingsView: View {
    let store: CyncStore
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Settings")
                    .font(.headline)
                Spacer()
                Button("Done", action: onDone)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Account")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.session?.email ?? "Not signed in")
                            .font(.subheadline)
                        Text(connectionLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Sign Out", role: .destructive) {
                        store.signOut()
                        onDone()
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.35)))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("App")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Toggle("Launch at Login", isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                ))
                .font(.subheadline)

                HStack(spacing: 8) {
                    Button {
                        Task { await store.reconnectSocket() }
                    } label: {
                        Label("Reconnect", systemImage: "bolt.horizontal")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)

                    Button {
                        Task { await store.refreshDevices() }
                    } label: {
                        Label("Reload Bulbs", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                }
            }

            if let error = store.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Text("CyncMenu v0.1")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Quit CyncMenu") {
                    NSApplication.shared.terminate(nil)
                }
                .controlSize(.small)
            }
        }
        .padding(14)
    }

    private var connectionLabel: String {
        switch store.connectionState {
        case .connected: return "Connected to Cync Cloud"
        case .connecting: return "Connecting..."
        case .reconnecting: return "Reconnecting..."
        case .disconnected: return "Disconnected"
        case .failed(let msg): return "Error: \(msg)"
        }
    }
}
