import LocalAuthentication
import SwiftUI

/// Face ID gate on launch, and again after the app has been in the background
/// for longer than `relockAfter`. `confirm(_:)` is for Tier 3+ Debug actions.
@Observable
final class AppLock {
    private(set) var isUnlocked = false
    private(set) var isAuthenticating = false
    private(set) var problem: String?
    /// True when this build can't use Face ID at all (no usage description, or
    /// no passcode on a simulator). Debug builds may continue past the lock.
    private(set) var canBypass = false

    private var backgroundedAt: Date?
    private static let relockAfter: TimeInterval = 60

    /// Face ID crashes the app if the Info.plist lacks this key, so check first.
    private var hasUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSFaceIDUsageDescription") != nil
    }

    func unlock() async {
        guard !isUnlocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        if await evaluate(reason: "Unlock Equinox Control") {
            isUnlocked = true
            problem = nil
        }
    }

    /// A fresh authentication for a disruptive action, regardless of lock state.
    func confirm(_ reason: String) async -> Bool {
        await evaluate(reason: reason)
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundedAt = .now
        case .active:
            if let at = backgroundedAt, Date.now.timeIntervalSince(at) > Self.relockAfter {
                isUnlocked = false
            }
            backgroundedAt = nil
        default:
            break
        }
    }

    init() {
        #if DEBUG
        // For simulator runs and UI tests, where Face ID can't be satisfied.
        if ProcessInfo.processInfo.arguments.contains("-skipAppLock") { isUnlocked = true }
        #endif
    }

    #if DEBUG
    func bypassForDevelopment() {
        isUnlocked = true
    }
    #endif

    private func evaluate(reason: String) async -> Bool {
        guard hasUsageDescription else {
            problem = "Face ID isn't configured in this build: NSFaceIDUsageDescription is missing from the Info.plist."
            canBypass = true
            return false
        }

        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            problem = error?.localizedDescription ?? "This device can't authenticate."
            canBypass = (error as? LAError)?.code == .passcodeNotSet
            return false
        }

        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel {
            problem = nil
            return false
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}
