import Foundation

/// Pure binary encoder and decoder for the GE Cync Cloud TCP/TLS protocol (port 23779).
public enum CyncPacketCodec {

    // MARK: - Outbound Packet Builders

    /// Login handshake frame (`0x13`).
    public static func loginPacket(userID: UInt32, authorize: String) -> Data {
        let authBytes = Array(authorize.utf8)
        var payload = Data()
        payload.append(0x03)
        payload.appendBigEndian(userID)
        payload.appendBigEndian(UInt16(authBytes.count))
        payload.append(contentsOf: authBytes)
        payload.append(contentsOf: [0x00, 0x00, 0xb4])
        return wrapFrame(type: 0x13, payload: payload)
    }

    /// Periodic keepalive ping (`0xD3`).
    public static func keepalivePacket() -> Data {
        Data([0xd3, 0x00, 0x00, 0x00, 0x00])
    }

    /// Controller reachability ping (`0xA3`). Server replies with `0xAB` if the Wi-Fi controller is online.
    public static func pingControllerPacket(switchID: UInt32, seq: UInt16) -> Data {
        var payload = Data()
        payload.appendBigEndian(switchID)
        payload.appendBigEndian(seq)
        payload.append(0x00)
        return wrapFrame(type: 0xa3, payload: payload)
    }

    /// ACK required in response to every inbound `0x73` packet from the server.
    public static func ackPacket(switchID: UInt32, responseID: UInt16) -> Data {
        var payload = Data()
        payload.appendBigEndian(switchID)
        payload.appendBigEndian(responseID)
        payload.append(0x00)
        return wrapFrame(type: 0x73, payload: payload)
    }

    /// Requests full state table (`0x52`) from a Wi-Fi controller for all bulbs in its home.
    public static func stateRequestPacket(switchID: UInt32, seq: UInt16) -> Data {
        let innerBody: [UInt8] = [0x52, 0x06, 0x00, 0x00, 0x00, 0xff, 0xff, 0x00, 0x00]
        return wrapMeshCommand(switchID: switchID, seq: seq, innerBody: innerBody)
    }

    /// Turn a bulb or room/group on (`0xD0` with state = 1).
    public static func turnOnPacket(switchID: UInt32, meshID: UInt16, seq: UInt16) -> Data {
        let lo = UInt8(meshID & 0xFF)
        let hi = UInt8((meshID >> 8) & 0xFF)
        let innerBody: [UInt8] = [
            0xd0, 0x0d, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            lo, hi,
            0xd0, 0x00, 0x00, 0x01, 0x00, 0x00
        ]
        return wrapMeshCommand(switchID: switchID, seq: seq, innerBody: innerBody)
    }

    /// Turn a bulb or room/group off (`0xD0` with state = 0).
    public static func turnOffPacket(switchID: UInt32, meshID: UInt16, seq: UInt16) -> Data {
        let lo = UInt8(meshID & 0xFF)
        let hi = UInt8((meshID >> 8) & 0xFF)
        let innerBody: [UInt8] = [
            0xd0, 0x0d, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            lo, hi,
            0xd0, 0x00, 0x00, 0x00, 0x00, 0x00
        ]
        return wrapMeshCommand(switchID: switchID, seq: seq, innerBody: innerBody)
    }

    /// Set white color temperature (`0xE2`, `colorTempPercent` in `0...100`).
    public static func colorTempPacket(
        switchID: UInt32,
        meshID: UInt16,
        colorTempPercent: Int,
        seq: UInt16
    ) -> Data {
        let lo = UInt8(meshID & 0xFF)
        let hi = UInt8((meshID >> 8) & 0xFF)
        let ct = UInt8(max(0, min(100, colorTempPercent)))
        let innerBody: [UInt8] = [
            0xe2, 0x0c, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            lo, hi,
            0xe2, 0x00, 0x00, 0x05, ct
        ]
        return wrapMeshCommand(switchID: switchID, seq: seq, innerBody: innerBody)
    }

    /// Combined control (`0xF0`): power, brightness (`0...100`), colorTone, and RGB.
    /// - `colorTone`:
    ///   - `0...100`: White color temperature percentage
    ///   - `254` (`0xFE`): RGB color mode
    ///   - `255` (`0xFF`): Keep current color mode / brightness-only change
    public static func comboControlPacket(
        switchID: UInt32,
        meshID: UInt16,
        isOn: Bool,
        brightness: Int,
        colorTone: UInt8,
        rgb: CyncRGB,
        seq: UInt16
    ) -> Data {
        let lo = UInt8(meshID & 0xFF)
        let hi = UInt8((meshID >> 8) & 0xFF)
        let stateByte: UInt8 = isOn ? 1 : 0
        let briByte = UInt8(max(0, min(100, brightness)))
        let innerBody: [UInt8] = [
            0xf0, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            lo, hi,
            0xf0, 0x00, 0x00,
            stateByte, briByte, colorTone,
            rgb.red, rgb.green, rgb.blue
        ]
        return wrapMeshCommand(switchID: switchID, seq: seq, innerBody: innerBody)
    }

