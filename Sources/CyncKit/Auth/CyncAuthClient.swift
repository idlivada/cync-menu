import Foundation

public struct CyncAuthClient: Sendable {
    public static let corpID = "1007d2ad150c4000"

    private static let authURL = URL(string: "https://api.gelighting.com/v2/user_auth")!
    private static let requestCodeURL = URL(string: "https://api.gelighting.com/v2/two_factor/email/verifycode")!
    private static let twoFactorAuthURL = URL(string: "https://api.gelighting.com/v2/user_auth/two_factor")!

    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    /// Stage 1: Attempt direct login. If the account requires 2FA (standard for Cync),
    /// automatically requests an email verification code and returns `.twoFactorRequired`.
    public func authenticate(email: String, password: String) async throws -> CyncAuthResult {
        let payload: [String: String] = [
            "corp_id": Self.corpID,
            "email": email,
            "password": password
        ]
        let (data, statusCode) = try await postJSON(url: Self.authURL, body: payload)

        if statusCode == 200 {
            let session = try decodeSession(data: data, email: email)
            return .authenticated(session)
        }

        if statusCode == 400 {
            // GE returns 400 when 2FA is required; trigger email OTP code.
            try await requestTwoFactorCode(email: email)
            return .twoFactorRequired
        }

        if statusCode == 401 || statusCode == 403 {
            throw CyncError.invalidCredentials
        }

        let bodyText = String(data: data, encoding: .utf8) ?? ""
        throw CyncError.httpError(statusCode: statusCode, body: bodyText)
    }

