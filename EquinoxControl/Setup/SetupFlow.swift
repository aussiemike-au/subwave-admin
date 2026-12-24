import Foundation
import Observation

/// Whether the setup wizard is showing, and where it starts.
/// Shown on first launch, from Settings ("Run setup again"), and from the
/// "Pair this device" banner (straight to the pairing step).
@Observable
final class SetupFlow {
    enum Step: Int, CaseIterable {
        case welcome, station, pair, done
    }

    var isPresented: Bool
    var step: Step = .welcome

    init(settings: AppSettings) {
        isPresented = !settings.onboarded || !settings.isStationConfigured
        if settings.isStationConfigured, !settings.onboarded { step = .pair }
        #if DEBUG
        // `-setupStep pair` etc., for simulator checks.
        if let raw = UserDefaults.standard.string(forKey: "setupStep"),
           let s = ["welcome": Step.welcome, "station": .station, "pair": .pair, "done": .done][raw] {
            step = s
            isPresented = true
        }
        #endif
    }

    func open(at step: Step) {
        self.step = step
        isPresented = true
    }
}