    // MARK: - Framing & Checksum Helpers

    public static func checksum(_ bytes: [UInt8]) -> UInt8 {
        var sum = 0
        for byte in bytes {
            sum += Int(byte)
        }
        return UInt8(sum & 0xFF)
    }

    public static func wrapFrame(type: UInt8, payload: Data) -> Data {
        var frame = Data(capacity: 5 + payload.count)
        frame.append(type)
        frame.appendBigEndian(UInt32(payload.count))
        frame.append(payload)
        return frame
    }

    private static func wrapMeshCommand(switchID: UInt32, seq: UInt16, innerBody: [UInt8]) -> Data {
        var payload = Data()
        payload.appendBigEndian(switchID)
        payload.appendBigEndian(seq)
        payload.append(contentsOf: [0x00, 0x7e, 0x00, 0x00, 0x00, 0x00, 0xf8])
        payload.append(contentsOf: innerBody)
        payload.append(checksum(innerBody))
        payload.append(0x7e)
        return wrapFrame(type: 0x73, payload: payload)
    }

    // MARK: - Inbound Stream Deframer & Decoder

    public struct RawFrame: Sendable, Equatable {
        public let type: UInt8
        public let payload: Data

        public init(type: UInt8, payload: Data) {
            self.type = type
            self.payload = payload
        }
    }

    /// Accumulates arbitrary TCP chunks and emits complete Cync frames.
    public struct FrameBuffer: Sendable {
        private var buffer = Data()

        public init() {}

        public mutating func append(_ chunk: Data) -> [RawFrame] {
            buffer.append(chunk)
            var frames: [RawFrame] = []

            while buffer.count >= 5 {
                let frameType = buffer[buffer.startIndex]
                let length = Int(buffer.readUInt32BE(at: 1))

                // Sanity guard against corrupted stream (> 64KB frame is invalid)
                guard length <= 65_536 else {
                    buffer.removeAll()
                    break
                }

                let totalLength = 5 + length
                guard buffer.count >= totalLength else {
                    break
                }

                let payloadStart = buffer.index(buffer.startIndex, offsetBy: 5)
                let payloadEnd = buffer.index(buffer.startIndex, offsetBy: totalLength)
                let payload = Data(buffer[payloadStart..<payloadEnd])
                frames.append(RawFrame(type: frameType, payload: payload))

                buffer.removeSubrange(buffer.startIndex..<payloadEnd)
            }

            return frames
        }

        public mutating func reset() {
            buffer.removeAll()
        }
    }

    public struct BulbStateUpdate: Sendable, Equatable {
        public let switchID: UInt32
        public let meshIndex: UInt16
        public let isOn: Bool
        public let brightness: Int
        /// Present in full state frames (`0x52` / `0x43`), nil in brightness-only frames (`0xDB`).
        public let colorTempPercent: Int?
        public let rgb: CyncRGB?
        public let isRGBMode: Bool?

        public init(
            switchID: UInt32,
            meshIndex: UInt16,
            isOn: Bool,
            brightness: Int,
            colorTempPercent: Int? = nil,
            rgb: CyncRGB? = nil,
            isRGBMode: Bool? = nil
        ) {
            self.switchID = switchID
            self.meshIndex = meshIndex
            self.isOn = isOn
            self.brightness = brightness
            self.colorTempPercent = colorTempPercent
            self.rgb = rgb
            self.isRGBMode = isRGBMode
        }
    }

    public enum DecodedPacket: Sendable, Equatable {
        case loginAck(statusByte: UInt8?)
        case controllerOnline(switchID: UInt32)
        case commandAck(switchID: UInt32, seq: UInt16)
        case stateUpdates(updates: [BulbStateUpdate], ackNeeded: (switchID: UInt32, responseID: UInt16)?)
        case serverPingAck
        case unknown(type: UInt8, length: Int)

        public static func == (lhs: DecodedPacket, rhs: DecodedPacket) -> Bool {
            switch (lhs, rhs) {
            case (.loginAck(let a), .loginAck(let b)): return a == b
            case (.controllerOnline(let a), .controllerOnline(let b)): return a == b
            case (.commandAck(let s1, let q1), .commandAck(let s2, let q2)): return s1 == s2 && q1 == q2
            case (.stateUpdates(let u1, let a1), .stateUpdates(let u2, let a2)):
                return u1 == u2 && a1?.switchID == a2?.switchID && a1?.responseID == a2?.responseID
            case (.serverPingAck, .serverPingAck): return true
            case (.unknown(let t1, let l1), .unknown(let t2, let l2)): return t1 == t2 && l1 == l2
            default: return false
            }
        }
    }

