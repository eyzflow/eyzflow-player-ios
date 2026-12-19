#if os(iOS) || os(tvOS)
import AVFoundation
#if os(tvOS)
import AVKit
#endif
import EYZFlowPlayerCore
import Foundation
#if canImport(GoogleInteractiveMediaAds)
import UIKit
#endif

/// One playback, without UI: the EYZFlow rules (key check, session, access
/// token, beats) around an `AVPlayer` with FairPlay, its events and the
/// film's watch progress. `EYZFlowPlayerViewController` shows it; an app with
/// its own player UI can drive it directly.
@MainActor
public final class EYZFlowPlayback {
    /// Where the playback is.
    public enum State: Sendable, Equatable {
        /// Checking the key, opening the session, loading the stream.
        case loading
        /// The player has the stream; show `player`.
        case playing
        /// A TV plays it; the phone shows the casting screen.
        case casting
        /// Stopped with a viewer-facing message.
        case failed(message: String)
        /// Closed.
        case closed
    }

    public let options: EYZFlowPlayerOptions
    /// The player, once the stream is mounted.
    public private(set) var player: AVPlayer?
    public private(set) var state: State = .loading {
        didSet {
            guard state != oldValue else { return }
            onStateChange?(state)
            updateEndScreen()
        }
    }

    /// Called on every state change.
    public var onStateChange: (@MainActor (State) -> Void)?

    private let coordinator: PlaybackCoordinator
    private let tracker: PlaybackEventTracker
    /// The film's watch progress; see `recorder`.
    private let progressRecorder: WatchProgressRecorder?
    /// Where watch progress goes: nowhere while only the highlight plays (a
    /// preview is not watching the film).
    private var recorder: WatchProgressRecorder? { highlight == nil ? progressRecorder : nil }
    private var keyLoader: FairPlayKeyLoader?
    /// Where playback starts for `startBitrate` (EYF-1003), for the stream
    /// it was worked out for; nil: AVPlayer's own start.
    private var startVariant: (master: URL, variant: HLSStartVariant)?
    /// Serves the reordered master playlist while the asset plays.
    private var startPlaylistLoader: StartPlaylistLoader?
    /// The item plays a playlist without the low qualities
    /// (`keepStartQuality`); a stall swaps in the full one.
    private var startFloored = false
    /// When the floored item began waiting for data; nil while it plays.
    private var flooredWaitSince: Date?
    /// The full playlist is seeking to where the floored one stopped: its
    /// positions on the way are not the viewer seeking.
    private var floorSwapSeeking = false
    private var item: AVPlayerItem?
    private var observations: [NSKeyValueObservation] = []
    private var notificationTokens: [any NSObjectProtocol] = []
    private var timeObserver: Any?
    /// Finds seeks in the ticks and time jumps; see `SeekDetector`.
    private var seeks = SeekDetector()
    private var resumed = false
    /// The player is at the start position: there was none, or the resume
    /// seek finished. Until then a jump found in the ticks is the player
    /// getting there, not the viewer seeking.
    private var resumeLanded = true
    private var resumeSeconds: Double?
    private var resumingFromCast = false
    /// The DRM `access-token` for this playback, once the session is open.
    /// A season recap's second player sends it for the episodes it plays.
    private(set) var accessHeader: String?

    /// The stream's intro, recap and credits signals, and which one playback
    /// is in.
    private let signals = SignalTracker()
    /// The playlist's ad breaks and signals, read once per playback.
    private var markers: Task<HLSMarkers, Never>?

    /// The highlight playing on its own: set before the player mounts when
    /// `options.playback` is `.highlight` and the stream marks one; nil
    /// otherwise, and then the stream plays like any other. While set: no
    /// ads, skip buttons, recap, end screen, Cast, watch progress or watched
    /// seconds, and playback stays inside it. Positions everywhere (events,
    /// `seek(to:)`) stay in the film; `highlightView(_:position:buffered:)`
    /// and `highlightToStream(_:_:)` map them for an app's own seek bar.
    public private(set) var highlight: StreamSignal?
    private var highlightKeeper: HighlightKeeper?
    /// The boundary time observer at the highlight's end.
    private var highlightBoundary: Any?
    /// A seek to the highlight's start is under way: positions from before
    /// it are not acted on.
    private var highlightSeeking = false
    /// Autoplay waits for the seek to the highlight's start, so the film's
    /// first frames never play.
    private var autoplayWhenLanded = false

    /// The player config: the dashboard config (when `configID` is set) with
    /// `options.config` over it, once `start()` has read it.
    public private(set) var config: PlayerConfig = .defaults

    /// The intro, recap or credits signal playback is in, if any.
    public var activeSignal: StreamSignal? { signals.current }

    /// Called when playback enters or leaves a signal. The player screen
    /// shows the skip button itself.
    public var onSignalChange: (@MainActor (StreamSignal?) -> Void)?

    /// The end screen's content: `options.endScreen`, or the player's own
    /// "Up next" for the next episode once the series is known.
    public private(set) var endScreen: EYZFlowEndScreen?

    /// Replaces the end screen's content (the next episode as "Up next").
    func setEndScreen(_ value: EYZFlowEndScreen?) {
        endScreen = value
        resolveEndScreen()
    }

    /// The end screen as this playback shows it: `endScreen` over the
    /// config, once `start()` read it.
    public private(set) var endScreenSettings = EndScreenSettings.resolve(config: .defaults, hasContent: false)

    /// When the end screen shows now: over the closing credits (or the last
    /// `secondsBeforeEnd` of a stream without them), after the end, or nil.
    /// Never during an ad break.
    public private(set) var endScreenPhase: EndScreenPhase?

    /// Called when `endScreenPhase` changes. The player screen shows the end
    /// screen itself.
    public var onEndScreenChange: (@MainActor (EndScreenPhase?) -> Void)?

    /// The film played to its end (until playback moves back from it).
    public private(set) var isAtEnd = false

