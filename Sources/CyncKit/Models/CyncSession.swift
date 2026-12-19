import Foundation

public struct CyncSession: Codable, Sendable, Equatable {
    public let email: String
    public let userID: UInt32
    public let accessToken: String
    public let authorize: String
    public let refreshToken: String?
    public let expiresAt: Date?

    public init(
        email: String,
        userID: UInt32,
        accessToken: String,
        authorize: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil
    ) {
        self.email = email
        self.userID = userID
        self.accessToken = accessToken
        self.authorize = authorize
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public var isLikelyExpired: Bool {
        guard let expiresAt else { return false }
        return Date() >= expiresAt
    }
}

public enum CyncAuthResult: Sendable {
    case authenticated(CyncSession)
    case twoFactorRequired
}

public enum CyncError: Error, LocalizedError, Sendable {
    case invalidCredentials
    case twoFactorFailed(String)
    case httpError(statusCode: Int, body: String)
    case decodingError(String)
    case noDevicesFound
    case noWiFiControllerAvailable
    case notConnected
    case socketError(String)
    case keychainError(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials:
            return "Invalid email or password."
        case .twoFactorFailed(let message):
            return "Two-factor verification failed: \(message)"
        case .httpError(let statusCode, let body):
            return "Cync API error (HTTP \(statusCode)): \(body)"
        case .decodingError(let detail):
            return "Failed to decode Cync response: \(detail)"
        case .noDevicesFound:
            return "No Cync lights were found on this account. Make sure your bulbs are added to the GE Cync mobile app under your primary account."
        case .noWiFiControllerAvailable:
            return "No Wi-Fi-enabled Cync controller device was found in this home."
        case .notConnected:
            return "Not connected to the Cync cloud server."
        case .socketError(let detail):
            return "Cync connection error: \(detail)"
        case .keychainError(let status):
            return "macOS Keychain error (OSStatus \(status))."
        }
    }
}
