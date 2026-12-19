import Foundation
import Network
import Security

public enum CyncConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting
    case failed(String)
}

public enum CyncSocketEvent: Sendable {
    case connectionStateChanged(CyncConnectionState)
    case controllerOnline(switchID: UInt32)
    case stateUpdated([CyncPacketCodec.BulbStateUpdate])
    case log(String)
}

/// Manages a persistent TLS TCP connection to GE Cync (`cm.gelighting.com:23779`)
/// with handshake, keepalive, ACK tracking, and automatic reconnect.
public actor CyncSocketClient {
    public static let host = "cm.gelighting.com"
    public static let tlsPort: UInt16 = 23779
    public static let plainPort: UInt16 = 23778

    private let queue = DispatchQueue(label: "com.cyncmenu.socket", qos: .userInitiated)
    private var connection: NWConnection?
    private var frameBuffer = CyncPacketCodec.FrameBuffer()
    private var session: CyncSession?
    private var topology: CyncTopology?

    private var isStopped = true
    private var isLoggedIn = false
    private var seqNum: UInt16 = 0
    private var onlineControllers: Set<UInt32> = []
    private var pendingAcks: [UInt16: CheckedContinuation<Bool, Never>] = [:]

    private var keepaliveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0

    private var eventContinuation: AsyncStream<CyncSocketEvent>.Continuation?
    public nonisolated let events: AsyncStream<CyncSocketEvent>

    public init() {
        var continuation: AsyncStream<CyncSocketEvent>.Continuation!
        self.events = AsyncStream { cont in
            continuation = cont
        }
        self.eventContinuation = continuation
    }

    public func start(session: CyncSession, topology: CyncTopology) async {
        self.session = session
        self.topology = topology
        self.isStopped = false
        self.reconnectAttempt = 0
        await connectNow()
    }

    public func updateTopology(_ topology: CyncTopology) {
        self.topology = topology
    }

    public func reconnect() async {
        guard !isStopped else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        await connectNow()
    }

    public func stop() {
        isStopped = true
        isLoggedIn = false
        keepaliveTask?.cancel()
        keepaliveTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        cancelAllPendingAcks()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        frameBuffer.reset()
        emit(.connectionStateChanged(.disconnected))
    }

    // MARK: - High-Level Control Commands

    public func requestAllStates() async throws {
        guard let topology else { return }
        for home in topology.homes {
            guard let controller = preferredController(forHomeID: home.id) else { continue }
            let seq = nextSeq()
            let packet = CyncPacketCodec.stateRequestPacket(switchID: controller, seq: seq)
            try await sendRaw(packet)
        }
    }

    public func setPower(bulb: CyncBulb, isOn: Bool) async throws {
        try await sendWithControllerFallback(homeID: bulb.homeID, preferredSwitchID: bulb.switchID) { controller, seq in
            isOn
                ? CyncPacketCodec.turnOnPacket(switchID: controller, meshID: bulb.meshID, seq: seq)
                : CyncPacketCodec.turnOffPacket(switchID: controller, meshID: bulb.meshID, seq: seq)
        }
    }

    public func setBrightness(bulb: CyncBulb, brightness: Int) async throws {
        let clamped = max(1, min(100, brightness))
        try await sendWithControllerFallback(homeID: bulb.homeID, preferredSwitchID: bulb.switchID) { controller, seq in
            CyncPacketCodec.comboControlPacket(
                switchID: controller,
                meshID: bulb.meshID,
                isOn: true,
                brightness: clamped,
                colorTone: 0xFF, // preserve current white/RGB mode
                rgb: .white,
                seq: seq
            )
        }
    }

    public func setColorTemp(bulb: CyncBulb, colorTempPercent: Int, brightness: Int? = nil) async throws {
        let clampedCT = max(0, min(100, colorTempPercent))
        if let brightness {
            let clampedBri = max(1, min(100, brightness))
            try await sendWithControllerFallback(homeID: bulb.homeID, preferredSwitchID: bulb.switchID) { controller, seq in
                CyncPacketCodec.comboControlPacket(
                    switchID: controller,
                    meshID: bulb.meshID,
                    isOn: true,
                    brightness: clampedBri,
                    colorTone: UInt8(clampedCT),
                    rgb: .zero,
                    seq: seq
                )
            }
        } else {
            try await sendWithControllerFallback(homeID: bulb.homeID, preferredSwitchID: bulb.switchID) { controller, seq in
                CyncPacketCodec.colorTempPacket(
                    switchID: controller,
                    meshID: bulb.meshID,
                    colorTempPercent: clampedCT,
                    seq: seq
                )
            }
        }
    }

    public func setRGB(bulb: CyncBulb, rgb: CyncRGB, brightness: Int) async throws {
        let clampedBri = max(1, min(100, brightness))
        try await sendWithControllerFallback(homeID: bulb.homeID, preferredSwitchID: bulb.switchID) { controller, seq in
            CyncPacketCodec.comboControlPacket(
                switchID: controller,
                meshID: bulb.meshID,
                isOn: true,
                brightness: clampedBri,
                colorTone: 0xFE, // 254 = RGB mode
                rgb: rgb,
                seq: seq
            )
        }
    }

    public func setRoomPower(room: CyncRoom, isOn: Bool) async throws {
        try await sendWithControllerFallback(homeID: room.homeID, preferredSwitchID: 0) { controller, seq in
            isOn
                ? CyncPacketCodec.turnOnPacket(switchID: controller, meshID: room.groupID, seq: seq)
                : CyncPacketCodec.turnOffPacket(switchID: controller, meshID: room.groupID, seq: seq)
        }
    }

    public func setRoomBrightness(room: CyncRoom, brightness: Int) async throws {
        let clamped = max(1, min(100, brightness))
        try await sendWithControllerFallback(homeID: room.homeID, preferredSwitchID: 0) { controller, seq in
            CyncPacketCodec.comboControlPacket(
                switchID: controller,
                meshID: room.groupID,
                isOn: true,
                brightness: clamped,
                colorTone: 0xFF,
                rgb: .white,
                seq: seq
            )
        }
    }

    // MARK: - Connection Lifecycle

    private func connectNow() async {
        keepaliveTask?.cancel()
        keepaliveTask = nil
        cancelAllPendingAcks()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        frameBuffer.reset()
        isLoggedIn = false

        emit(.connectionStateChanged(reconnectAttempt == 0 ? .connecting : .reconnecting))

        // GE's Xlink cloud endpoint on 23779 uses a certificate whose CN may not match cm.gelighting.com,
        // so we configure TLS with a custom verify block (mirroring cync_lights / pycync).
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tlsOptions.securityProtocolOptions,
            { _, _, completion in
                completion(true)
            },
            queue
        )
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 60

        let params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(Self.host),
            port: NWEndpoint.Port(rawValue: Self.tlsPort)!
        )
        let conn = NWConnection(to: endpoint, using: params)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            Task {
                await self?.handleConnectionState(state)
            }
        }
        conn.start(queue: queue)
    }

    private func handleConnectionState(_ state: NWConnection.State) async {
        switch state {
        case .ready:
            emit(.log("TLS socket connected to \(Self.host):\(Self.tlsPort)"))
            reconnectAttempt = 0
            startReceiveLoop()
            await performHandshake()

        case .waiting(let error):
            emit(.log("Socket waiting: \(error.localizedDescription)"))
            emit(.connectionStateChanged(.reconnecting))

        case .failed(let error):
            emit(.log("Socket failed: \(error.localizedDescription)"))
            isLoggedIn = false
            cancelAllPendingAcks()
            emit(.connectionStateChanged(.failed(error.localizedDescription)))
            scheduleReconnect()

        case .cancelled:
            isLoggedIn = false
            cancelAllPendingAcks()

        default:
            break
        }
    }

    private func performHandshake() async {
        guard let session else { return }
        do {
            let login = CyncPacketCodec.loginPacket(userID: session.userID, authorize: session.authorize)
            try await sendRaw(login)
            isLoggedIn = true
            emit(.connectionStateChanged(.connected))
            startKeepaliveLoop()
            await discoverControllersAndInitialState()
        } catch {
            emit(.log("Handshake failed: \(error.localizedDescription)"))
            scheduleReconnect()
        }
    }

    private func discoverControllersAndInitialState() async {
        guard let topology else { return }
        onlineControllers.removeAll()

        // Ping every Wi-Fi controller in every home
        for home in topology.homes {
            for controller in home.controllerSwitchIDs {
                let seq = nextSeq()
                let ping = CyncPacketCodec.pingControllerPacket(switchID: controller, seq: seq)
                try? await sendRaw(ping)
                try? await Task.sleep(for: .milliseconds(120))
            }
        }

        // Wait briefly for 0xAB replies, then request initial state from each home
        try? await Task.sleep(for: .milliseconds(600))
        try? await requestAllStates()
    }

    private func startKeepaliveLoop() {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                guard !Task.isCancelled else { break }
                try? await self?.sendRaw(CyncPacketCodec.keepalivePacket())
            }
        }
    }

    private func scheduleReconnect() {
        guard !isStopped else { return }
        reconnectTask?.cancel()
        reconnectAttempt += 1
        let delaySeconds = min(30, Int(pow(2.0, Double(min(reconnectAttempt, 5)))))
        emit(.log("Reconnecting in \(delaySeconds)s (attempt \(reconnectAttempt))"))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            await self?.connectNow()
        }
    }

    // MARK: - Receiving & Dispatching

    private func startReceiveLoop() {
        guard let conn = connection else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            Task {
                await self?.handleReceive(data: data, isComplete: isComplete, error: error)
            }
        }
    }

    private func handleReceive(data: Data?, isComplete: Bool, error: NWError?) async {
        if let data, !data.isEmpty {
            let frames = frameBuffer.append(data)
            for frame in frames {
                await handleDecodedFrame(CyncPacketCodec.decode(frame))
            }
        }

        if let error {
            emit(.log("Receive error: \(error.localizedDescription)"))
            isLoggedIn = false
            scheduleReconnect()
            return
        }

        if isComplete {
            emit(.log("Server closed connection"))
            isLoggedIn = false
            scheduleReconnect()
            return
        }

        if !isStopped {
            startReceiveLoop()
        }
    }

    private func handleDecodedFrame(_ decoded: CyncPacketCodec.DecodedPacket) async {
        switch decoded {
        case .loginAck(let status):
            emit(.log("Login ACK received (status=\(status.map(String.init) ?? "nil"))"))

        case .controllerOnline(let switchID):
            onlineControllers.insert(switchID)
            emit(.controllerOnline(switchID: switchID))

        case .commandAck(_, let seq):
            if let cont = pendingAcks.removeValue(forKey: seq) {
                cont.resume(returning: true)
            }

        case .stateUpdates(let updates, let ackNeeded):
            if let ack = ackNeeded {
                let ackPacket = CyncPacketCodec.ackPacket(switchID: ack.switchID, responseID: ack.responseID)
                try? await sendRaw(ackPacket)
                onlineControllers.insert(ack.switchID)
            }
            if !updates.isEmpty {
                emit(.stateUpdated(updates))
            }

        case .serverPingAck:
            break

        case .unknown(let type, let length):
            emit(.log("Unhandled packet type=0x\(String(type, radix: 16)) len=\(length)"))
        }
    }

    // MARK: - Command Sending with Controller Fallback

    private func sendWithControllerFallback(
        homeID: Int64,
        preferredSwitchID: UInt32,
        buildPacket: (UInt32, UInt16) -> Data
    ) async throws {
        guard isLoggedIn, connection != nil else {
            throw CyncError.notConnected
        }

        let controllers = candidateControllers(forHomeID: homeID, preferredSwitchID: preferredSwitchID)
        guard !controllers.isEmpty else {
            throw CyncError.noWiFiControllerAvailable
        }

        let maxAttempts = min(max(controllers.count, 3), 5)
        for attempt in 0..<maxAttempts {
            let controller = controllers[attempt % controllers.count]
            let seq = nextSeq()
            let packet = buildPacket(controller, seq)
            try await sendRaw(packet)

            let acked = await waitForAck(seq: seq, timeoutMilliseconds: 550)
            if acked {
                return
            }
        }
    }

    private func waitForAck(seq: UInt16, timeoutMilliseconds: Int) async -> Bool {
        await withCheckedContinuation { continuation in
            pendingAcks[seq] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(timeoutMilliseconds))
                await self?.timeoutAck(seq: seq)
            }
        }
    }

    private func timeoutAck(seq: UInt16) {
        if let cont = pendingAcks.removeValue(forKey: seq) {
            cont.resume(returning: false)
        }
    }

    private func cancelAllPendingAcks() {
        let all = pendingAcks
        pendingAcks.removeAll()
        for cont in all.values {
            cont.resume(returning: false)
        }
    }

    private func candidateControllers(forHomeID homeID: Int64, preferredSwitchID: UInt32) -> [UInt32] {
        guard let home = topology?.home(for: homeID) else { return [] }
        var result: [UInt32] = []

        // 1. The bulb itself if it is an online Wi-Fi controller
        if preferredSwitchID > 0 && onlineControllers.contains(preferredSwitchID) {
            result.append(preferredSwitchID)
        }
        // 2. Other online Wi-Fi controllers in the same home
        for id in home.controllerSwitchIDs where onlineControllers.contains(id) && !result.contains(id) {
            result.append(id)
        }
        // 3. Fallback: preferred switch even if not yet ping-acked, then all configured controllers
        if preferredSwitchID > 0 && home.controllerSwitchIDs.contains(preferredSwitchID) && !result.contains(preferredSwitchID) {
            result.append(preferredSwitchID)
        }
        for id in home.controllerSwitchIDs where !result.contains(id) {
            result.append(id)
        }
        return result
    }

    private func preferredController(forHomeID homeID: Int64) -> UInt32? {
        candidateControllers(forHomeID: homeID, preferredSwitchID: 0).first
    }

    private func sendRaw(_ data: Data) async throws {
        guard let conn = connection else {
            throw CyncError.notConnected
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: CyncError.socketError(error.localizedDescription))
                } else {
                    cont.resume(returning: ())
                }
            })
        }
    }

    private func nextSeq() -> UInt16 {
        seqNum = seqNum == UInt16.max ? 1 : (seqNum + 1)
        return seqNum
    }

    private func emit(_ event: CyncSocketEvent) {
        eventContinuation?.yield(event)
    }
}