    // MARK: Recap state

    /// The stream's own recap, once loaded; nil without one (or with
    /// `features.recap` off).
    public private(set) var recap: Recap?
    /// The season recap (`options.seasonRecap`), once loaded.
    public private(set) var seasonRecap: Recap?
    /// Called when `recap` or `seasonRecap` arrives.
    var onRecapChange: (@MainActor () -> Void)?
    /// Called on every position tick while playing here (not while a recap
    /// holds playback), so the player screen can work out the recap offer.
    var onTick: (@MainActor () -> Void)?
    /// Where playback started on this mount (the resume position, or 0),
    /// once it played; nil before.
    private var playbackStart: Double?
    /// The viewer's position while recap moments play on this player: every
    /// reporter is held (no events, beats, royalty seconds, watch progress,
    /// signals or ads) and the exit paths save this position.
    private(set) var recapHold: Double?
    private var heldPlayback: (resolution: CGSize, buffer: Double)?
    /// The viewer's audio while the recap's moments play in the app's audio
    /// language; put back when the recap closes. Nil when unchanged.
    private var heldAudio: AVMediaSelectionOption?

    #if canImport(GoogleInteractiveMediaAds)
    /// Shows the ads; without one (an app with its own player UI) no ads
    /// play.
    weak var adHost: (any AdContainerHost)?
    /// The impression's ads, from the player config; nil plays none.
    private var ads: PlayerAds?
    /// The current player's ad breaks.
    private var adScheduler: AdBreakScheduler?
    private var adDriver: IMAAdDriver?
    /// A time jump (a seek) since the last position report: the countdown
    /// hides until the next one.
    private var adSeeking = false

    /// Shows the countdown before a mid-roll ("Ad in 5" … "Ad in 1") when ads
    /// play for this viewer. Set from the player config's
    /// `features.adCountdown` (missing is on) when the playback starts; the
    /// app may change it any time after, without reloading the stream.
    public var showsAdCountdown = true {
        didSet { if showsAdCountdown != oldValue { updateAdCountdown() } }
    }

    /// How many seconds before a mid-roll the countdown starts (1…30). Set
    /// from the config's `ads.countdownSeconds` (missing: 5) when the
    /// playback starts; the app may change it any time after, without
    /// reloading the stream. Values outside 1…30 are clamped.
    public var adCountdownLength = AdCountdown.defaultLength {
        didSet {
            // Assigning here does not call didSet again.
            adCountdownLength = AdCountdown.length(Double(adCountdownLength))
            if adCountdownLength != oldValue { updateAdCountdown() }
        }
    }

    /// The seconds (`adCountdownLength` … 1) until a mid-roll starts while its countdown shows;
    /// otherwise nil. Hidden while paused, seeking, during a break, on AirPlay
    /// or casting, and when the viewer seeks past the break.
    public private(set) var adCountdown: Int?

    /// Called when `adCountdown` changes. The player screen shows it itself.
    public var onAdCountdownChange: (@MainActor (Int?) -> Void)?
    #endif

    public init(options: EYZFlowPlayerOptions) {
        self.options = options
        endScreen = options.endScreen
        coordinator = PlaybackCoordinator(
            config: PlaybackCoordinatorConfig(
                streamID: options.streamID,
                isProtected: options.isProtected,
                playerKey: options.playerKey,
                configID: options.configID,
                drmAuthorization: options.drmAuthorization,
                storefrontID: options.storefrontID,
                drmParameters: options.drmParameters,
                deviceName: options.deviceName,
                app: .current,
                platform: .current,
                analytics: options.analytics,
                // Only a film counts towards royalties; a trailer reports nothing.
                offerID: options.isProtected ? options.offerID : nil,
                catalogueID: options.sourceType?.catalogueID
            ),
            licenseClient: PlayerLicenseClient(endpoints: options.endpoints),
            sessionClient: PlaybackSessionClient(endpoints: options.endpoints),
            beatSender: HTTPBeatSender(endpoints: options.endpoints).sender,
            usageSender: HTTPUsageSender(endpoints: options.endpoints).sender
        )
        tracker = PlaybackEventTracker(sourceID: options.streamID)
        progressRecorder = options.resolvedWatchProgressStore().map {
            WatchProgressRecorder(
                store: $0,
                sourceType: options.sourceType,
                startPosition: options.progressSeconds.map { .milliseconds(Int64($0 * 1000)) }
            )
        }
        coordinator.onLimitReached = { [options] error in options.onLimitReached?(error) }
        coordinator.onLicenseError = { [options] error in options.onLicenseError?(error) }
        coordinator.onError = { [options] message in options.onError?(message) }
        coordinator.onStatusChange = { [weak self] status in
            if case .failed(let failure) = status { self?.stop(with: failure.message) }
        }
        tracker.onEvent = { [weak self] event in self?.handle(event) }
        signals.onStarted = { [weak self] signal in
            guard let self else { return }
            self.tracker.signalStarted(signal)
            self.onSignalChange?(self.signals.current)
            self.options.onSignal?(signal)
        }
        signals.onEnded = { [weak self] signal in
            guard let self else { return }
            self.tracker.signalEnded(signal)
            self.onSignalChange?(self.signals.current)
            self.options.onSignal?(nil)
        }
    }

