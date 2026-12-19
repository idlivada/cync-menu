import CyncKit
import Darwin
import Foundation

@main
struct CyncCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            printUsage()
            exit(0)
        }

        let keychain = KeychainStore()
        let authClient = CyncAuthClient()

        do {
            switch command {
            case "login":
                try await runLogin(authClient: authClient, keychain: keychain)

            case "logout":
                try keychain.deleteSession()
                print("Cleared saved Cync session from macOS Keychain.")

            case "dump":
                let session = try requireSession(keychain: keychain)
                let raw = try await authClient.fetchRawDiagnostics(session: session)
                print(raw)

            case "list":
                let session = try requireSession(keychain: keychain)
                let topology = try await authClient.fetchTopology(session: session)
                try await runList(session: session, topology: topology)

            case "on":
                guard args.count >= 2 else { throw CLIError.usage("Usage: cync-cli on <bulb-index|name>") }
                try await withBulb(query: args[1], keychain: keychain, authClient: authClient) { socket, bulb in
                    try await socket.setPower(bulb: bulb, isOn: true)
                    print("Sent ON to \(bulb.name)")
                }

            case "off":
                guard args.count >= 2 else { throw CLIError.usage("Usage: cync-cli off <bulb-index|name>") }
                try await withBulb(query: args[1], keychain: keychain, authClient: authClient) { socket, bulb in
                    try await socket.setPower(bulb: bulb, isOn: false)
                    print("Sent OFF to \(bulb.name)")
                }

            case "brightness", "bri":
                guard args.count >= 3, let val = Int(args[2]) else {
                    throw CLIError.usage("Usage: cync-cli brightness <bulb-index|name> <1-100>")
                }
                try await withBulb(query: args[1], keychain: keychain, authClient: authClient) { socket, bulb in
                    try await socket.setBrightness(bulb: bulb, brightness: val)
                    print("Set brightness of \(bulb.name) to \(val)%")
                }

            case "temp", "ct":
                guard args.count >= 3, let val = Int(args[2]) else {
                    throw CLIError.usage("Usage: cync-cli temp <bulb-index|name> <0-100 | 2000-7000K>")
                }
                let pct = val > 100 ? CyncLightState.colorTempPercent(fromKelvin: val) : max(0, min(100, val))
                try await withBulb(query: args[1], keychain: keychain, authClient: authClient) { socket, bulb in
                    try await socket.setColorTemp(bulb: bulb, colorTempPercent: pct, brightness: 100)
                    print("Set color temp of \(bulb.name) to \(pct)% (~\(CyncLightState(colorTempPercent: pct).colorTempKelvin)K)")
                }

            case "rgb":
                guard args.count >= 5,
                      let r = UInt8(args[2]),
                      let g = UInt8(args[3]),
                      let b = UInt8(args[4]) else {
                    throw CLIError.usage("Usage: cync-cli rgb <bulb-index|name> <r 0-255> <g 0-255> <b 0-255> [brightness 1-100]")
                }
                let bri = args.count >= 6 ? (Int(args[5]) ?? 100) : 100
                try await withBulb(query: args[1], keychain: keychain, authClient: authClient) { socket, bulb in
                    try await socket.setRGB(bulb: bulb, rgb: CyncRGB(red: r, green: g, blue: b), brightness: bri)
                    print("Set RGB of \(bulb.name) to (\(r), \(g), \(b)) at \(bri)%")
                }

            case "demo":
                guard args.count >= 2 else { throw CLIError.usage("Usage: cync-cli demo <bulb-index|name>") }
                try await withBulb(query: args[1], keychain: keychain, authClient: authClient) { socket, bulb in
                    print("Running visual verification sequence on '\(bulb.name)'...")
                    print("  1/6 -> Warm White (2700K, 100%)")
                    try await socket.setColorTemp(bulb: bulb, colorTempPercent: 14, brightness: 100)
                    try await Task.sleep(for: .seconds(2))

                    print("  2/6 -> Cool Daylight (6500K, 100%)")
                    try await socket.setColorTemp(bulb: bulb, colorTempPercent: 90, brightness: 100)
                    try await Task.sleep(for: .seconds(2))

                    print("  3/6 -> Dimmed (20%)")
                    try await socket.setBrightness(bulb: bulb, brightness: 20)
                    try await Task.sleep(for: .seconds(2))

                    print("  4/6 -> Red RGB (100%)")
                    try await socket.setRGB(bulb: bulb, rgb: CyncRGB(red: 255, green: 0, blue: 0), brightness: 100)
                    try await Task.sleep(for: .seconds(2))

                    print("  5/6 -> Blue RGB (100%)")
                    try await socket.setRGB(bulb: bulb, rgb: CyncRGB(red: 0, green: 80, blue: 255), brightness: 100)
                    try await Task.sleep(for: .seconds(2))

                    print("  6/6 -> Soft White (3000K, 80%)")
                    try await socket.setColorTemp(bulb: bulb, colorTempPercent: 20, brightness: 80)
                    print("Demo sequence complete!")
                }

            default:
                printUsage()
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    // MARK: - Flows

    private static func runLogin(authClient: CyncAuthClient, keychain: KeychainStore) async throws {
        print("GE Cync Login (primary account required)")
        let email = prompt("Email: ")
        let password = promptSecret("Password: ")

        let result = try await authClient.authenticate(email: email, password: password)
        let session: CyncSession
        switch result {
        case .authenticated(let s):
            session = s
        case .twoFactorRequired:
            print("A 6-digit verification code was emailed to \(email).")
            let code = prompt("2FA Code: ")
            session = try await authClient.verifyTwoFactor(email: email, password: password, code: code)
        }

        try keychain.saveSession(session)
        print("Signed in as \(session.email) (userID=\(session.userID)). Session saved to Keychain.")
    }

    private static func runList(session: CyncSession, topology: CyncTopology) async throws {
        actor StateCollector {
            var bulbsByID: [String: CyncBulb]
            init(_ bulbs: [CyncBulb]) {
                self.bulbsByID = Dictionary(uniqueKeysWithValues: bulbs.map { ($0.id, $0) })
            }
            func apply(_ updates: [CyncPacketCodec.BulbStateUpdate], topology: CyncTopology) {
                for update in updates {
                    if let homeID = topology.switchIDToHomeID[update.switchID],
                       let bulb = topology.bulb(homeID: homeID, meshIndex: update.meshIndex),
                       var current = bulbsByID[bulb.id] {
                        current.state.isOn = update.isOn
                        if update.isOn {
                            current.state.brightness = update.brightness
                        }
                        if let ct = update.colorTempPercent {
                            current.state.colorTempPercent = ct
                        }
                        if let rgb = update.rgb {
                            current.state.rgb = rgb
                        }
                        if let isRGB = update.isRGBMode {
                            current.state.colorMode = isRGB ? .rgb : .white
                        }
                        bulbsByID[bulb.id] = current
                    }
                }
            }
            func snapshot() -> [String: CyncBulb] { bulbsByID }
        }

        let collector = StateCollector(topology.bulbs)
        let socket = CyncSocketClient()
        let listener = Task {
            for await event in socket.events {
                switch event {
                case .stateUpdated(let updates):
                    await collector.apply(updates, topology: topology)
                case .log(let msg):
                    fputs("[socket] \(msg)\n", stderr)
                default:
                    break
                }
            }
        }

        await socket.start(session: session, topology: topology)
        // Allow ~2.5s for handshake, controller ping, and initial state response
        try await Task.sleep(for: .milliseconds(2500))
        await socket.stop()
        listener.cancel()

        let bulbsByID = await collector.snapshot()

        print("\nHomes (\(topology.homes.count)):")
        for home in topology.homes {
            print("  - \(home.name) (id=\(home.id), controllers=\(home.controllerSwitchIDs))")
        }

        print("\nRooms (\(topology.rooms.count)):")
        for room in topology.rooms {
            print("  - \(room.name) (groupID=\(room.groupID), bulbs=\(room.bulbIDs.count))")
        }

        print("\nBulbs (\(topology.bulbs.count)):")
        for (idx, bulb) in topology.bulbs.enumerated() {
            let live = bulbsByID[bulb.id] ?? bulb
            let caps = [
                live.capabilities.supportsBrightness ? "Bri" : nil,
                live.capabilities.supportsColorTemp ? "CT" : nil,
                live.capabilities.supportsRGB ? "RGB" : nil,
                live.capabilities.supportsWiFiControl ? "WiFi" : "BT"
            ].compactMap { $0 }.joined(separator: ",")
            let stateStr = live.state.isOn
                ? "ON \(live.state.brightness)% (\(live.state.colorMode == .rgb ? "RGB \(live.state.rgb.red),\(live.state.rgb.green),\(live.state.rgb.blue)" : "\(live.state.colorTempKelvin)K"))"
                : "OFF"
            let roomLabel = live.roomName ?? "Unassigned"
            print("  [\(idx)] \(live.name) | room=\(roomLabel) | type=\(live.deviceType) | mesh=\(live.meshID) | switch=\(live.switchID) | [\(caps)] | \(stateStr)")
        }
    }

    private static func withBulb(
        query: String,
        keychain: KeychainStore,
        authClient: CyncAuthClient,
        action: @Sendable (CyncSocketClient, CyncBulb) async throws -> Void
    ) async throws {
        let session = try requireSession(keychain: keychain)
        let topology = try await authClient.fetchTopology(session: session)

        let target: CyncBulb
        if let idx = Int(query), idx >= 0, idx < topology.bulbs.count {
            target = topology.bulbs[idx]
        } else if let match = topology.bulbs.first(where: { $0.name.localizedCaseInsensitiveContains(query) }) {
            target = match
        } else {
            throw CLIError.usage("No bulb matched '\(query)'. Run 'cync-cli list' to see indices and names.")
        }

        let socket = CyncSocketClient()
        let logTask = Task {
            for await event in socket.events {
                if case .log(let msg) = event {
                    fputs("[socket] \(msg)\n", stderr)
                }
            }
        }
        await socket.start(session: session, topology: topology)
        // Wait for TLS handshake + controller ping
        try await Task.sleep(for: .milliseconds(1500))
        try await action(socket, target)
        try await Task.sleep(for: .milliseconds(500))
        await socket.stop()
        logTask.cancel()
    }

    private static func requireSession(keychain: KeychainStore) throws -> CyncSession {
        guard let session = try keychain.loadSession() else {
            throw CLIError.usage("Not signed in. Run 'cync-cli login' first.")
        }
        return session
    }

    private static func prompt(_ label: String) -> String {
        print(label, terminator: "")
        fflush(stdout)
        return readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func promptSecret(_ label: String) -> String {
        if let cStr = getpass(label) {
            return String(cString: cStr)
        }
        return prompt(label)
    }

    private static func printUsage() {
        print("""
        cync-cli — GE Cync protocol verification CLI

        Commands:
          login                                 Sign in (with 2FA OTP) and store token in Keychain
          logout                                Remove saved token from Keychain
          list                                  List homes, rooms, bulbs, and live state
          dump                                  Dump raw Cync API JSON for diagnostics
          on <index|name>                       Turn bulb on
          off <index|name>                      Turn bulb off
          brightness <index|name> <1-100>       Set brightness percentage
          temp <index|name> <0-100|2000-7000>   Set color temperature (% or Kelvin)
          rgb <index|name> <r> <g> <b> [bri]    Set RGB color (0-255) and optional brightness
          demo <index|name>                     Run visual test sequence (warm/cool/dim/red/blue)
        """)
    }

    enum CLIError: Error, LocalizedError {
        case usage(String)
        var errorDescription: String? {
            if case .usage(let msg) = self { return msg }
            return nil
        }
    }
}
