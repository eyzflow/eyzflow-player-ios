#if os(iOS) || os(tvOS)
import AVFoundation
import EYZFlowPlayerCore
import UIKit

/// A season recap's moments (EYF-542): each slide plays its moment of the
/// earlier episode it names (`&s=`), on a second, muted `AVPlayer` of its own
/// that loads that episode's stream. The film being watched stays paused in
/// AVKit's player underneath, untouched.
///
/// It is a bare player: no key check, playback session, events, beats,
/// watch progress or royalty seconds. Pictures are capped at 720p. A
/// protected episode's licence is asked at that stream's FairPlay URL with
/// the film's `access-token` (the viewer's authorization and the player's
/// parameters, as the web player sends them). An episode that refuses it,
/// fails, or shows no frame within 5 seconds keeps the slide's still, and the
/// recap goes on; a stream that failed is not tried again in this recap.
@MainActor
final class EpisodeRecapVideoDriver: RecapVideoSurface {
    private let player = AVPlayer()
    private let accessHeader: String?
    /// The film's `startBitrate` (EYF-1003): each episode starts on the
    /// highest variant at or below it and no taller than 720p.
    private let startBitrate: Int?
    private let loadStartVariant: @Sendable (URL, Int) async -> HLSStartVariant?
    private let defaults: UserDefaults
    /// The episode whose reordered playlist is being fetched.
    private var preparing: String?
    /// Serves the reordered playlist of the episode loaded; the asset holds
    /// it weakly.
    private var startLoader: StartPlaylistLoader?
    /// The episode loaded on the player, its key loader and its item.
    private var loaded: (stream: String, item: AVPlayerItem, keys: FairPlayKeyLoader?)?
    private var statusObservation: NSKeyValueObservation?
    /// Streams that would not play in this recap.
    private var failed: Set<String> = []
    private var current: (moment: RecapVideoMoment, stream: String, landsAt: Date, id: Int)?
    private var shownAt: Double?
    private var paused = false
    private var ended = false
    private var nextID = 0
    private var observer: Any?
    private var giveUp: Task<Void, Never>?