    /// Checks the key, opens the session and mounts the stream. Returns once
    /// the player has the stream, or the playback failed.
    public func start() async {
        guard state == .loading, player == nil else { return }
        let master = options.source.hlsStreamURL
        let markers = Task { await loadHLSMarkers(master: master) }
        self.markers = markers
        Task { [weak self] in
            let found = await markers.value
            guard let self, self.markers == markers else { return }
            self.signals.signals = found.signals
            self.updateEndScreen()
        }
        async let playerConfig = Self.playerConfig(for: options)
        #if canImport(GoogleInteractiveMediaAds)
            // The session answers before any ad request: the pre-roll is
            // requested only once the player is mounted, after this.
            await coordinator.start()
            let config = await playerConfig
            self.config = config
            progressRecorder?.completedPercent = config.watchProgressCompletedPercent
            await resolveHighlight(from: markers)
            resolveEndScreen()
            showsAdCountdown = config.features.adCountdown
            adCountdownLength = config.ads?.countdownLength ?? AdCountdown.defaultLength
            // No ads while only the highlight plays (a preview).
            if highlight == nil {
                setUpAds(adTag: adTagForPlayback(
                    configTag: config.adTagToPlay,
                    planAds: coordinator.planAds,
                    targeting: coordinator.adTargeting
                ))
            }
        #else
            await coordinator.start()
            config = await playerConfig
            progressRecorder?.completedPercent = config.watchProgressCompletedPercent
            await resolveHighlight(from: markers)
            resolveEndScreen()
        #endif
        guard state == .loading else { return }
        await prepareStartVariant()
        guard state == .loading else { return }
        loadRecaps()
        switch coordinator.status {
        case .ready(let accessHeader):
            self.accessHeader = accessHeader
            if let highlight {
                // At the highlight, unless the app's start is inside it.
                let requested = options.progressSeconds.map { Duration.milliseconds(Int64($0 * 1000)) }
                mount(from: highlightStartPosition(highlight, requested: requested).inSecondsDouble)
            } else {
                mount(from: options.progressSeconds)
            }
        case .failed(let failure):
            stop(with: failure.message)
        case .loading:
            break
        }
    }

    /// `playback: .highlight`: waits for the playlist's markers (at most
    /// their timeout) and keeps the highlight when the stream has one. Then
    /// nothing counts as watched seconds. A stream without one, or one whose
    /// playlist can't be read, plays like any other. Full playback never
    /// waits for the markers.
    private func resolveHighlight(from markers: Task<HLSMarkers, Never>) async {
        guard options.playback == .highlight else { return }
        let found = await markers.value.highlight
        guard let found, state == .loading else { return }
        highlight = found
        highlightKeeper = HighlightKeeper(highlight: found, loops: config.features.loop)
        coordinator.stopUsageReports()
    }

    /// The dashboard config (when `configID` is set) with `options.config`
    /// over it. Its `adTagToPlay` is nil when `features.ads` is off or the tag
    /// is empty: then no ad request is made at all.
    fileprivate static func playerConfig(for options: EYZFlowPlayerOptions) async -> PlayerConfig {
        var config = PlayerConfig.defaults
        if let id = options.configID, !id.isEmpty,
           let remote = await PlayerConfigClient(endpoints: options.endpoints).load(id) {
            config = remote
        }
        return config.merged(with: options.config)
    }

    /// `startBitrate`: the options', else the config's.
    var wantedStartBitrate: Double? {
        options.startBitrate.map(Double.init) ?? config.startBitrate.map(Double.init)
    }

    /// `keepStartQuality`: the options', else the config's.
    var keepsStartQuality: Bool {
        options.keepStartQuality ?? config.keepStartQuality
    }

    /// Works out where playback starts for `startBitrate` (the options',
    /// else the config's), before the player mounts.
    private func prepareStartVariant() async {
        guard let bitrate = validStartBitrate(wantedStartBitrate) else { return }
        let master = options.source.hlsStreamURL
        guard let variant = await loadHLSStartVariant(
            master: master,
            startBitrate: bitrate,
            floor: keepsStartQuality ? startQualityFloor : nil
        ) else { return }
        startVariant = (master, variant)
    }

    private func resolveEndScreen() {
        endScreenSettings = EndScreenSettings.resolve(
            config: config,
            hasContent: endScreen?.hasContent ?? false,
            enabled: endScreen?.enabled ?? true,
            app: endScreen?.settings ?? PlayerEndScreenConfig()
        )
        updateEndScreen()
    }

    /// Works out `endScreenPhase` and passes on a change.
    private func updateEndScreen() {
        var phase: EndScreenPhase?
        // No end screen while only the highlight plays.
        if state == .playing, player != nil, highlight == nil {
            phase = EYZFlowPlayerCore.endScreenPhase(
                endScreenSettings,
                signal: signals.current,
                position: currentPosition,
                duration: currentDuration,
                ended: isAtEnd,
                hasClosingCredits: signals.signals.contains { $0.type == .closingCredits }
            )
            #if canImport(GoogleInteractiveMediaAds)
                if adScheduler?.inBreak == true { phase = nil }
            #endif
        }
        guard phase != endScreenPhase else { return }
        endScreenPhase = phase
        onEndScreenChange?(phase)
    }

    /// Moves playback to `position` (an app overlay's `seek`).
    public func seek(to position: Duration) {
        player?.seek(
            to: CMTime(value: CMTimeValue(position.inMilliseconds), timescale: 1000),
            toleranceBefore: .zero,
            toleranceAfter: .positiveInfinity
        )
    }

    public func play() {
        player?.play()
    }

    public func pause() {
        player?.pause()
    }

    /// Jumps to the end of the signal playback is in (the end of the content
    /// at most, which ends it). Nothing during an ad break. The seek lands
    /// at or after the end, never before it: AVPlayer's default tolerance
    /// would snap it to an earlier keyframe, seconds inside the signal.
    public func skipSignal() {
        guard highlight == nil, let signal = signals.current, let player, state == .playing else { return }
        #if canImport(GoogleInteractiveMediaAds)
            if adScheduler?.inBreak == true { return }
        #endif
        var target = signal.end
        if let duration = currentDuration, target > duration { target = duration }
        signals.skip(signal, to: target)
        player.seek(
            to: CMTime(value: CMTimeValue(target.inMilliseconds), timescale: 1000),
            toleranceBefore: .zero,
            toleranceAfter: .positiveInfinity
        )
    }

