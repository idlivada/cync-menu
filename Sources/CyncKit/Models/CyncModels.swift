import Foundation

public struct CyncRGB: Codable, Sendable, Equatable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let white = CyncRGB(red: 255, green: 255, blue: 255)
    public static let zero = CyncRGB(red: 0, green: 0, blue: 0)
}

public enum CyncColorMode: String, Codable, Sendable, Equatable {
    case white
    case rgb
}

public struct CyncLightState: Codable, Sendable, Equatable {
    public var isOn: Bool
    /// 0...100
    public var brightness: Int
    /// 0...100 (0 = warmest ~2000K, 100 = coolest ~7000K)
    public var colorTempPercent: Int
    public var rgb: CyncRGB
    public var colorMode: CyncColorMode

    public init(
        isOn: Bool = false,
        brightness: Int = 100,
        colorTempPercent: Int = 30,
        rgb: CyncRGB = .white,
        colorMode: CyncColorMode = .white
    ) {
        self.isOn = isOn
        self.brightness = max(0, min(100, brightness))
        self.colorTempPercent = max(0, min(100, colorTempPercent))
        self.rgb = rgb
        self.colorMode = colorMode
    }

    public static let minKelvin = 2000
    public static let maxKelvin = 7000

    public var colorTempKelvin: Int {
        let ratio = Double(max(0, min(100, colorTempPercent))) / 100.0
        return Int((Double(Self.minKelvin) + ratio * Double(Self.maxKelvin - Self.minKelvin)).rounded())
    }

    public static func colorTempPercent(fromKelvin kelvin: Int) -> Int {
        let clamped = max(minKelvin, min(maxKelvin, kelvin))
        let ratio = Double(clamped - minKelvin) / Double(maxKelvin - minKelvin)
        return max(0, min(100, Int((ratio * 100.0).rounded())))
    }
}

public struct CyncCapabilities: Codable, Sendable, Equatable {
    public let supportsOnOff: Bool
    public let supportsBrightness: Bool
    public let supportsColorTemp: Bool
    public let supportsRGB: Bool
    public let supportsWiFiControl: Bool
    public let isPlug: Bool
    public let isFan: Bool
    public let isSensorOnly: Bool

    public init(
        supportsOnOff: Bool,
        supportsBrightness: Bool,
        supportsColorTemp: Bool,
        supportsRGB: Bool,
        supportsWiFiControl: Bool,
        isPlug: Bool = false,
        isFan: Bool = false,
        isSensorOnly: Bool = false
    ) {
        self.supportsOnOff = supportsOnOff
        self.supportsBrightness = supportsBrightness
        self.supportsColorTemp = supportsColorTemp
        self.supportsRGB = supportsRGB
        self.supportsWiFiControl = supportsWiFiControl
        self.isPlug = isPlug
        self.isFan = isFan
        self.isSensorOnly = isSensorOnly
    }

    // Known GE Cync deviceType sets derived from community reverse engineering,
    // with resilient defaults for newer Matter-compatible models (> 172).
    private static let knownOnOff: Set<Int> = [
        1,5,6,7,8,9,10,11,13,14,15,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
        47,48,49,51,52,53,54,55,56,57,58,59,61,62,63,64,65,66,67,68,80,81,82,83,85,107,
        128,129,130,131,132,133,134,135,136,137,138,139,140,141,142,143,144,145,146,147,148,149,150,151,152,153,154,155,156,158,159,160,161,162,163,164,165,166,169,170,171,172
    ]
    private static let knownBrightness: Set<Int> = [
        1,5,6,7,8,9,10,11,13,14,15,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,
        47,48,49,55,56,80,81,82,83,85,107,
        128,129,130,131,132,133,134,135,136,137,138,139,140,141,142,143,144,145,146,147,148,149,150,151,152,153,154,155,156,158,159,160,161,162,163,164,165,166,169,170,171
    ]
    private static let knownColorTemp: Set<Int> = [
        5,6,7,8,10,11,14,15,19,20,21,22,23,25,26,28,29,30,31,32,33,34,35,47,80,82,83,85,107,
        129,130,131,132,133,135,136,137,138,139,140,141,142,143,144,145,146,147,153,154,155,156,158,159,160,161,162,163,164,165,166,169,170,171
    ]
    private static let knownRGB: Set<Int> = [
        6,7,8,21,22,23,30,31,32,33,34,35,47,107,
        131,132,133,137,138,139,140,141,142,143,146,147,153,154,155,156,158,159,160,161,162,163,164,165,166,169,170,171
    ]
    private static let knownWiFi: Set<Int> = [
        36,37,38,39,40,47,48,49,51,52,53,54,55,56,57,58,59,61,62,63,64,65,66,67,68,80,81,107,
        128,129,130,131,132,133,134,135,136,137,138,139,140,141,142,143,144,145,146,147,148,149,150,151,152,153,154,155,156,158,159,160,161,162,163,164,165,166,169,170,171,172
    ]
    private static let knownPlugs: Set<Int> = [64, 65, 66, 67, 68, 172]
    private static let knownFans: Set<Int> = [81]
    private static let knownSensorOnly: Set<Int> = [41, 42, 43, 44, 45, 46, 50, 60, 69, 70]