    public func requestTwoFactorCode(email: String) async throws {
        let payload: [String: String] = [
            "corp_id": Self.corpID,
            "email": email,
            "local_lang": "en-us"
        ]
        let (data, statusCode) = try await postJSON(url: Self.requestCodeURL, body: payload)
        guard statusCode == 200 else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw CyncError.twoFactorFailed("Could not send verification email (HTTP \(statusCode)): \(bodyText)")
        }
    }

    /// Stage 2: Complete login with the 6-digit verification code sent via email.
    public func verifyTwoFactor(email: String, password: String, code: String) async throws -> CyncSession {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: String] = [
            "corp_id": Self.corpID,
            "email": email,
            "password": password,
            "two_factor": trimmedCode,
            "resource": "abcdefghijklmnop"
        ]
        let (data, statusCode) = try await postJSON(url: Self.twoFactorAuthURL, body: payload)

        guard statusCode == 200 else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw CyncError.twoFactorFailed("HTTP \(statusCode): \(bodyText)")
        }

        return try decodeSession(data: data, email: email)
    }

    /// Fetches all homes, rooms/groups, and bulbs associated with the signed-in Cync account.
    public func fetchTopology(session: CyncSession) async throws -> CyncTopology {
        let rawHomes = try await fetchRawHomes(session: session)
        let onlineSwitchIDs = Set(rawHomes.filter { $0.isOnline == true }.map { UInt32(clamping: max(0, $0.id)) })

        var homes: [CyncHome] = []
        var rooms: [CyncRoom] = []
        var bulbsByID: [String: CyncBulb] = [:]
        var bulbOrder: [String] = []
        var switchIDToHomeID: [UInt32: Int64] = [:]

        for rawHome in rawHomes {
            // Individual Wi-Fi bulbs also appear in /subscribe/devices and return HTTP 404 on /property.
            guard let property = try await fetchHomeProperties(
                session: session,
                productID: rawHome.productID,
                homeID: rawHome.id
            ) else {
                continue
            }

            guard let rawBulbs = property.bulbsArray, !rawBulbs.isEmpty else {
                continue
            }

            var meshIndexToBulbID: [UInt16: String] = [:]
            var controllerSwitchIDs: [UInt32] = []

            for rawBulb in rawBulbs {
                let deviceID = rawBulb.deviceID
                let remainder = deviceID % rawHome.id
                let meshIndexInt = Int((remainder % 1000) + ((remainder / 1000) * 256))
                let meshID = UInt16(clamping: max(0, meshIndexInt))
                let switchID = UInt32(clamping: max(0, rawBulb.switchID ?? 0))
                let caps = CyncCapabilities.forDeviceType(rawBulb.deviceType, switchID: switchID)
                let bulbID = String(deviceID)

                meshIndexToBulbID[meshID] = bulbID

                if caps.supportsWiFiControl && switchID > 0 {
                    switchIDToHomeID[switchID] = rawHome.id
                    if !controllerSwitchIDs.contains(switchID) {
                        controllerSwitchIDs.append(switchID)
                    }
                }

                // Skip sensor-only entries from controllable bulbs list
                if caps.isSensorOnly || !caps.supportsOnOff {
                    continue
                }

                let bulb = CyncBulb(
                    id: bulbID,
                    deviceID: deviceID,
                    homeID: rawHome.id,
                    homeName: rawHome.name,
                    name: rawBulb.displayName,
                    deviceType: rawBulb.deviceType,
                    meshID: meshID,
                    switchID: switchID,
                    capabilities: caps
                )
                bulbsByID[bulbID] = bulb
                bulbOrder.append(bulbID)
            }

            guard !controllerSwitchIDs.isEmpty else {
                // Remove any bulbs from a home that has no Wi-Fi bridge controller
                for bulbID in meshIndexToBulbID.values {
                    bulbsByID.removeValue(forKey: bulbID)
                    bulbOrder.removeAll { $0 == bulbID }
                }
                continue
            }

            // Prioritize controllers currently reported online by /subscribe/devices
            let prioritizedControllers = controllerSwitchIDs.sorted { lhs, rhs in
                let lhsOnline = onlineSwitchIDs.contains(lhs)
                let rhsOnline = onlineSwitchIDs.contains(rhs)
                if lhsOnline != rhsOnline { return lhsOnline }
                return lhs < rhs
            }

            let home = CyncHome(
                id: rawHome.id,
                productID: rawHome.productID,
                name: rawHome.name,
                controllerSwitchIDs: prioritizedControllers,
                meshIndexToBulbID: meshIndexToBulbID
            )
            homes.append(home)

            // Parse rooms/groups if present
            if let rawGroups = property.groupsArray {
                var homeRoomsByID: [String: CyncRoom] = [:]
                var homeRoomOrder: [String] = []

                for group in rawGroups {
                    let rawDeviceIDs = group.deviceIDArray ?? []
                    let rawSubgroups = group.subgroupIDArray ?? []
                    guard !rawDeviceIDs.isEmpty || !rawSubgroups.isEmpty else { continue }

                    let roomID = "\(rawHome.id)-\(group.groupID)"
                    var roomBulbIDs: [String] = []

                    for rawIdx in rawDeviceIDs {
                        let meshIdx = UInt16(clamping: max(0, (rawIdx % 1000) + ((rawIdx / 1000) * 256)))
                        if let bulbID = meshIndexToBulbID[meshIdx], var bulb = bulbsByID[bulbID] {
                            bulb.roomID = roomID
                            bulb.roomName = group.displayName
                            bulbsByID[bulbID] = bulb
                            roomBulbIDs.append(bulbID)
                        }
                    }

                    let subgroupIDs = rawSubgroups.map { "\(rawHome.id)-\($0)" }
                    let room = CyncRoom(
                        id: roomID,
                        homeID: rawHome.id,
                        homeName: rawHome.name,
                        name: group.displayName,
                        groupID: UInt16(clamping: max(0, group.groupID)),
                        isSubgroup: group.isSubgroup ?? false,
                        bulbIDs: roomBulbIDs,
                        subgroupIDs: subgroupIDs
                    )
                    homeRoomsByID[roomID] = room
                    homeRoomOrder.append(roomID)
                }

                // Link parent room names onto subgroups
                for roomID in homeRoomOrder {
                    guard let room = homeRoomsByID[roomID], !room.isSubgroup else { continue }
                    for subID in room.subgroupIDs {
                        if var sub = homeRoomsByID[subID] {
                            sub.parentRoomName = room.name
                            homeRoomsByID[subID] = sub
                        }
                    }
                }

                for roomID in homeRoomOrder {
                    if let room = homeRoomsByID[roomID] {
                        rooms.append(room)
                    }
                }
            }
        }

        let orderedBulbs = bulbOrder.compactMap { bulbsByID[$0] }
        guard !orderedBulbs.isEmpty else {
            throw CyncError.noDevicesFound
        }

        return CyncTopology(
            homes: homes,
            rooms: rooms,
            bulbs: orderedBulbs,
            switchIDToHomeID: switchIDToHomeID
        )
    }

    /// Diagnostic helper for CLI inspection of raw API home & property responses.
    public func fetchRawDiagnostics(session: CyncSession) async throws -> String {
        let homesURL = URL(string: "https://api.gelighting.com/v2/user/\(session.userID)/subscribe/devices")!
        let (homesData, status) = try await getJSON(url: homesURL, accessToken: session.accessToken)
        var lines: [String] = ["=== /subscribe/devices (HTTP \(status)) ==="]
        lines.append(String(data: homesData, encoding: .utf8) ?? "<binary>")

        if let rawHomes = try? JSONDecoder().decode([RawHome].self, from: homesData) {
            for home in rawHomes {
                let propURL = URL(string: "https://api.gelighting.com/v2/product/\(home.productID)/device/\(home.id)/property")!
                let (propData, propStatus) = try await getJSON(url: propURL, accessToken: session.accessToken)
                lines.append("\n=== /property for home \(home.name) (\(home.id)) (HTTP \(propStatus)) ===")
                lines.append(String(data: propData, encoding: .utf8) ?? "<binary>")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private HTTP Helpers

    private func fetchRawHomes(session: CyncSession) async throws -> [RawHome] {
        let url = URL(string: "https://api.gelighting.com/v2/user/\(session.userID)/subscribe/devices")!
        let (data, statusCode) = try await getJSON(url: url, accessToken: session.accessToken)
        guard statusCode == 200 else {
            throw CyncError.httpError(statusCode: statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        do {
            return try JSONDecoder().decode([RawHome].self, from: data)
        } catch {
            throw CyncError.decodingError("homes: \(error.localizedDescription)")
        }
    }

    private func fetchHomeProperties(session: CyncSession, productID: String, homeID: Int64) async throws -> RawHomeProperty? {
        let url = URL(string: "https://api.gelighting.com/v2/product/\(productID)/device/\(homeID)/property")!
        let (data, statusCode) = try await getJSON(url: url, accessToken: session.accessToken)
        if statusCode == 404 {
            return nil
        }
        guard statusCode == 200 else {
            throw CyncError.httpError(statusCode: statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        do {
            return try JSONDecoder().decode(RawHomeProperty.self, from: data)
        } catch {
            throw CyncError.decodingError("home \(homeID) properties: \(error.localizedDescription)")
        }
    }

    private func postJSON(url: URL, body: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        return (data, statusCode)
    }

    private func getJSON(url: URL, accessToken: String) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(accessToken, forHTTPHeaderField: "Access-Token")
        let (data, response) = try await urlSession.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        return (data, statusCode)
    }

    private func decodeSession(data: Data, email: String) throws -> CyncSession {
        struct AuthResponse: Decodable {
            let user_id: UInt32
            let access_token: String
            let authorize: String
            let refresh_token: String?
            let expire_in: Int?
        }
        do {
            let decoded = try JSONDecoder().decode(AuthResponse.self, from: data)
            let expiresAt = decoded.expire_in.map { Date().addingTimeInterval(TimeInterval($0)) }
            return CyncSession(
                email: email,
                userID: decoded.user_id,
                accessToken: decoded.access_token,
                authorize: decoded.authorize,
                refreshToken: decoded.refresh_token,
                expiresAt: expiresAt
            )
        } catch {
            let raw = String(data: data, encoding: .utf8) ?? ""
            throw CyncError.decodingError("\(error.localizedDescription) | body=\(raw)")
        }
    }
}

// MARK: - Raw API Models

private struct RawHome: Decodable {
    let id: Int64
    let productID: String
    let name: String
    let isOnline: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case productID = "product_id"
        case name
        case isOnline = "is_online"
    }
}

private struct RawHomeProperty: Decodable {
    let bulbsArray: [RawBulb]?
    let groupsArray: [RawGroup]?
}

private struct RawBulb: Decodable {
    let deviceID: Int64
    let displayName: String
    let deviceType: Int
    let switchID: Int64?
}

private struct RawGroup: Decodable {
    let groupID: Int
    let displayName: String
    let deviceIDArray: [Int]?
    let subgroupIDArray: [Int]?
    let isSubgroup: Bool?
}