    public static func decode(_ frame: RawFrame) -> DecodedPacket {
        let p = frame.payload

        switch frame.type {
        case 0x18: // Login ACK
            let status = p.count >= 2 ? p[p.startIndex + 1] : p.first
            return .loginAck(statusByte: status)

        case 0xd8: // Keepalive ACK
            return .serverPingAck

        case 0xab: // Controller ping ACK (171)
            guard p.count >= 4 else { return .unknown(type: frame.type, length: p.count) }
            let switchID = p.readUInt32BE(at: 0)
            return .controllerOnline(switchID: switchID)

        case 0x7b: // Command ACK (123)
            guard p.count >= 6 else { return .unknown(type: frame.type, length: p.count) }
            let switchID = p.readUInt32BE(at: 0)
            let seq = p.readUInt16BE(at: 4)
            return .commandAck(switchID: switchID, seq: seq)

        case 0x73: // Server-to-client command/state (115) — ALWAYS ACK!
            guard p.count >= 6 else { return .unknown(type: frame.type, length: p.count) }
            let switchID = p.readUInt32BE(at: 0)
            let responseID = p.readUInt16BE(at: 4)
            let ack = (switchID: switchID, responseID: responseID)

            var updates: [BulbStateUpdate] = []
            if p.count >= 33 && p[p.startIndex + 13] == 0xdb {
                let meshIdx = UInt16(p[p.startIndex + 21])
                let isOn = p[p.startIndex + 27] > 0
                let bri = isOn ? Int(p[p.startIndex + 28]) : 0
                updates.append(BulbStateUpdate(switchID: switchID, meshIndex: meshIdx, isOn: isOn, brightness: bri))
            } else if p.count >= 48 && p[p.startIndex + 13] == 0x52 {
                // Initial state table: starts at offset 22, repeating 24-byte entries + 2-byte trailer (checksum + 0x7e)
                var offset = 22
                while offset + 24 <= p.count - 2 {
                    let base = p.startIndex + offset
                    let meshIdx = UInt16(p[base + 0])
                    let isOn = p[base + 8] > 0
                    let bri = isOn ? Int(p[base + 12]) : 0
                    let rawCT = Int(p[base + 16])
                    let isRGB = (rawCT == 254)
                    let rgb = CyncRGB(red: p[base + 20], green: p[base + 21], blue: p[base + 22])
                    updates.append(BulbStateUpdate(
                        switchID: switchID,
                        meshIndex: meshIdx,
                        isOn: isOn,
                        brightness: bri,
                        colorTempPercent: isRGB ? nil : min(100, rawCT),
                        rgb: rgb,
                        isRGBMode: isRGB
                    ))
                    offset += 24
                }
            }
            return .stateUpdates(updates: updates, ackNeeded: ack)

        case 0x83: // Broadcast update (131) — no ACK needed
            guard p.count >= 33, p[p.startIndex + 13] == 0xdb else {
                return .unknown(type: frame.type, length: p.count)
            }
            let switchID = p.readUInt32BE(at: 0)
            let meshIdx = UInt16(p[p.startIndex + 21])
            let isOn = p[p.startIndex + 27] > 0
            let bri = isOn ? Int(p[p.startIndex + 28]) : 0
            let update = BulbStateUpdate(switchID: switchID, meshIndex: meshIdx, isOn: isOn, brightness: bri)
            return .stateUpdates(updates: [update], ackNeeded: nil)

        case 0x43: // Full/partial status push (67)
            guard p.count >= 26,
                  p[p.startIndex + 4] == 1,
                  p[p.startIndex + 5] == 1,
                  p[p.startIndex + 6] == 6 else {
                return .unknown(type: frame.type, length: p.count)
            }
            let switchID = p.readUInt32BE(at: 0)
            var updates: [BulbStateUpdate] = []
            var offset = 7
            while p.count - offset >= 19 {
                let base = p.startIndex + offset
                let meshIdx = UInt16(p[base + 3])
                let isOn = p[base + 4] > 0
                let bri = isOn ? Int(p[base + 5]) : 0
                let rawCT = Int(p[base + 6])
                let isRGB = (rawCT == 254)
                let rgb = CyncRGB(red: p[base + 7], green: p[base + 8], blue: p[base + 9])
                updates.append(BulbStateUpdate(
                    switchID: switchID,
                    meshIndex: meshIdx,
                    isOn: isOn,
                    brightness: bri,
                    colorTempPercent: isRGB ? nil : min(100, rawCT),
                    rgb: rgb,
                    isRGBMode: isRGB
                ))
                offset += 19
            }
            return .stateUpdates(updates: updates, ackNeeded: nil)

        default:
            return .unknown(type: frame.type, length: p.count)
        }
    }
}

// MARK: - Big-Endian Data Helpers

extension Data {
    mutating func appendBigEndian(_ value: UInt16) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func appendBigEndian(_ value: UInt32) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    func readUInt16BE(at offset: Int) -> UInt16 {
        let i = index(startIndex, offsetBy: offset)
        return (UInt16(self[i]) << 8) | UInt16(self[i + 1])
    }

    func readUInt32BE(at offset: Int) -> UInt32 {
        let i = index(startIndex, offsetBy: offset)
        return (UInt32(self[i]) << 24)
            | (UInt32(self[i + 1]) << 16)
            | (UInt32(self[i + 2]) << 8)
            | UInt32(self[i + 3])
    }
}
