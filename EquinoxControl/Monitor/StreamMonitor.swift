import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// The Monitor: plays the live stream with AVPlayer, keeps playing in the
/// background, and drives the lock screen and Control Centre.
///
/// "You're hearing" is not the live edge. Every listener sits about
/// `stream.bufferSeconds` (the burst-on-connect, 22 s by default) behind
/// `/now-playing`, so the audible track is the one `/state` says was on air
/// that long ago, as Sub Wave's own player does (#1114). The stream does carry
/// ICY titles, but AVPlayer doesn't pass them to AVPlayerItemMetadataOutput
/// for this mount (checked 4 Oct 2026), so they aren't used.
@Observable
final class StreamMonitor {
    enum Phase: Equatable {
        case stopped
        case connecting
        case playing
        case failed(String)
    }

    struct Heard: Equatable {
        var title: String?
        var artist: String?
        var album: String?
        var subsonicID: String?
    }

    private(set) var phase: Phase = .stopped
    private(set) var heard: Heard?
    /// What `/now-playing` says is on air at the live edge.
    private(set) var liveEdge: NowPlayingTrack?
    /// How far behind the live edge listeners sit.
    private(set) var lagSeconds: Double?

    var isActive: Bool { phase == .playing || phase == .connecting }

    @ObservationIgnored private let client: SubWaveClient
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var feedTask: Task<Void, Never>?
    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var state: StateResponse?
    @ObservationIgnored private var mount = "/stream.mp3"
    @ObservationIgnored private var artworkID: String?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?

    init(client: SubWaveClient, settings: AppSettings) {
        self.client = client
        self.settings = settings
        configureRemoteCommands()
        observeAudioSession()
    }

    /// The stream is served from the site root (`/stream.mp3`), not under `/api`.
    var streamURL: URL {
        var root = settings.apiBaseURL
        if root.lastPathComponent == "api" { root.deleteLastPathComponent() }
        return root.appending(path: mount.hasPrefix("/") ? String(mount.dropFirst()) : mount)
    }

    // MARK: Transport

    func toggle() {
        isActive ? stop() : play()
    }

    func play() {
        guard !isActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            phase = .failed("Couldn't start audio: \(error.localizedDescription)")
            return
        }

        // A fresh item every time, so Play always rejoins the live edge.
        let asset = AVURLAsset(url: streamURL, options: [AVURLAssetHTTPUserAgentKey: MonitorIdentity.userAgent])
        let item = AVPlayerItem(asset: asset)

        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        // KVO can fire off the main thread; each change hops to the main actor.
        observers = [
            item.observe(\.status) { [weak self] item, _ in
                guard item.status == .failed, let self else { return }
                let message = item.error?.localizedDescription ?? "The stream couldn't be played."
                DispatchQueue.main.async { MainActor.assumeIsolated { self.fail(message) } }
            },
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                guard let self else { return }
                let status = player.timeControlStatus
                DispatchQueue.main.async { MainActor.assumeIsolated { self.timeControlChanged(status) } }
            },
        ]
        self.player = player
        phase = .connecting
        player.play()
        startFeed()
        updateNowPlayingInfo()
    }

    func stop() {
        tearDown()
        phase = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        updateNowPlayingInfo()
    }

    private func fail(_ message: String) {
        tearDown()
        phase = .failed(message)
        updateNowPlayingInfo()
    }

    private func tearDown() {
        feedTask?.cancel()
        feedTask = nil
        observers = []
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        guard player != nil else { return }
        switch status {
        case .playing: phase = .playing
        case .waitingToPlayAtSpecifiedRate: phase = .connecting
        case .paused: break
        @unknown default: break
        }
        updateNowPlayingInfo()
    }

    // MARK: What's audible

    /// Polls the public feed while playing (also in the background, so the lock
    /// screen stays right). Public routes only; nothing here touches admin auth.
    private func startFeed() {
        feedTask?.cancel()
        // Network every 10 s; the audible track is re-derived every 2 s from what's cached.
        feedTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                if tick % 5 == 0 { await self?.refreshFeed() } else { self?.resolveHeard() }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func refreshFeed() async {
        async let np = client.nowPlaying()
        async let st = client.state()
        if let n = try? await np {
            liveEdge = n.nowPlaying
            lagSeconds = n.stream?.bufferSeconds ?? 22
            if let m = n.stream?.mount { mount = m }
        }
        if let s = try? await st { state = s }
        resolveHeard()
    }

    /// The track that was on air `lagSeconds` ago.
    private func resolveHeard() {
        let heardAt = Date.now.addingTimeInterval(-(lagSeconds ?? 22))
        let known = [state?.current].compactMap { $0 } + (state?.history ?? [])
        let match = known.first { item in
            guard let start = item.startedAt?.date, start <= heardAt else { return false }
            return item.endedAt.map { heardAt < $0.date } ?? true
        }
        let new = match.map { Heard(title: $0.title, artist: $0.artist, album: $0.album, subsonicID: $0.subsonicID) }
        guard new != heard else { return }
        heard = new
        updateNowPlayingInfo()
        loadArtwork(for: new?.subsonicID)
    }

    // MARK: Lock screen and Control Centre

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        // A live stream can't resume where it paused, so pause means stop.
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        for command in [center.nextTrackCommand, center.previousTrackCommand, center.skipForwardCommand,
                        center.skipBackwardCommand, center.seekForwardCommand, center.seekBackwardCommand,
                        center.changePlaybackPositionCommand] {
            command.isEnabled = false
        }
    }

    private func updateNowPlayingInfo() {
        let center = MPNowPlayingInfoCenter.default()
        guard phase != .stopped || heard != nil else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: phase == .playing ? 1.0 : 0.0,
            MPMediaItemPropertyTitle: heard?.title ?? "Equinox Radio",
            MPMediaItemPropertyArtist: heard?.artist ?? "Live",
        ]
        if let album = heard?.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
    }

    private func loadArtwork(for subsonicID: String?) {
        guard subsonicID != artworkID else { return }
        artworkID = subsonicID
        artwork = nil
        guard let url = settings.coverURL(subsonicID) else {
            updateNowPlayingInfo()
            return
        }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data),
                  artworkID == subsonicID else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlayingInfo()
        }
    }

    // MARK: Interruptions and route changes

    private func observeAudioSession() {
        sessionTask = Task { [weak self] in
            await withDiscardingTaskGroup { group in
                group.addTask { @MainActor in
                    for await note in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                        self?.handleInterruption(note.userInfo)
                    }
                }
                group.addTask { @MainActor in
                    for await note in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                        self?.handleRouteChange(note.userInfo)
                    }
                }
            }
        }
    }

    private func handleInterruption(_ info: [AnyHashable: Any]?) {
        guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if isActive { stop() }
        case .ended:
            let options = (info?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init) ?? []
            if options.contains(.shouldResume) { play() }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ info: [AnyHashable: Any]?) {
        // Headphones unplugged: stop rather than blast the speaker.
        guard let raw = info?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable,
              isActive else { return }
        stop()
    }
}