    /// Ends the playback: the last position saved, the final beat sent and
    /// the session closed. Safe to call more than once.
    public func close() async {
        if state == .closed { return }
        let wasPlaying = player != nil || state == .casting
        player?.pause()
        if wasPlaying { recorder?.checkpoint(player != nil ? viewerPosition : tracker.position) }
        tracker.close()
        teardown()
        state = .closed
        await recorder?.flush()
        await coordinator.close()
    }

    /// The app went to the background: save the position and send a beat.
    public func didEnterBackground() {
        guard player != nil || state == .casting else { return }
        recorder?.checkpoint(player != nil ? viewerPosition : tracker.position)
        coordinator.onBackgrounded()
    }

    // MARK: Casting

    /// Hands playback to a TV: the phone's player stops where it is, and the
    /// returned media starts there on the TV with the phone's access token (so
    /// the TV counts as the phone's one stream). Nil when nothing plays.
    public func handOverToCast() -> CastMedia? {
        handOverToCast(using: nil)
    }

    /// Associates the remote transport with this playback session so revocation stops the TV.
    public func handOverToCast(using controller: CastController?) -> CastMedia? {
        // The TV would play the whole film: no casting a highlight.
        guard state == .playing, highlight == nil, let player else { return nil }
        #if canImport(GoogleInteractiveMediaAds)
            if adScheduler?.inBreak == true { return nil }
        #endif
        // Not while a recap holds playback: the player screen closes the
        // recap first, so the TV starts where the viewer was.
        guard recapHold == nil else { return nil }
        let position = currentPosition
        let tracks = item?.castTracks(audioGroup: audioGroup, subtitleGroup: subtitleGroup) ?? .init()
        player.pause()
        tracker.update(isReady: true, isPlaying: false, isBuffering: false, position: position, duration: currentDuration)
        recorder?.checkpoint(position)
        var media = CastMedia.for(options.source, startAt: position, accessHeader: accessHeader)
        media.trackSelection = tracks
        handoffTracks = tracks
        coordinator.castController = controller
        teardown()
        state = .casting
        return media
    }

    /// What the TV reports while casting: it feeds the events, the beats and
    /// watch progress, as the phone's player would.
    public func castReported(_ playback: CastPlayback) {
        guard state == .casting else { return }
        // While the TV loads it reports its default tracks, not the viewer's:
        // stopping then keeps the phone's own choice.
        if playback.state == .playing || playback.state == .paused {
            handoffTracks = handoffTracks?.updated(with: playback)
        }
        tracker.update(
            isReady: true,
            isPlaying: playback.state == .playing,
            isBuffering: playback.state == .buffering,
            position: playback.position,
            duration: playback.duration
        )
        if playback.state == .playing { recorder?.report(playback.position, duration: playback.duration) }
    }

    /// Casting ended. The film ending on the TV completes it; otherwise the
    /// phone plays on from where the TV was. `failure` is the viewer-facing
    /// text when the TV could not play it.
    public func castEnded(_ reason: CastEndReason, at position: Duration, failure: String? = nil) {
        guard state == .casting else { return }
        coordinator.castController = nil
        if reason == .finished {
            tracker.reachedEnd(position: position, duration: tracker.duration)
            recorder?.finish(at: position)
            return
        }
        if let failure { tracker.failed(message: failure) }
        recorder?.checkpoint(position)
        resumingFromCast = true
        mount(from: position.inSecondsDouble)
    }

    // MARK: Mounting


    private func mount(from seconds: Double?) {
        let source = options.source
        resumeSeconds = seconds
        resumed = false
        playbackStart = nil
        resumeLanded = (seconds ?? 0) <= 0
        recorder?.reload(from: seconds.map { .milliseconds(Int64($0 * 1000)) })
        seeks.reset(to: .milliseconds(Int64((seconds ?? 0) * 1000)))
        // With `startBitrate`, AVPlayer starts on the playlist's first variant,
        // and the one to start on is moved there (EYF-1003).
        let start = startVariant.flatMap { $0.master == source.hlsStreamURL ? $0.variant : nil }
        startPlaylistLoader = start?.playlist.flatMap { StartPlaylistLoader(master: source.hlsStreamURL, playlist: $0) }
        startFloored = keepsStartQuality && startPlaylistLoader != nil
        flooredWaitSince = nil
        let asset = startPlaylistLoader?.makeAsset() ?? AVURLAsset(url: source.hlsStreamURL)
        if let accessHeader {
            let loader = FairPlayKeyLoader(
                configuration: .init(
                    certificateURL: source.fairplayCertificateURL,
                    licenseURL: source.fairplayLicenseURL,
                    headers: ["access-token": accessHeader]
                )
            )
            loader.onError = { [weak self] message in
                Task { @MainActor in self?.playbackFailed(message) }
            }
            // Before the item exists, so its keys come to the loader.
            loader.attach(asset)
            keyLoader = loader
        }
        let item = AVPlayerItem(asset: asset)
        if start != nil { item.startsOnFirstEligibleVariant = true }
        #if os(tvOS)
            // The title and description in the tvOS info panel.
            item.externalMetadata = metadata()
        #endif
        self.item = item
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = true
        self.player = player
        if let highlight {
            // A highlight starts muted unless the app asked for sound; the
            // viewer can turn it on.
            player.isMuted = options.highlightMuted
            watchHighlightEnd(highlight, on: player)
        }
        activateAudioSession()
        observe(player: player, item: item)
        // The asset's tracks load alongside the item, so the app's languages
        // (or the TV's, coming back from Cast) are selected as early as
        // AVFoundation knows them, not after the film already speaks.
        loadMediaSelectionGroups()
        state = .playing
        startContent(player)
    }

    /// Plays the content, after a pre-roll if there is one.
    private func startContent(_ player: AVPlayer) {
        #if canImport(GoogleInteractiveMediaAds)
            if let scheduler = makeAdScheduler(for: player) {
                Task { [weak self] in
                    await scheduler.beforeContent()
                    guard let self, self.adScheduler === scheduler, self.player === player else { return }
                    if self.options.autoplay { player.play() }
                }
                return
            }
        #endif
        guard options.autoplay else { return }
        // A highlight plays once the player is at its start.
        if highlight != nil, !resumeLanded {
            autoplayWhenLanded = true
            return
        }
        player.play()
    }

