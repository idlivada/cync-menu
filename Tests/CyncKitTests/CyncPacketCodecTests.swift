import CyncKit
import Foundation

@main
struct CyncPacketCodecSelfTest {
    static func main() {
        var passed = 0
        var failed = 0

        func check(_ name: String, _ condition: Bool, _ detail: String = "") {
            if condition {
                passed += 1
                print("  PASS: \(name)")
            } else {
                failed += 1
                print("  FAIL: \(name) \(detail)")
            }
        }

        print("Running CyncPacketCodec self-tests...")

        // 1. Login packet
        let login = CyncPacketCodec.loginPacket(userID: 0x01020304, authorize: "ABCD")
        let expectedLogin: [UInt8] = [
            0x13, 0x00, 0x00, 0x00, 0x0e,
            0x03,
            0x01, 0x02, 0x03, 0x04,
            0x00, 0x04,
            0x41, 0x42, 0x43, 0x44,
            0x00, 0x00, 0xb4
        ]
        check("loginPacket", Array(login) == expectedLogin)

        // 2. Turn On / Off packets
        let onPacket = CyncPacketCodec.turnOnPacket(switchID: 0x11223344, meshID: 0x0105, seq: 0x0007)
        let expectedOn: [UInt8] = [
            0x73, 0x00, 0x00, 0x00, 0x1f,
            0x11, 0x22, 0x33, 0x44,
            0x00, 0x07,
            0x00, 0x7e, 0x00, 0x00, 0x00, 0x00, 0xf8,
            0xd0, 0x0d, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x05, 0x01,
            0xd0, 0x00, 0x00, 0x01, 0x00, 0x00,
            0xb4, 0x7e
        ]
        check("turnOnPacket", Array(onPacket) == expectedOn)

        let offPacket = CyncPacketCodec.turnOffPacket(switchID: 0x11223344, meshID: 0x0105, seq: 0x0008)
        check("turnOffPacket", offPacket.count == 36 && offPacket[31] == 0x00 && offPacket[34] == 0xb3)

        // 3. Color temperature packet
        let ctPacket = CyncPacketCodec.colorTempPacket(switchID: 0x00000010, meshID: 0x0003, colorTempPercent: 50, seq: 1)
        let expectedCT: [UInt8] = [
            0x73, 0x00, 0x00, 0x00, 0x1e,
            0x00, 0x00, 0x00, 0x10,
            0x00, 0x01,
            0x00, 0x7e, 0x00, 0x00, 0x00, 0x00, 0xf8,
            0xe2, 0x0c, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x03, 0x00,
            0xe2, 0x00, 0x00, 0x05, 0x32,
            0x0a, 0x7e
        ]
        check("colorTempPacket", Array(ctPacket) == expectedCT)

        // 4. Combo control RGB packet
        let rgb = CyncRGB(red: 255, green: 128, blue: 0)
        let comboPacket = CyncPacketCodec.comboControlPacket(
            switchID: 0x00000020,
            meshID: 0x0002,
            isOn: true,
            brightness: 80,
            colorTone: 254,
            rgb: rgb,
            seq: 2
        )
        let expectedCombo: [UInt8] = [
            0x73, 0x00, 0x00, 0x00, 0x22,
            0x00, 0x00, 0x00, 0x20,
            0x00, 0x02,
            0x00, 0x7e, 0x00, 0x00, 0x00, 0x00, 0xf8,
            0xf0, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x02, 0x00,
            0xf0, 0x00, 0x00,
            0x01, 0x50, 0xfe, 0xff, 0x80, 0x00,
            0xc0, 0x7e
        ]
        check("comboControlRGBPacket", Array(comboPacket) == expectedCombo)

        // 5. State request packet
        let stateReq = CyncPacketCodec.stateRequestPacket(switchID: 0x00000099, seq: 3)
        let expectedStateReq: [UInt8] = [
            0x73, 0x00, 0x00, 0x00, 0x18,
            0x00, 0x00, 0x00, 0x99,
            0x00, 0x03,
            0x00, 0x7e, 0x00, 0x00, 0x00, 0x00, 0xf8,
            0x52, 0x06, 0x00, 0x00, 0x00, 0xff, 0xff, 0x00, 0x00,
            0x56, 0x7e
        ]
        check("stateRequestPacket", Array(stateReq) == expectedStateReq)

        // 6. FrameBuffer chunk reassembly
        var combined = Data()
        combined.append(CyncPacketCodec.pingControllerPacket(switchID: 42, seq: 1))
        combined.append(CyncPacketCodec.keepalivePacket())
        var buffer = CyncPacketCodec.FrameBuffer()
        var parsed: [CyncPacketCodec.RawFrame] = []
        var idx = 0
        while idx < combined.count {
            let end = min(combined.count, idx + 3)
            parsed.append(contentsOf: buffer.append(combined[idx..<end]))
            idx = end
        }
        check(
            "frameBufferReassembly",
            parsed.count == 2 && parsed[0].type == 0xa3 && parsed[0].payload.count == 7 && parsed[1].type == 0xd3
        )

        // 7. Decode 0x43 full state push
        var p43 = Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x01, 0x06])
        var rec1 = [UInt8](repeating: 0, count: 19)
        rec1[3] = 4; rec1[4] = 1; rec1[5] = 75; rec1[6] = 40
        p43.append(contentsOf: rec1)
        var rec2 = [UInt8](repeating: 0, count: 19)
        rec2[3] = 7; rec2[4] = 1; rec2[5] = 90; rec2[6] = 254; rec2[7] = 10; rec2[8] = 200; rec2[9] = 255
        p43.append(contentsOf: rec2)

        if case .stateUpdates(let updates, let ack) = CyncPacketCodec.decode(.init(type: 0x43, payload: p43)) {
            check(
                "decodeStatePush43",
                ack == nil && updates.count == 2
                    && updates[0].meshIndex == 4 && updates[0].isOn && updates[0].brightness == 75
                    && updates[0].colorTempPercent == 40 && updates[0].isRGBMode == false
                    && updates[1].meshIndex == 7 && updates[1].isRGBMode == true
                    && updates[1].rgb == CyncRGB(red: 10, green: 200, blue: 255)
            )
        } else {
            check("decodeStatePush43", false, "Did not decode as .stateUpdates")
        }

        // 8. Decode 0x73 (with ACK) & 0x7B (command ACK)
        var p73 = [UInt8](repeating: 0, count: 33)
        p73[3] = 9; p73[5] = 0x2a; p73[13] = 0xdb; p73[21] = 6; p73[27] = 1; p73[28] = 65
        if case .stateUpdates(let updates, let ack) = CyncPacketCodec.decode(.init(type: 0x73, payload: Data(p73))) {
            check(
                "decode73WithAck",
                ack?.switchID == 9 && ack?.responseID == 42
                    && updates.count == 1 && updates[0].meshIndex == 6
                    && updates[0].isOn && updates[0].brightness == 65
            )
        } else {
            check("decode73WithAck", false)
        }

        let d7b = CyncPacketCodec.decode(.init(type: 0x7b, payload: Data([0x00, 0x00, 0x00, 0x09, 0x00, 0x15])))
        check("decode7BCommandAck", d7b == .commandAck(switchID: 9, seq: 21))

        // 9. Decode 48-byte single-bulb 0x73 / 0x52 initial state table
        let p52Single: [UInt8] = [
            0x00, 0x01, 0x02, 0x03, 0x00, 0x66, 0x00, 0x7e, 0x00, 0x00, 0x00, 0x00,
            0xf9, 0x52, 0x1e, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00,
            0x02, 0x00, 0x6b, 0x01, 0x00, 0x00, 0x6b, 0x01, 0x01, 0x00, 0x00, 0x00,
            0x64, 0x00, 0x00, 0x00, 0xfe, 0x00, 0x00, 0x00, 0x00, 0x50, 0xff, 0x00,
            0xfe, 0x7e
        ]
        if case .stateUpdates(let updates, let ack) = CyncPacketCodec.decode(.init(type: 0x73, payload: Data(p52Single))) {
            check(
                "decode52SingleBulbState",
                ack?.switchID == 0x00010203 && ack?.responseID == 0x0066
                    && updates.count == 1
                    && updates[0].meshIndex == 2
                    && updates[0].isOn == true
                    && updates[0].brightness == 100
                    && updates[0].isRGBMode == true
                    && updates[0].rgb == CyncRGB(red: 0, green: 80, blue: 255)
            )
        } else {
            check("decode52SingleBulbState", false)
        }

        print("Results: \(passed) passed, \(failed) failed")
        if failed > 0 {
            exit(1)
        }
    }
}
