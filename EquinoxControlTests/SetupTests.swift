import Foundation
import Testing
@testable import EquinoxControl

@MainActor
struct SetupTests {
    @Test func stationAddressBecomesAPIBase() {
        #expect(AppSettings.apiURL(fromStationAddress: "myradio.app") == "https://myradio.app/api")
        #expect(AppSettings.apiURL(fromStationAddress: "  https://myradio.app/ ") == "https://myradio.app/api")
        #expect(AppSettings.apiURL(fromStationAddress: "https://myradio.app/admin/dash") == "https://myradio.app/api")
        #expect(AppSettings.apiURL(fromStationAddress: "https://myradio.app/api") == "https://myradio.app/api")
        #expect(AppSettings.apiURL(fromStationAddress: "http://192.168.1.20:7700") == "http://192.168.1.20:7700/api")
        #expect(AppSettings.apiURL(fromStationAddress: "https://example.com/radio/listen?x=1") == "https://example.com/radio/api")
        #expect(AppSettings.apiURL(fromStationAddress: "") == nil)
        #expect(AppSettings.apiURL(fromStationAddress: "ftp://x.y") == nil)
    }

    @Test func newInstallStartsBlankAndNeedsSetup() {
        let d = UserDefaults(suiteName: "SetupTests.new")!
        d.removePersistentDomain(forName: "SetupTests.new")
        let s = AppSettings(defaults: d)
        #expect(s.publicURL.isEmpty)
        #expect(!s.isStationConfigured)
        #expect(!s.onboarded)
        #expect(s.apiBaseURL.host == "station-not-set.invalid")
        #expect(SetupFlow(settings: s).isPresented)
    }

    @Test func existingInstallKeepsItsStation() {
        let d = UserDefaults(suiteName: "SetupTests.existing")!
        d.removePersistentDomain(forName: "SetupTests.existing")
        d.set("verified", forKey: "adminCredentialState")
        let s = AppSettings(defaults: d)
        #expect(s.publicURL == "https://equinoxradio.app/api")
        #expect(s.onboarded)
        #expect(s.isStationConfigured)
    }

    @Test func jinglePadsPreferTheStationsOwn() {
        let effects = [
            SoundEffect(name: "airhorn", builtin: true),
            SoundEffect(name: "equinox-sting", builtin: false, source: "upload"),
            SoundEffect(name: "dj-equinox-drop", builtin: false, source: "upload"),
        ]
        let pads = JingleCueModel.pads(from: effects)
        #expect(pads.map(\.id) == ["dj-equinox-drop", "equinox-sting"])
        #expect(pads.first?.title == "DJ Equinox Drop")
        // No uploads: fall back to the built-ins.
        #expect(JingleCueModel.pads(from: [SoundEffect(name: "airhorn", builtin: true)]).map(\.id) == ["airhorn"])
    }
}
