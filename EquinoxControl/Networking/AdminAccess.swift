import Foundation
import Observation

nonisolated struct AdminCredentials: Codable, Sendable, Equatable {
    var username: String
    var password: String

    var authorizationHeader: String {
        "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }
}

/// Decides whether an admin request may be sent at all.
///
/// Sub Wave counts every unauthenticated admin request (even one with no
/// header) toward a 10-strike, 15-minute lockout that never decays, and the
/// public URL shares one lockout bucket with the web console. So:
/// - nothing is sent without credentials;
/// - after a 401 nothing is sent until credentials are re-entered (never retried);
/// - after a 429 nothing is sent until `Retry-After` has passed.
/// These states persist across launches so a relaunch can't add more strikes.
@Observable
final class AdminAccess {
    enum CredentialState: String {
        /// No credentials stored.
        case none
        /// Stored but not yet confirmed. Only the validation request may be sent.
        case unverified
        /// Confirmed by a successful admin request.
        case verified
        /// The server returned 401. Nothing is sent until they're re-entered.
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

    @ObservationIgnored private var credentials: AdminCredentials?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        credentials = Keychain.readCodable(AdminCredentials.self, .subWaveAdmin)
        username = credentials?.username ?? ""
        let stored = defaults.string(forKey: "adminCredentialState").flatMap(CredentialState.init(rawValue:))
        credentialState = credentials == nil ? .none : (stored ?? .unverified)
        lockoutUntil = defaults.object(forKey: "adminLockoutUntil") as? Date
        scheduleLockoutExpiry()
    }

    var isLockedOut: Bool {
        guard let until = lockoutUntil else { return false }
        return until > .now
    }

    /// True when routine admin polling may run.
    var canPoll: Bool { credentialState == .verified && !isLockedOut }

    /// Stores new credentials. They must be verified before polling starts.
    func store(_ new: AdminCredentials) throws {
        try Keychain.writeCodable(new, for: .subWaveAdmin)
        credentials = new
        username = new.username
        credentialState = .unverified
    }

    func clear() throws {
        try Keychain.writeCodable(AdminCredentials?.none, for: .subWaveAdmin)
        credentials = nil
        username = ""
        credentialState = .none
    }

    // MARK: Used by SubWaveClient

    /// Returns credentials if a request may go out now, or throws why not.
    /// `validation` allows the one-off check of unverified credentials.
    func permit(validation: Bool) throws -> AdminCredentials {
        if let until = lockoutUntil {
            if until > .now { throw SubWaveError.lockedOut(until: until) }
            lockoutUntil = nil
        }
        guard let credentials else { throw SubWaveError.noCredentials }
        switch credentialState {
        case .verified: return credentials
        case .unverified where validation: return credentials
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
        if credentials != nil { credentialState = .rejected }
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
}