    /// `accessHeader`: the film's DRM `access-token`, for protected
    /// episodes; nil plays them clear (a trailer, or an unprotected test).
    init(
        accessHeader: String?,
        defaultSound: Bool,
        startBitrate: Int? = nil,
        defaults: UserDefaults = .standard,
        loadStartVariant: (@Sendable (URL, Int) async -> HLSStartVariant?)? = nil
    ) {
        self.accessHeader = accessHeader
        self.startBitrate = startBitrate
        // Within the slide's start timeout: a slow playlist keeps AVPlayer's start.
        self.loadStartVariant = loadStartVariant ?? { master, bitrate in
            await loadHLSStartVariant(master: master, startBitrate: bitrate, maxHeight: RecapVideo.maxHeight, timeout: .seconds(2))
        }
        self.defaults = defaults
        super.init(sound: RecapVideo.sound(stored: defaults.string(forKey: RecapVideo.soundDefaultsKey), defaultOn: defaultSound))
        player.isMuted = true
        player.volume = 0
        // Only on this screen: never to an AirPlay receiver or a TV.
        player.allowsExternalPlayback = false
        layerView.playerLayer.player = player
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    override func show(_ slide: RecapSlide, seconds: Double) {
        guard !ended else { return }
        stopMoment()
        guard let (moment, stream) = RecapVideoMoment.episode(slide, slideSeconds: seconds), !failed.contains(stream) else { return }
        nextID += 1
        let id = nextID
        current = (moment, stream, Date().addingTimeInterval(Self.landSeconds), id)
        // No frame in time (no rights to that episode, a slow network): the
        // still stays for this slide.
        giveUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(RecapVideo.episodeStartTimeout))
            guard !Task.isCancelled, let self, self.current?.id == id, self.shownAt == nil else { return }
            self.stopMoment()
        }
        if loaded?.stream != stream, preparing != stream { load(stream) }
        startWhenReady(id)
    }

    override func setPaused(_ value: Bool) {
        paused = value
        guard let current, !ended else { return }
        if value {
            player.pause()
        } else if shownAt == nil {
            startWhenReady(current.id)
        } else if player.currentTime().seconds < current.moment.until {
            player.play()
        }
    }

    override func setSound(_ on: Bool) {
        sound = on
        defaults.set(on ? "on" : "off", forKey: RecapVideo.soundDefaultsKey)
        tick(player.currentTime().seconds)
    }

    /// Stops the moment on screen (a step to another slide).
    func stopMoment() {
        current = nil
        shownAt = nil
        giveUp?.cancel()
        giveUp = nil
        if showing { showing = false }
        guard !ended else { return }
        player.pause()
        player.volume = 0
        player.isMuted = true
    }

    /// The recap closed: the episode's player goes away with what it loaded.
    override func end() {
        guard !ended else { return }
        stopMoment()
        ended = true
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        statusObservation = nil
        layerView.playerLayer.player = nil
        player.replaceCurrentItem(with: nil)
        loaded = nil
        preparing = nil
        startLoader = nil
    }

    // MARK: Loading

    /// Puts `stream` on the player; with `startBitrate`, once its master
    /// playlist is reordered (or could not be).
    private func load(_ stream: String) {
        guard let startBitrate else {
            put(stream, start: nil)
            return
        }
        preparing = stream
        let master = EYZFlowSource(id: stream, title: "").hlsStreamURL
        let fetch = loadStartVariant
        Task { [weak self] in
            let variant = await fetch(master, startBitrate)
            guard let self, !self.ended, self.preparing == stream else { return }
            self.preparing = nil
            self.put(stream, start: variant)
        }
    }

    /// Its own asset and, when protected, its own key loader at its own
    /// licence URL. With `start`, AVPlayer starts on that variant.
    private func put(_ stream: String, start: HLSStartVariant?) {
        let source = EYZFlowSource(id: stream, title: "")
        startLoader = start?.playlist.flatMap { StartPlaylistLoader(master: source.hlsStreamURL, playlist: $0) }
        let asset = startLoader?.makeAsset() ?? AVURLAsset(url: source.hlsStreamURL)
        var keys: FairPlayKeyLoader?
        if accessHeader != nil, !FairPlayKeyLoader.isSupported {
            // FairPlay throws on the Simulator: the stills stay.
            streamFailed(stream)
            return
        }
        if let accessHeader {
            let loader = FairPlayKeyLoader(configuration: .init(
                certificateURL: source.fairplayCertificateURL,
                licenseURL: source.fairplayLicenseURL,
                headers: ["access-token": accessHeader]
            ))
            loader.onError = { [weak self] _ in
                Task { @MainActor in self?.streamFailed(stream) }
            }
            loader.attach(asset)
            keys = loader
        }
        let item = AVPlayerItem(asset: asset)
        if start != nil { item.startsOnFirstEligibleVariant = true }
        item.preferredMaximumResolution = CGSize(width: 1280, height: RecapVideo.maxHeight)
        // Each moment is a few seconds; buffering further only fetches what
        // is thrown away.
        item.preferredForwardBufferDuration = 10
        loaded = (stream, item, keys)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in self?.statusChanged(item, stream: stream) }
        }
        player.replaceCurrentItem(with: item)
    }

    private func statusChanged(_ item: AVPlayerItem, stream: String) {
        guard loaded?.item === item else { return }
        switch item.status {
        case .failed: streamFailed(stream)
        case .readyToPlay: if let id = current?.id { startWhenReady(id) }
        default: break
        }
    }

    /// Seeks to the moment once the episode is ready, then plays.
    private func startWhenReady(_ id: Int) {
        guard let current, current.id == id, !ended, let loaded, loaded.stream == current.stream,
              loaded.item.status == .readyToPlay else { return }
        let tolerance = CMTime(value: 1, timescale: 2)
        player.seek(
            to: CMTime(seconds: current.moment.from, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] finished in
            Task { @MainActor in
                guard let self, finished, self.current?.id == id, !self.paused, !self.ended else { return }
                self.player.play()
            }
        }
    }

    private func streamFailed(_ stream: String) {
        failed.insert(stream)
        if loaded?.stream == stream {
            statusObservation = nil
            loaded = nil
            player.replaceCurrentItem(with: nil)
        }
        if current?.stream == stream { stopMoment() }
    }

    private func tick(_ time: Double) {
        guard let current, !ended, time.isFinite else { return }
        if shownAt == nil, player.timeControlStatus == .playing,
           time >= current.moment.from - 0.5, time < current.moment.until, Date() >= current.landsAt {
            shownAt = time
            giveUp?.cancel()
            showing = true
        }
        let volume = sound ? RecapVideo.volume(at: time, shownAt: shownAt, until: current.moment.until) : 0
        player.volume = volume
        player.isMuted = volume <= 0
        if time >= current.moment.until, player.rate != 0 {
            player.pause()
        }
    }
}
#endif