    #if os(tvOS)
    private func metadata() -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []
        func add(_ identifier: AVMetadataIdentifier, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            items.append(item)
        }
        add(.commonIdentifierTitle, options.title)
        add(.commonIdentifierDescription, options.description)
        return items
    }
    #endif

    private func activateAudioSession() {
        #if os(iOS) || os(tvOS)
            // Plays with the silent switch on, over AirPlay and in Picture in
            // Picture (which also needs the app's audio background mode).
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    // MARK: Observing

    private func observe(player: AVPlayer, item: AVPlayerItem) {
        observations = [
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.sync() }
            },
            item.observe(\.status, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemStatusChanged() }
            },
        ]
        let center = NotificationCenter.default
        notificationTokens = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reachedEnd() }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    self?.playbackFailed(error?.localizedDescription ?? "Playback failed", error: error)
                }
            },
            center.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.timeJumped() }
            },
            center.addObserver(forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mediaSelectionChanged() }
            },
            center.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dropStartFloor() }
            },
        ]
        // Every half second: ad breaks are found by the position moving on.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private var currentPosition: Duration {
        guard let time = player?.currentTime(), time.isNumeric else { return .zero }
        return .milliseconds(Int64((time.seconds * 1000).rounded()))
    }

    private var currentDuration: Duration? {
        guard let time = item?.duration, time.isNumeric, time.seconds > 0 else { return nil }
        return .milliseconds(Int64((time.seconds * 1000).rounded()))
    }

    private func sync() {
        // A recap's moments are not the viewer watching.
        if recapHold != nil { return }
        #if canImport(GoogleInteractiveMediaAds)
            defer { updateAdCountdown() }
        #endif
        guard let player, let item else { return }
        let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        let isBuffering = waiting && player.reasonForWaitingToPlay != .noItemToPlay
        watchFlooredWait(isBuffering)
        // A change to playing is Play: outside the highlight (at its end,
        // say), it starts over.
        keepInHighlight(at: currentPosition)
        tracker.update(
            isReady: item.status == .readyToPlay,
            isPlaying: player.timeControlStatus == .playing,
            isBuffering: isBuffering,
            position: currentPosition,
            duration: currentDuration
        )
    }

    // MARK: Start floor (keepStartQuality)

    /// Starts or clears the clock on a floored item waiting for data: one
    /// that cannot start or play on within `startFloorPatience` gets the
    /// full playlist.
    private func watchFlooredWait(_ isBuffering: Bool) {
        guard startFloored, isBuffering else {
            flooredWaitSince = nil
            return
        }
        guard flooredWaitSince == nil, let item else { return }
        let since = Date()
        flooredWaitSince = since
        Task { [weak self] in
            try? await Task.sleep(for: startFloorPatience)
            guard let self, self.item === item, self.flooredWaitSince == since else { return }
            self.dropStartFloor()
        }
    }

    /// The floored playlist could not keep up: plays on from the full one,
    /// at the same position and with the same play state.
    private func dropStartFloor() {
        guard startFloored, let player, let floored = item else { return }
        startFloored = false
        flooredWaitSince = nil
        let position = floored.currentTime()
        let asset = AVURLAsset(url: options.source.hlsStreamURL)
        keyLoader?.attach(asset)
        let item = AVPlayerItem(asset: asset)
        #if os(tvOS)
            item.externalMetadata = floored.externalMetadata
        #endif
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations.forEach { $0.invalidate() }
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
        groupLoad?.cancel()
        groupLoad = nil
        audioGroup = nil
        subtitleGroup = nil
        lastAudioLanguage = nil
        lastSubtitleLanguage = nil
        self.item = item
        player.replaceCurrentItem(with: item)
        startPlaylistLoader = nil
        observe(player: player, item: item)
        loadMediaSelectionGroups()
        guard position.isNumeric, position.seconds > 0 else { return }
        floorSwapSeeking = true
        player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.item === item else { return }
                self.floorSwapSeeking = false
                self.seeks.reset(to: .milliseconds(Int64((position.seconds * 1000).rounded())))
            }
        }
    }

    private func itemStatusChanged() {
        guard let item else { return }
        switch item.status {
        case .readyToPlay:
            #if os(tvOS)
                collapseOutsideHighlight(item)
            #endif
            resumeIfNeeded()
            loadMediaSelectionGroups()
            sync()
        case .failed:
            // A FairPlay failure says more than AVFoundation's generic error.
            let message = keyLoader?.lastErrorMessage
                ?? item.error?.localizedDescription
                ?? "Playback failed"
            playbackFailed(message, error: keyLoader?.lastErrorMessage == nil ? item.error : nil)
        default:
            break
        }
    }

    private func resumeIfNeeded() {
        guard !resumed else { return }
        resumed = true
        guard let seconds = resumeSeconds, seconds > 0, let player else {
            resumeLanded = true
            return
        }
        // Not into the last seconds: resuming there would end at once. A
        // highlight starts where it starts.
        if !resumingFromCast, highlight == nil, let duration = currentDuration?.inSecondsDouble, seconds >= duration - 5 {
            // Plays from the start instead: its positions are the viewer's.
            resumeLanded = true
            recorder?.reload(from: nil)
            return
        }
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        // A highlight starts on its first frame, not a keyframe after it.
        let after: CMTime = highlight != nil ? .zero : .positiveInfinity
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: after) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player === player else { return }
                self.resumeLanded = true
                if self.autoplayWhenLanded {
                    self.autoplayWhenLanded = false
                    player.play()
                }
            }
        }
        seeks.reset(to: .milliseconds(Int64(seconds * 1000)))
    }

    private func tick() {
        if recapHold != nil { return }
        let position = currentPosition
        // The time observer also fires on a jump, before the jump
        // notification: the seek is found here then.
        let seek = detectSeek(at: position)
        if tracker.isPlaying { recorder?.report(position, duration: currentDuration) }
        sync()
        signals.report(position)
        keepInHighlight(at: position)
        if isAtEnd, let duration = currentDuration, position < duration - .seconds(1) { isAtEnd = false }
        updateEndScreen()
        #if canImport(GoogleInteractiveMediaAds)
            if seek == nil { adSeeking = false }
            adScheduler?.contentPosition(position)
            updateAdCountdown()
        #endif
        if playbackStart == nil, resumeLanded, tracker.isPlaying {
            playbackStart = resumeSeconds.map { max(0, $0) } ?? 0
        }
        onTick?()
    }

    private func timeJumped() {
        if recapHold != nil { return }
        let position = currentPosition
        detectSeek(at: position)
        signals.report(position)
        keepInHighlight(at: position)
        if isAtEnd, let duration = currentDuration, position < duration - .seconds(1) { isAtEnd = false }
        updateEndScreen()
    }

    /// Reports the seek that got the playhead to `position`, if it was one.
    @discardableResult
    private func detectSeek(at position: Duration) -> Seek? {
        if recapHold != nil || floorSwapSeeking || highlightSeeking { return nil }
        guard let seek = seeks.observe(position: position, rate: Double(player?.rate ?? 0)) else { return nil }
        #if canImport(GoogleInteractiveMediaAds)
            // Before the position reaches the ads: a break seeked over is
            // not one played through.
            adScheduler?.contentSeeked(to: seek.to)
            adSeeking = true
            updateAdCountdown()
        #endif
        tracker.seeked(from: seek.from, to: seek.to, duration: currentDuration)
        // Only a seek after the player reached the start position is the
        // viewer's; before, the recorder still waits for that position.
        if resumeLanded {
            recorder?.seeked(to: seek.to, duration: currentDuration)
        } else if tracker.hasStarted {
            recorder?.checkpoint(seek.to, duration: currentDuration)
        }
        return seek
    }

    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var lastAudioLanguage: String?
    private var lastSubtitleLanguage: String?
    private var groupLoad: Task<Void, Never>?
    private var handoffTracks: CastTrackSelection?

    func prepareTracksForCast() async {
        loadMediaSelectionGroups()
        await groupLoad?.value
    }

    private func loadMediaSelectionGroups() {
        guard groupLoad == nil, let item else { return }
        groupLoad = Task { [weak self] in
            let audio = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            let subtitles = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard let self, self.item === item, !Task.isCancelled else { return }
            // The groups are set after the starting selection, so it is not
            // reported as the viewer switching tracks.
            defer {
                audioGroup = audio
                subtitleGroup = subtitles
                lastAudioLanguage = audio.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0)?.extendedLanguageTag }
                lastSubtitleLanguage = subtitles.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0)?.extendedLanguageTag }
            }
            if let handoffTracks {
                // Back from the TV: what it played wins over the app's languages.
                item.restoreCastTracks(handoffTracks, audioGroup: audio, subtitleGroup: subtitles)
                self.handoffTracks = nil
            } else {
                item.selectPreferredLanguages(
                    audio: options.preferredAudioLanguage,
                    subtitles: options.preferredSubtitleLanguage,
                    audioGroup: audio,
                    subtitleGroup: subtitles
                )
            }
        }
    }

    private func mediaSelectionChanged() {
        // The recap's own audio language is not the viewer switching.
        guard recapHold == nil, let item else { return }
        let selection = item.currentMediaSelection
        if let audioGroup {
            let language = selection.selectedMediaOption(in: audioGroup)?.extendedLanguageTag
            if language != lastAudioLanguage {
                lastAudioLanguage = language
                tracker.audioTrackChanged(language: language)
            }
        }
        if let subtitleGroup {
            let language = selection.selectedMediaOption(in: subtitleGroup)?.extendedLanguageTag
            if language != lastSubtitleLanguage {
                lastSubtitleLanguage = language
                tracker.subtitleTrackChanged(language: language)
            }
        }
    }

    private func reachedEnd() {
        if recapHold != nil { return }
        // A highlight that runs to the film's end ends there: paused (or
        // started again), not the film completed.
        if highlightKeeper != nil {
            highlightAct { $0.reachedEnd() }
            return
        }
        signals.report(nil)
        isAtEnd = true
        updateEndScreen()
        tracker.reachedEnd(position: currentPosition, duration: currentDuration)
        recorder?.finish()
        #if canImport(GoogleInteractiveMediaAds)
            // A VMAP's post-roll, on a stream without markers.
            if let adScheduler { Task { await adScheduler.contentCompleted() } }
        #endif
    }

    private func playbackFailed(_ message: String, error: (any Error)? = nil) {
        guard state == .playing || state == .loading else { return }
        onEYZFlowPlayerError?("playback failed", error ?? EYZFlowPlaybackFailure(message: message))
        tracker.failed(message: message)
        // The coordinator fails the playback itself (with the viewer's text)
        // when the message names a limit or key code; otherwise show it.
        if case .failed = coordinator.status { return }
        stop(with: message)
    }

    private func handle(_ event: PlaybackEvent) {
        coordinator.handle(event: event)
        if case .paused = event { recorder?.checkpoint(event.position) }
        options.onEvent?(event)
    }

    private func stop(with message: String) {
        guard state != .closed else { return }
        if case .failed = state { return }
        player?.pause()
        if player != nil || state == .casting {
            recorder?.checkpoint(recapHold.map { .milliseconds(Int64($0 * 1000)) } ?? tracker.position)
        }
        teardown()
        state = .failed(message: message)
    }

    private func teardown() {
        #if canImport(GoogleInteractiveMediaAds)
            if let adScheduler {
                self.adScheduler = nil
                adScheduler.dispose()
                adDriver = nil
                adHost?.adStateChanged(inBreak: false, adPlaying: false)
            }
            adSeeking = false
        #endif
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let highlightBoundary { player?.removeTimeObserver(highlightBoundary) }
        highlightBoundary = nil
        highlightSeeking = false
        autoplayWhenLanded = false
        observations.forEach { $0.invalidate() }
        observations = []
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
        notificationTokens = []
        signals.report(nil)
        startFloored = false
        flooredWaitSince = nil
        floorSwapSeeking = false
        recapHold = nil
        heldPlayback = nil
        heldAudio = nil
        player?.replaceCurrentItem(with: nil)
        player = nil
        updateEndScreen()
        item = nil
        groupLoad?.cancel()
        groupLoad = nil
        audioGroup = nil
        subtitleGroup = nil
        lastAudioLanguage = nil
        lastSubtitleLanguage = nil
        keyLoader?.onError = nil
        keyLoader = nil
        #if canImport(GoogleInteractiveMediaAds)
            updateAdCountdown()
        #endif
    }
}

