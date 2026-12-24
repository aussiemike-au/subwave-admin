import Foundation
import Observation

nonisolated struct AdminCredentials: Codable, Sendable, Equatable {
    var username: String
    var password: String

    var authorizationHeader: String {
        "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }
}

/// What an operator token may do (SUB/WAVE 1.38, S6). `admin` meets every scope.
nonisolated enum TokenScope: String, Codable, Sendable, CaseIterable {
    case read, air, shows, stream, mic, admin
}

/// The paired device as the server described it. Not secret: the token itself
/// lives only in the Keychain.
nonisolated struct PairedDevice: Codable, Sendable, Equatable {
    var id: String?
    var name: String?
    var scopes: [String]

    var scopeList: String { scopes.isEmpty ? "none" : scopes.joined(separator: ", ") }
}

/// Decides whether an admin request may be sent at all, and with which credential.
///
/// A paired device token (`Authorization: Bearer swt_…`) is used whenever one is
/// stored; the admin password is the fallback. Sub Wave counts every
/// unauthenticated admin request toward a 10-strike, 15-minute lockout (tokens
/// have their own counter, so a bad token can't lock out the web console). So:
/// - nothing is sent without a credential;
/// - after a 401 nothing is sent until the credential is replaced (never retried);
/// - after a 429 nothing is sent until `Retry-After` has passed.
/// These states persist across launches so a relaunch can't add more strikes.
@Observable
final class AdminAccess {
    enum CredentialState: String {
        /// No credential stored.
        case none
        /// Stored but not yet confirmed. Only the validation request may be sent.
        case unverified
        /// Confirmed by a successful admin request.
        case verified
        /// The server returned 401. Nothing is sent until it's replaced.
        case rejected
    }

    private(set) var credentialState: CredentialState { didSet { persist() } }
    private(set) var lockoutUntil: Date? {
        didSet {
            persist()
            scheduleLockoutExpiry()
        }
    }
    private(set) var username: String = ""
    /// Set while this device is paired; the token takes precedence over the password.
    private(set) var paired: PairedDevice? { didSet { persistPairing() } }
    private(set) var hasPassword = false

    @ObservationIgnored private var credentials: AdminCredentials?
    @ObservationIgnored private var token: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        credentials = Keychain.readCodable(AdminCredentials.self, .subWaveAdmin)
        token = Keychain.read(.subWaveToken).flatMap { String(data: $0, encoding: .utf8) }
        hasPassword = credentials != nil
        username = credentials?.username ?? ""
        paired = token == nil ? nil : defaults.data(forKey: "subWavePairedDevice")
            .flatMap { try? JSONDecoder().decode(PairedDevice.self, from: $0) } ?? PairedDevice(id: nil, name: nil, scopes: [])
        let stored = defaults.string(forKey: "adminCredentialState").flatMap(CredentialState.init(rawValue:))
        credentialState = (credentials == nil && token == nil) ? .none : (stored ?? .unverified)
        lockoutUntil = defaults.object(forKey: "adminLockoutUntil") as? Date
        scheduleLockoutExpiry()
    }

    var usesToken: Bool { token != nil }

    var isLockedOut: Bool {
        guard let until = lockoutUntil else { return false }
        return until > .now
    }

    /// True when routine admin polling may run.
    var canPoll: Bool { credentialState == .verified && !isLockedOut }

    /// Whether the active credential may use routes that need `scope`.
    /// The password is the full admin login; a token has only what it was paired with.
    func allows(_ scope: TokenScope) -> Bool {
        guard usesToken else { return true }
        let scopes = paired?.scopes ?? []
        return scopes.contains(TokenScope.admin.rawValue) || scopes.contains(scope.rawValue)
    }

    /// Polling gate for a route that needs `scope`.
    func canPoll(needing scope: TokenScope) -> Bool { canPoll && allows(scope) }

    // MARK: Password

    /// Stores new credentials. Without a token they must be verified before polling starts.
    func store(_ new: AdminCredentials) throws {
        try Keychain.writeCodable(new, for: .subWaveAdmin)
        credentials = new
        username = new.username
        hasPassword = true
        if !usesToken { credentialState = .unverified }
    }

    func clear() throws {
        try Keychain.writeCodable(AdminCredentials?.none, for: .subWaveAdmin)
        credentials = nil
        username = ""
        hasPassword = false
        if !usesToken { credentialState = .none }
    }

    // MARK: Device token

    /// Stores a token just issued by `POST /pair`. The server only issues a
    /// token for a correct code, so it starts verified.
    func storeToken(_ newToken: String, device: PairedDevice) throws {
        try Keychain.write(Data(newToken.utf8), for: .subWaveToken)
        token = newToken
        paired = device
        lockoutUntil = nil
        credentialState = .verified
    }

    /// Refreshes the name and scopes from `GET /tokens/me`.
    func updatePairing(_ device: PairedDevice) {
        guard usesToken else { return }
        paired = device
    }

    /// Forgets the token. The password, if any, must be verified again.
    func clearToken() throws {
        try Keychain.write(nil, for: .subWaveToken)
        token = nil
        paired = nil
        credentialState = credentials == nil ? .none : .unverified
    }

    // MARK: Used by SubWaveClient

    /// Returns the Authorization header if a request may go out now, or throws why not.
    /// `validation` allows the one-off check of an unverified credential.
    func permit(validation: Bool) throws -> String {
        if let until = lockoutUntil {
            if until > .now { throw SubWaveError.lockedOut(until: until) }
            lockoutUntil = nil
        }
        let header: String
        if let token {
            header = "Bearer " + token
        } else if let credentials {
            header = credentials.authorizationHeader
        } else {
            throw SubWaveError.noCredentials
        }
        switch credentialState {
        case .verified: return header
        case .unverified where validation: return header
        case .unverified: throw SubWaveError.notVerified
        case .rejected: throw SubWaveError.credentialsRejected
        case .none: throw SubWaveError.noCredentials
        }
    }

    func recordSuccess() {
        if credentialState == .unverified { credentialState = .verified }
        lockoutUntil = nil
    }

    func recordRejected() {
        if credentials != nil || token != nil { credentialState = .rejected }
    }

    func recordLockout(retryAfter seconds: TimeInterval) {
        lockoutUntil = Date.now.addingTimeInterval(seconds)
    }

    /// Clears the lockout when it runs out, so observers (and polling) resume.
    private func scheduleLockoutExpiry() {
        expiryTask?.cancel()
        guard let until = lockoutUntil else { return }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled, let self, let current = self.lockoutUntil, current <= .now else { return }
            self.lockoutUntil = nil
        }
    }

    private func persist() {
        defaults.set(credentialState.rawValue, forKey: "adminCredentialState")
        defaults.set(lockoutUntil, forKey: "adminLockoutUntil")
    }

    private func persistPairing() {
        defaults.set(paired.flatMap { try? JSONEncoder().encode($0) }, forKey: "subWavePairedDevice")
    }
}
