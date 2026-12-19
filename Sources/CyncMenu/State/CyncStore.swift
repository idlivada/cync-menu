import AppKit
import CyncKit
import Foundation
import Network
import Observation
import ServiceManagement

@MainActor
@Observable
final class CyncStore {
    enum AuthPhase: Equatable {
        case signedOut
        case awaitingTwoFactor(email: String)
        case signedIn
    }

    var authPhase: AuthPhase = .signedOut
    var session: CyncSession?
    var connectionState: CyncConnectionState = .disconnected
    var topology: CyncTopology?
    var bulbs: [CyncBulb] = []
    var rooms: [CyncRoom] = []
    var isLoading = false
    var errorMessage: String?
    var launchAtLogin: Bool = false

    private let authClient = CyncAuthClient()
    private let keychain = KeychainStore()
    private let socket = CyncSocketClient()

    private var pendingPassword: String = ""
    private var eventTask: Task<Void, Never>?
    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private var lastPathWasSatisfied = true

    init() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        setupSystemObservers()
        restoreSessionIfAvailable()
    }

    // MARK: - Computed Properties

    var anyLightOn: Bool {
        bulbs.contains { $0.state.isOn }
    }

    var onLightCount: Int {
        bulbs.filter { $0.state.isOn }.count
    }

    var topLevelRooms: [CyncRoom] {
        rooms.filter { !$0.isSubgroup }
    }

    var unassignedBulbs: [CyncBulb] {
        let assignedIDs = Set(rooms.flatMap(\.bulbIDs))
        return bulbs.filter { !assignedIDs.contains($0.id) }
    }

    func bulbs(in room: CyncRoom) -> [CyncBulb] {
        let idSet = Set(room.bulbIDs)
        return bulbs.filter { idSet.contains($0.id) }
    }

    func roomIsOn(_ room: CyncRoom) -> Bool {
        bulbs(in: room).contains { $0.state.isOn }
    }

    func roomBrightness(_ room: CyncRoom) -> Int {
        let members = bulbs(in: room).filter { $0.state.isOn && $0.capabilities.supportsBrightness }
        guard !members.isEmpty else { return 0 }
        let total = members.reduce(0) { $0 + $1.state.brightness }
        return max(1, min(100, total / members.count))
    }

    // MARK: - Session & Authentication

    private func restoreSessionIfAvailable() {
        do {
            if let saved = try keychain.loadSession() {
                session = saved
                authPhase = .signedIn
                Task {
                    await connectAndSync(session: saved)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signIn(email: String, password: String) async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter both your email and password."
            return
        }

        isLoading = true
        errorMessage = nil
        pendingPassword = password
        defer { isLoading = false }

        do {
            let result = try await authClient.authenticate(email: trimmedEmail, password: password)
            switch result {
            case .authenticated(let newSession):
                pendingPassword = ""
                try completeSignIn(newSession)
            case .twoFactorRequired:
                authPhase = .awaitingTwoFactor(email: trimmedEmail)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func verifyTwoFactor(code: String) async {
        guard case .awaitingTwoFactor(let email) = authPhase else { return }
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            errorMessage = "Please enter the 6-digit verification code from your email."
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let newSession = try await authClient.verifyTwoFactor(
                email: email,
                password: pendingPassword,
                code: trimmedCode
            )
            pendingPassword = ""
            try completeSignIn(newSession)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resendTwoFactorCode() async {
        guard case .awaitingTwoFactor(let email) = authPhase else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await authClient.requestTwoFactorCode(email: email)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cancelTwoFactor() {
        pendingPassword = ""
        errorMessage = nil
        authPhase = .signedOut
    }

    func signOut() {
        Task {
            await socket.stop()
        }
        eventTask?.cancel()
        eventTask = nil
        cancelDebouncedTasks()
        try? keychain.deleteSession()
        session = nil
        topology = nil
        bulbs = []
        rooms = []
        connectionState = .disconnected
        errorMessage = nil
        authPhase = .signedOut
    }

    private func completeSignIn(_ newSession: CyncSession) throws {
        try keychain.saveSession(newSession)
        session = newSession
        authPhase = .signedIn
        Task {
            await connectAndSync(session: newSession)
        }
    }

    // MARK: - Sync & Connection

    func refreshDevices() async {
        guard let session else { return }
        await connectAndSync(session: session)
    }

    func reconnectSocket() async {
        await socket.reconnect()
    }

    private func connectAndSync(session: CyncSession) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await authClient.fetchTopology(session: session)
            self.topology = fetched
            // Preserve any known live state across refreshes
            let existingByID = Dictionary(uniqueKeysWithValues: bulbs.map { ($0.id, $0.state) })
            self.bulbs = fetched.bulbs.map { bulb in
                var copy = bulb
                if let prevState = existingByID[bulb.id] {
                    copy.state = prevState
                }
                return copy
            }
            self.rooms = fetched.rooms

            startSocketEventListenerIfNeeded()
            await socket.start(session: session, topology: fetched)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startSocketEventListenerIfNeeded() {
        guard eventTask == nil else { return }
        let stream = socket.events
        eventTask = Task { [weak self] in
            for await event in stream {
                guard let self else { break }
                self.handleSocketEvent(event)
            }
        }
    }

    private func handleSocketEvent(_ event: CyncSocketEvent) {
        switch event {
        case .connectionStateChanged(let state):
            connectionState = state

        case .stateUpdated(let updates):
            guard let topology else { return }
            for update in updates {
                guard let homeID = topology.switchIDToHomeID[update.switchID],
                      let target = topology.bulb(homeID: homeID, meshIndex: update.meshIndex),
                      let idx = bulbs.firstIndex(where: { $0.id == target.id }) else {
                    continue
                }
                bulbs[idx].state.isOn = update.isOn
                if update.isOn && update.brightness > 0 {
                    bulbs[idx].state.brightness = update.brightness
                }
                if let ct = update.colorTempPercent {
                    bulbs[idx].state.colorTempPercent = ct
                }
                if let rgb = update.rgb {
                    bulbs[idx].state.rgb = rgb
                }
                if let isRGB = update.isRGBMode {
                    bulbs[idx].state.colorMode = isRGB ? .rgb : .white
                }
            }

        case .controllerOnline, .log:
            break
        }
    }

    // MARK: - Light Controls (Optimistic UI + Debounced Network Dispatch)

    func setAllPower(_ isOn: Bool) {
        for idx in bulbs.indices {
            bulbs[idx].state.isOn = isOn
        }
        let targetRooms = topLevelRooms
        let strayBulbs = unassignedBulbs
        Task {
            if !targetRooms.isEmpty {
                for room in targetRooms {
                    try? await socket.setRoomPower(room: room, isOn: isOn)
                }
                for bulb in strayBulbs {
                    try? await socket.setPower(bulb: bulb, isOn: isOn)
                }
            } else {
                for bulb in bulbs {
                    try? await socket.setPower(bulb: bulb, isOn: isOn)
                }
            }
        }
    }

    func setRoomPower(_ room: CyncRoom, isOn: Bool) {
        let memberIDs = Set(room.bulbIDs)
        for idx in bulbs.indices where memberIDs.contains(bulbs[idx].id) {
            bulbs[idx].state.isOn = isOn
        }
        Task {
            do {
                try await socket.setRoomPower(room: room, isOn: isOn)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func setRoomBrightness(_ room: CyncRoom, brightness: Int) {
        let clamped = max(1, min(100, brightness))
        let memberIDs = Set(room.bulbIDs)
        for idx in bulbs.indices where memberIDs.contains(bulbs[idx].id) {
            bulbs[idx].state.isOn = true
            bulbs[idx].state.brightness = clamped
        }
        debounce(key: "room-bri-\(room.id)", delayMs: 130) { [weak self] in
            guard let self else { return }
            do {
                try await self.socket.setRoomBrightness(room: room, brightness: clamped)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func setBulbPower(_ bulbID: String, isOn: Bool) {
        guard let idx = bulbs.firstIndex(where: { $0.id == bulbID }) else { return }
        bulbs[idx].state.isOn = isOn
        let bulb = bulbs[idx]
        Task {
            do {
                try await socket.setPower(bulb: bulb, isOn: isOn)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func setBulbBrightness(_ bulbID: String, brightness: Int) {
        guard let idx = bulbs.firstIndex(where: { $0.id == bulbID }) else { return }
        let clamped = max(1, min(100, brightness))
        bulbs[idx].state.isOn = true
        bulbs[idx].state.brightness = clamped
        let bulb = bulbs[idx]

        debounce(key: "bulb-bri-\(bulbID)", delayMs: 120) { [weak self] in
            guard let self else { return }
            do {
                try await self.socket.setBrightness(bulb: bulb, brightness: clamped)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func setBulbColorTemp(_ bulbID: String, percent: Int) {
        guard let idx = bulbs.firstIndex(where: { $0.id == bulbID }) else { return }
        let clamped = max(0, min(100, percent))
        bulbs[idx].state.isOn = true
        bulbs[idx].state.colorMode = .white
        bulbs[idx].state.colorTempPercent = clamped
        let currentBrightness = max(1, bulbs[idx].state.brightness)
        let bulb = bulbs[idx]

        debounce(key: "bulb-ct-\(bulbID)", delayMs: 120) { [weak self] in
            guard let self else { return }
            do {
                try await self.socket.setColorTemp(bulb: bulb, colorTempPercent: clamped, brightness: currentBrightness)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func setBulbRGB(_ bulbID: String, rgb: CyncRGB) {
        guard let idx = bulbs.firstIndex(where: { $0.id == bulbID }) else { return }
        bulbs[idx].state.isOn = true
        bulbs[idx].state.colorMode = .rgb
        bulbs[idx].state.rgb = rgb
        let currentBrightness = max(1, bulbs[idx].state.brightness)
        let bulb = bulbs[idx]

        debounce(key: "bulb-rgb-\(bulbID)", delayMs: 120) { [weak self] in
            guard let self else { return }
            do {
                try await self.socket.setRGB(bulb: bulb, rgb: rgb, brightness: currentBrightness)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Launch at Login

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            errorMessage = "Launch at Login requires running the packaged CyncMenu.app bundle: \(error.localizedDescription)"
        }
    }

    // MARK: - Debounce & System Wake / Network Recovery

    private func debounce(key: String, delayMs: Int, operation: @escaping @MainActor () async -> Void) {
        debounceTasks[key]?.cancel()
        debounceTasks[key] = Task {
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    private func cancelDebouncedTasks() {
        for task in debounceTasks.values {
            task.cancel()
        }
        debounceTasks.removeAll()
    }

    private func setupSystemObservers() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.session != nil else { return }
                await self.socket.reconnect()
            }
        }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isSatisfied = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let recovered = isSatisfied && !self.lastPathWasSatisfied
                self.lastPathWasSatisfied = isSatisfied
                if recovered, self.session != nil {
                    await self.socket.reconnect()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.cyncmenu.pathmonitor", qos: .utility))
        pathMonitor = monitor
    }
}
