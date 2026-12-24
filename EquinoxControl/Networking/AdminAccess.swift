import Foundation
import Observation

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

/// Decides whether an admin request may be sent at all.
///
/// The only credential is a paired device token (`Authorization: Bearer swt_…`).
/// The app never asks for or stores the station's admin password. Sub Wave counts
/// rejected admin requests toward a lockout, so:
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
    /// Set while this device is paired.
    private(set) var paired: PairedDevice? { didSet { persistPairing() } }

    @ObservationIgnored private var token: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Earlier builds could store the admin password as a fallback. Forget it.
        try? Keychain.write(nil, for: .subWaveAdmin)
        token = Keychain.read(.subWaveToken).flatMap { String(data: $0, encoding: .utf8) }
        paired = token == nil ? nil : defaults.data(forKey: "subWavePairedDevice")
            .flatMap { try? JSONDecoder().decode(PairedDevice.self, from: $0) } ?? PairedDevice(id: nil, name: nil, scopes: [])
        let stored = defaults.string(forKey: "adminCredentialState").flatMap(CredentialState.init(rawValue:))
        credentialState = token == nil ? .none : (stored ?? .unverified)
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

    /// Whether the paired token may use routes that need `scope`.
    func allows(_ scope: TokenScope) -> Bool {
        guard usesToken else { return false }
        let scopes = paired?.scopes ?? []
        return scopes.contains(TokenScope.admin.rawValue) || scopes.contains(scope.rawValue)
    }

    /// Polling gate for a route that needs `scope`.
    func canPoll(needing scope: TokenScope) -> Bool { canPoll && allows(scope) }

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

    /// Forgets the token.
    func clearToken() throws {
        try Keychain.write(nil, for: .subWaveToken)
        token = nil
        paired = nil
        credentialState = .none
    }

    // MARK: Used by SubWaveClient

    /// Returns the Authorization header if a request may go out now, or throws why not.
    /// `validation` allows the one-off check of an unverified credential.
    func permit(validation: Bool) throws -> String {
        if let until = lockoutUntil {
            if until > .now { throw SubWaveError.lockedOut(until: until) }
            lockoutUntil = nil
        }
        guard let token else { throw SubWaveError.noCredentials }
        let header = "Bearer " + token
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
        if token != nil { credentialState = .rejected }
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