    public static func forDeviceType(_ deviceType: Int, switchID: UInt32) -> CyncCapabilities {
        let isKnown = knownOnOff.contains(deviceType)
            || knownPlugs.contains(deviceType)
            || knownFans.contains(deviceType)
            || knownSensorOnly.contains(deviceType)

        if isKnown {
            return CyncCapabilities(
                supportsOnOff: knownOnOff.contains(deviceType),
                supportsBrightness: knownBrightness.contains(deviceType),
                supportsColorTemp: knownColorTemp.contains(deviceType),
                supportsRGB: knownRGB.contains(deviceType),
                supportsWiFiControl: knownWiFi.contains(deviceType) || switchID > 0,
                isPlug: knownPlugs.contains(deviceType),
                isFan: knownFans.contains(deviceType),
                isSensorOnly: knownSensorOnly.contains(deviceType)
            )
        }

        // Unknown / newer Matter-generation Cync device types (e.g. 173+):
        // Assume full-color dimmable light so newer bulbs work out of the box.
        return CyncCapabilities(
            supportsOnOff: true,
            supportsBrightness: true,
            supportsColorTemp: true,
            supportsRGB: true,
            supportsWiFiControl: switchID > 0,
            isPlug: false,
            isFan: false,
            isSensorOnly: false
        )
    }
}

public struct CyncBulb: Identifiable, Codable, Sendable, Equatable {
    public let id: String          // String(deviceID)
    public let deviceID: Int64
    public let homeID: Int64
    public let homeName: String
    public let name: String
    public let deviceType: Int
    public let meshID: UInt16
    public let switchID: UInt32
    public var roomID: String?
    public var roomName: String?
    public let capabilities: CyncCapabilities
    public var state: CyncLightState

    public init(
        id: String,
        deviceID: Int64,
        homeID: Int64,
        homeName: String,
        name: String,
        deviceType: Int,
        meshID: UInt16,
        switchID: UInt32,
        roomID: String? = nil,
        roomName: String? = nil,
        capabilities: CyncCapabilities,
        state: CyncLightState = CyncLightState()
    ) {
        self.id = id
        self.deviceID = deviceID
        self.homeID = homeID
        self.homeName = homeName
        self.name = name
        self.deviceType = deviceType
        self.meshID = meshID
        self.switchID = switchID
        self.roomID = roomID
        self.roomName = roomName
        self.capabilities = capabilities
        self.state = state
    }
}

public struct CyncRoom: Identifiable, Codable, Sendable, Equatable {
    public let id: String          // "\(homeID)-\(groupID)"
    public let homeID: Int64
    public let homeName: String
    public let name: String
    public let groupID: UInt16
    public let isSubgroup: Bool
    public let bulbIDs: [String]
    public let subgroupIDs: [String]
    public var parentRoomName: String?

    public init(
        id: String,
        homeID: Int64,
        homeName: String,
        name: String,
        groupID: UInt16,
        isSubgroup: Bool,
        bulbIDs: [String],
        subgroupIDs: [String] = [],
        parentRoomName: String? = nil
    ) {
        self.id = id
        self.homeID = homeID
        self.homeName = homeName
        self.name = name
        self.groupID = groupID
        self.isSubgroup = isSubgroup
        self.bulbIDs = bulbIDs
        self.subgroupIDs = subgroupIDs
        self.parentRoomName = parentRoomName
    }
}

public struct CyncHome: Identifiable, Codable, Sendable, Equatable {
    public let id: Int64
    public let productID: String
    public let name: String
    /// Wi-Fi bridge switchIDs in this home capable of relaying TCP commands
    public let controllerSwitchIDs: [UInt32]
    /// Maps meshIndex -> bulb.id
    public let meshIndexToBulbID: [UInt16: String]

    public init(
        id: Int64,
        productID: String,
        name: String,
        controllerSwitchIDs: [UInt32],
        meshIndexToBulbID: [UInt16: String]
    ) {
        self.id = id
        self.productID = productID
        self.name = name
        self.controllerSwitchIDs = controllerSwitchIDs
        self.meshIndexToBulbID = meshIndexToBulbID
    }
}

public struct CyncTopology: Codable, Sendable, Equatable {
    public let homes: [CyncHome]
    public let rooms: [CyncRoom]
    public let bulbs: [CyncBulb]
    /// Maps switchID -> homeID
    public let switchIDToHomeID: [UInt32: Int64]

    public init(
        homes: [CyncHome],
        rooms: [CyncRoom],
        bulbs: [CyncBulb],
        switchIDToHomeID: [UInt32: Int64]
    ) {
        self.homes = homes
        self.rooms = rooms
        self.bulbs = bulbs
        self.switchIDToHomeID = switchIDToHomeID
    }

    public func home(for homeID: Int64) -> CyncHome? {
        homes.first { $0.id == homeID }
    }

    public func bulb(homeID: Int64, meshIndex: UInt16) -> CyncBulb? {
        guard let home = home(for: homeID),
              let bulbID = home.meshIndexToBulbID[meshIndex] else {
            return nil
        }
        return bulbs.first { $0.id == bulbID }
    }
}