// MARK: - Highlight only

extension EYZFlowPlayback {
    /// Pauses (or starts over) just before the highlight's end, where a
    /// boundary time observer fires; the position ticks are the backstop.
    fileprivate func watchHighlightEnd(_ highlight: StreamSignal, on player: AVPlayer) {
        let end = max(highlight.start, highlight.end - signalEndSlack)
        let time = NSValue(time: CMTime(value: CMTimeValue(end.inMilliseconds), timescale: 1000))
        highlightBoundary = player.addBoundaryTimeObserver(forTimes: [time], queue: .main) { [weak self, weak player] in
            MainActor.assumeIsolated {
                guard let self, let player, self.player === player else { return }
                // Through the position, so Play just before the end starts
                // the highlight over rather than pausing it again.
                self.keepInHighlight(at: self.currentPosition)
            }
        }
    }

    /// A position report while only the highlight plays: back to its start
    /// when playback ended up before it, its end handled when past it.
    fileprivate func keepInHighlight(at position: Duration) {
        guard highlightKeeper != nil, resumeLanded, !highlightSeeking, let player else { return }
        let playing = player.rate != 0
        highlightAct { $0.position(position, playing: playing) }
    }

    #if os(tvOS)
    /// Apple TV: AVKit collapses the film before and after the highlight to
    /// a dot on its timeline and scrubs over them, once the duration is known.
    fileprivate func collapseOutsideHighlight(_ item: AVPlayerItem) {
        guard let highlight else { return }
        item.interstitialTimeRanges = highlightOutsideRanges(highlight, duration: currentDuration).map { range in
            AVInterstitialTimeRange(timeRange: CMTimeRange(
                start: CMTime(value: CMTimeValue(range.lowerBound.inMilliseconds), timescale: 1000),
                end: CMTime(value: CMTimeValue(range.upperBound.inMilliseconds), timescale: 1000)
            ))
        }
    }
    #endif

    /// Asks the keeper and does what it answers.
    fileprivate func highlightAct(_ decide: (inout HighlightKeeper) -> HighlightKeeper.Action) {
        guard var keeper = highlightKeeper, let highlight, let player else { return }
        let action = decide(&keeper)
        highlightKeeper = keeper
        switch action {
        case .none:
            return
        case .seekToStart, .restart:
            // The player's own move, not the viewer seeking: no seek is
            // detected until it lands.
            highlightSeeking = true
            let target = CMTime(value: CMTimeValue(highlight.start.inMilliseconds), timescale: 1000)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.player === player else { return }
                    self.highlightSeeking = false
                    self.seeks.reset(to: highlight.start)
                }
            }
            if action == .restart { player.play() }
        case .pause(let notify):
            player.pause()
            if notify { options.onHighlightEnd?() }
        }
    }
}

// MARK: - Recap

extension EYZFlowPlayback {
    /// The film position in seconds: where the viewer is, also while a recap
    /// plays moments on the player.
    public var positionSeconds: Double { viewerPosition.inSecondsDouble }

    /// Seconds played since playback started on this mount; nil before it
    /// played.
    public var playedSinceStart: Double? {
        playbackStart.map { max(0, currentPosition.inSecondsDouble - $0) }
    }

    /// AirPlay: the film plays on another screen.
    public var isExternalPlaybackActive: Bool { player?.isExternalPlaybackActive ?? false }

    /// Whether ads play for this viewer (a recap then keeps its stills).
    public var hasAds: Bool {
        #if canImport(GoogleInteractiveMediaAds)
            adScheduler != nil
        #else
            false
        #endif
    }

    /// Whether an ad break is under way.
    var isInAdBreak: Bool {
        #if canImport(GoogleInteractiveMediaAds)
            adScheduler?.inBreak == true
        #else
            false
        #endif
    }

    /// The position the exit paths save: the viewer's, not a recap moment's.
    fileprivate var viewerPosition: Duration {
        recapHold.map { .milliseconds(Int64(($0 * 1000).rounded())) } ?? currentPosition
    }

    /// The recap language order: the app's subtitle language, then its audio
    /// language, then the device's.
    var recapLanguages: [String] {
        RecapLanguage.wanted(options.preferredSubtitleLanguage, options.preferredAudioLanguage)
    }

    /// Loads the stream's recap and the season recap, once the config is
    /// known. Failures stay silent: no recap.
    fileprivate func loadRecaps() {
        // No recap while only the highlight plays.
        guard highlight == nil, config.features.recap, options.recap != .off else { return }
        let loader = RecapLoader(endpoints: options.endpoints)
        let streamID = options.streamID
        let languages = recapLanguages
        var url: URL?
        if case .url(let explicit) = options.recap { url = explicit }
        Task { [weak self, url] in
            let found = await loader.load(streamID: streamID, url: url, languages: languages)
            guard let self, self.state != .closed, let found else { return }
            self.recap = found
            self.onRecapChange?()
        }
        if let season = options.seasonRecap {
            Task { [weak self] in
                let found = await loader.load(streamID: streamID, url: season, languages: [])
                guard let self, self.state != .closed, let found else { return }
                self.seasonRecap = found
                self.onRecapChange?()
            }
        }
    }

    /// Recap moments are about to play on this player: the film pauses where
    /// the viewer is, reports that pause, and from then on nothing it does
    /// counts as watching until `endRecapHold`. The picture is capped at 720p
    /// meanwhile. Returns the viewer's position, nil when nothing plays.
    @discardableResult
    func beginRecapHold() -> Double? {
        guard recapHold == nil, state == .playing, let player, let item else { return nil }
        player.pause()
        let position = currentPosition
        // The last thing beats and royalty usage hear: paused here. Their
        // clocks count only while playing.
        tracker.update(isReady: true, isPlaying: false, isBuffering: false, position: position, duration: currentDuration)
        recorder?.checkpoint(position)
        recapHold = position.inSecondsDouble
        heldPlayback = (item.preferredMaximumResolution, item.preferredForwardBufferDuration)
        item.preferredMaximumResolution = CGSize(width: 1280, height: RecapVideo.maxHeight)
        // Each moment is a few seconds long and the next one is a seek away:
        // buffering further ahead only fetches what is thrown away.
        item.preferredForwardBufferDuration = 10
        // The moments speak the app's audio language, whatever the viewer
        // switched to; their own choice comes back with `endRecapHold`.
        if let language = options.preferredAudioLanguage, let audioGroup {
            let current = item.currentMediaSelection.selectedMediaOption(in: audioGroup)
            if item.selectAudio(language, in: audioGroup) { heldAudio = current }
        }
        #if canImport(GoogleInteractiveMediaAds)
            updateAdCountdown()
        #endif
        return recapHold
    }

    /// Puts the film back where the viewer was and lets playback report
    /// again (paused there; the caller plays it). Waits for the seek, at
    /// most `timeout`.
    func endRecapHold(timeout: Duration = .seconds(4)) async {
        guard let held = recapHold else { return }
        let target = CMTime(seconds: held, preferredTimescale: 600)
        if let player, let item {
            player.pause()
            item.preferredMaximumResolution = heldPlayback?.resolution ?? .zero
            item.preferredForwardBufferDuration = heldPlayback?.buffer ?? 0
            if let heldAudio, let audioGroup {
                item.select(heldAudio, in: audioGroup)
            }
            heldAudio = nil
            if abs(player.currentTime().seconds - held) > 0.05 {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    let once = OnceContinuation(continuation)
                    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in once.resume() }
                    Task {
                        try? await Task.sleep(for: timeout)
                        once.resume()
                    }
                }
            }
        }
        guard recapHold == held else { return }
        // The way back is not the viewer seeking.
        seeks.reset(to: .milliseconds(Int64((held * 1000).rounded())))
        recapHold = nil
        heldPlayback = nil
        sync()
    }
}

/// Resumes a continuation once, whichever of its callers comes first.
private final class OnceContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        let pending = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume()
    }
}

// MARK: - Ads

#if canImport(GoogleInteractiveMediaAds)
extension EYZFlowPlayback {
    /// `adTag` is the tag to request, the plan's rule and targeting applied;
    /// nil plays no ads (no pre-roll, no mid-rolls).
    fileprivate func setUpAds(adTag: String?) {
        guard let adTag, ads == nil else { return }
        let ads = PlayerAds(adTagURL: adTag)
        let markers = self.markers
        let master = options.source.hlsStreamURL
        ads.loadMarkers {
            if let markers { return await markers.value.adBreaks }
            return await loadHLSAdBreaks(master: master)
        }
        self.ads = ads
    }

    /// The ad breaks for a new player, when the impression has ads and an
    /// ad host shows them.
    fileprivate func makeAdScheduler(for player: AVPlayer) -> AdBreakScheduler? {
        guard let ads, let adHost else { return nil }
        let driver = IMAAdDriver(
            adTagURL: ads.adTagURL,
            player: player,
            host: adHost,
            adBitrateKbps: imaAdBitrateKbps(wantedStartBitrate)
        )
        let scheduler = AdBreakScheduler(ads: ads, driver: driver) { [weak player] in
            // AirPlay: no ads on the TV.
            player?.isExternalPlaybackActive ?? false
        }
        driver.scheduler = scheduler
        scheduler.onBreakStarted = { [weak self] in self?.tracker.adBreakStarted() }
        scheduler.onBreakEnded = { [weak self] in self?.tracker.adBreakEnded() }
        scheduler.onChange = { [weak self, weak scheduler] in
            guard let self, let scheduler, scheduler === self.adScheduler else { return }
            self.adHost?.adStateChanged(inBreak: scheduler.inBreak, adPlaying: scheduler.adPlaying)
            self.updateAdCountdown()
            self.updateEndScreen()
        }
        adDriver = driver
        adScheduler = scheduler
        return scheduler
    }

    /// The ad host's view is on screen: a request waiting for it goes.
    func adContainerAppeared() {
        adDriver?.containerAppeared()
    }

    #if os(tvOS)
    /// Play/Pause on the Siri Remote during an ad: pauses or resumes the ad.
    func toggleAdPause() {
        adDriver?.togglePause()
    }
    #endif

    /// Works out the countdown before the next mid-roll and passes on a
    /// change. Only while ads play for this viewer (an ad scheduler exists),
    /// the config has it on, and the content plays (or buffers) on this
    /// device, not seeking.
    fileprivate func updateAdCountdown() {
        var seconds: Int?
        if showsAdCountdown, !adSeeking, state == .playing, let player, let adScheduler,
           player.timeControlStatus != .paused {
            seconds = adScheduler.countdown(at: currentPosition, length: adCountdownLength)
        }
        guard seconds != adCountdown else { return }
        adCountdown = seconds
        adHost?.adCountdownChanged(seconds)
        onAdCountdownChange?(seconds)
    }
}
#endif
#endif
