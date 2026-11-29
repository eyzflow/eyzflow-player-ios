#if os(iOS) || os(tvOS)
import AVKit
import EYZFlowPlayerCore
import SwiftUI
import UIKit

/// The EYZFlow player, full screen. Present it, or call
/// [`EYZFlowPlayer.present(_:from:)`]:
///
/// ```swift
/// let player = EYZFlowPlayerViewController(options: EYZFlowPlayerOptions(
///     streamID: streamID,
///     title: "Film",
///     sourceType: .film(catalogueID: catalogueID),
///     drmAuthorization: "Bearer \(viewerToken)",
///     storefrontID: storefrontID
/// ))
/// present(player, animated: true)
/// ```
///
/// It shows a spinner while the key check and playback session run, then
/// AVKit's own player (controls, AirPlay, Picture in Picture, subtitles and
/// audio menus, and on Apple TV the scrubbing previews), and a message with a
/// Close button when playback is refused or fails. Closing it (AVKit's close
/// button, Menu on Apple TV) ends the playback.
@MainActor
public final class EYZFlowPlayerViewController: UIViewController {
    /// The playback; a new one after the end screen plays a picked film.
    public private(set) var playback: EYZFlowPlayback

    private var playerController: AVPlayerViewController?
    private var appeared = false
    private var playerShown = false
    private var finished = false
    private var pictureInPictureActive = false
    private var restoringFromPictureInPicture = false
    private var backgroundToken: (any NSObjectProtocol)?

    private let spinner = UIActivityIndicatorView(style: .large)
    private let messageLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    /// The signal the skip button (iPhone, iPad) or AVKit's contextual action
    /// (Apple TV) offers to skip.
    private var skipOffered: StreamSignal?
    #if os(iOS)
    /// "Skip intro", "Skip recap" or "Skip credits", over the player.
    private let skipButton = SkipSignalButton()
    #endif

    /// The end screen or the app's overlay, presented over AVKit's player.
    private var overPlayer: UIViewController?
    private var overTransitioning = false
    /// The end screen while it shows, kept from the credits to the end so its
    /// countdown runs on.
    private var endScreen: EndScreenViewController?
    /// The moment the app's overlay was last asked for, and its answer.
    private var overlayMoment: String?
    private var overlayController: UIViewController?
    /// Moments the viewer or the app dismissed ("signal:id", "ended",
    /// "end:credits", "end:ended"), for the stream playing.
    private var dismissedMoments: Set<String> = []

    #if os(iOS)
    /// Chromecast: nil when the options turn it off.
    private var cast: CastController?
    private var castScanned = false
    private let castButton = CastButton(type: .system)
    private let castingView = CastingView()

    /// IMA draws ads here, over AVKit's player. It lets every touch through
    /// outside an ad break.
    private let adView = UIView()
    private let adSpinner = UIActivityIndicatorView(style: .large)

    /// The Recap icon beside the Cast button, wherever a recap is offered.
    private let recapIcon = RecapIconButton(type: .system)
    /// The Recap button over the video, in the skip button's place, for the
    /// first seconds after a resume or at an episode's start.
    private let recapOfferButton = RecapOfferButton()
    #endif

    /// The recap offered now (`RecapOffer`), if any.
    private var recapOffer: RecapOffer?
    /// What the Apple TV controls offer now (transport bar item, button
    /// over the video), so they are set only when it changes.
    private var recapControlsKey: String?
    /// The recap while it shows.
    private var recapScreen: RecapHostingController?
    /// The film's moments on its photos, while a recap with video shows.
    private var recapVideo: RecapVideoSurface?
    /// When this screen opened: "after a long break" is measured from here.
    private let openedAt = Date()
    /// `openRecapOnStart` was handled for the playback playing.
    private var recapOnStartHandled = false

    /// The series' episodes (EYF-557): the app's own, or found once for the
    /// app's episode. Kept across episode switches.
    private var series: SeriesEpisodes?
    /// The Episodes panel while it shows.
    private var episodesPanel: EpisodesHostingController?
    /// What the episode controls offer now, so they are set only on a change.
    private var episodeControlsKey: String?
    #if os(iOS)
    private let nextEpisodeButton = NextEpisodeButton(type: .system)
    private let episodesButton = EpisodesIconButton(type: .system)
    #endif

    #if os(tvOS) && canImport(GoogleInteractiveMediaAds)
    /// IMA draws ads here: a screen presented over AVKit's player for each
    /// ad break. It takes the focus (a skip button) and the remote's presses,
    /// so the transport bar cannot move the content under the ad.
    private let adScreen = AdBreakViewController()
    private var adScreenTransitioning = false
    #endif

    #if canImport(GoogleInteractiveMediaAds)
    private var inAdBreak = false
    /// "Ad in 5" … "Ad in 1" before a mid-roll, in a corner over the player.
    private let adCountdownView = AdCountdownView()
    /// Moves the countdown up while the skip button shows (iPhone, iPad).
    private var adCountdownBottom: NSLayoutConstraint?
    #endif

    public init(options: EYZFlowPlayerOptions) {
        playback = EYZFlowPlayback(options: options)
        #if os(iOS)
            if options.castReceiverAppID != nil {
                cast = CastController(backend: NetworkCastBackend())
            }
        #endif
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Hears `playback`: state, signals and the end screen.
    private func hook(_ playback: EYZFlowPlayback) {
        playback.onStateChange = { [weak self, weak playback] state in
            guard let self, playback === self.playback else { return }
            self.render(state)
            self.syncOverPlayer()
        }
        playback.onSignalChange = { [weak self, weak playback] _ in
            guard let self, playback === self.playback else { return }
            self.renderSkip()
            self.syncOverPlayer()
        }
        playback.onEndScreenChange = { [weak self, weak playback] _ in
            guard let self, playback === self.playback else { return }
            self.syncOverPlayer()
        }
        playback.onRecapChange = { [weak self, weak playback] in
            guard let self, playback === self.playback else { return }
            self.renderRecapOffer()
        }
        playback.onTick = { [weak self, weak playback] in
            guard let self, playback === self.playback else { return }
            self.renderRecapOffer()
        }
        #if canImport(GoogleInteractiveMediaAds)
            playback.adHost = self
        #endif
    }

    private func unhook(_ playback: EYZFlowPlayback) {
        playback.onStateChange = nil
        playback.onSignalChange = nil
        playback.onEndScreenChange = nil
        playback.onRecapChange = nil
        playback.onTick = nil
        #if canImport(GoogleInteractiveMediaAds)
            playback.adHost = nil
        #endif
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildViews()
        hook(playback)
        render(playback.state)
        backgroundToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.playback.didEnterBackground() }
        }
        #if os(iOS)
            setUpCast()
        #endif
        loadSeries()
        Task { await playback.start() }
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !finished else { return }
        appeared = true
        // AVKit's player was dismissed to hand playback to a TV.
        if playback.state == .casting { return }
        guard let playerController, playerShown else {
            // First appearance: the stream may be ready already.
            if playback.state == .playing { presentPlayer() }
            return
        }
        // Visible again under a player AVKit dismissed.
        guard playerController.presentingViewController == nil, presentedViewController == nil else { return }
        if restoringFromPictureInPicture { return }
        if pictureInPictureActive {
            // The film plays on in the floating window; give the app back.
            PictureInPictureKeeper.keep(self)
            dismiss(animated: false)
            return
        }
        // Closed by the viewer.
        finish()
    }

    #if os(iOS)
    override public var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    #endif

    // MARK: State

    private func render(_ state: EYZFlowPlayback.State) {
        // A recap belongs to the film playing here.
        if state != .playing { dropRecap() }
        defer { renderRecapOffer() }
        switch state {
        case .loading:
            spinner.startAnimating()
            messageLabel.isHidden = true
            closeButton.isHidden = false
        case .playing:
            spinner.stopAnimating()
            messageLabel.isHidden = true
            closeButton.isHidden = false
            #if os(iOS)
                castingView.isHidden = true
                scanForCastDevicesOnce()
            #endif
            // Only once this screen is on: presenting during its own
            // presentation is refused.
            if appeared { presentPlayer() }
        case .failed(let message):
            #if os(iOS)
                castingView.isHidden = true
            #endif
            spinner.stopAnimating()
            messageLabel.text = message
            messageLabel.isHidden = false
            closeButton.isHidden = false
            if let presented = presentedViewController {
                presented.dismiss(animated: true)
            }
            playerController = nil
            playerShown = false
        case .casting:
            spinner.stopAnimating()
            messageLabel.isHidden = true
            closeButton.isHidden = false
        case .closed:
            spinner.stopAnimating()
        }
    }

    private func presentPlayer() {
        guard !finished, appeared, let player = playback.player else { return }
        // A film picked on the end screen plays in AVKit's player already on.
        if let playerController, playerShown, playerController.presentingViewController != nil {
            if playerController.player !== player, endScreen?.videoView.playerLayer.player !== player {
                playerController.player = player
                attachViews(to: playerController)
            }
            return
        }
        guard presentedViewController == nil else { return }
        // After casting the phone plays a new player.
        let controller = playerController?.player === player ? playerController! : makePlayerController(player)
        playerController = controller
        present(controller, animated: false) { [weak self] in
            // From here on, this screen showing again means AVKit's player
            // was dismissed.
            self?.playerShown = true
            self?.attachViews(to: controller)
            self?.syncOverPlayer()
        }
    }

    /// The player's own views over AVKit's: ads, Cast, skip.
    private func attachViews(to controller: AVPlayerViewController) {
        #if os(iOS)
            // After AVKit laid out its own controls, so they sit above them.
            addAdView(to: controller)
            addCastButton(to: controller)
            addSkipButton(to: controller)
            addRecapButtons(to: controller)
            addEpisodeButtons(to: controller)
        #elseif canImport(GoogleInteractiveMediaAds)
            addAdCountdownView(to: controller)
            syncAdScreen()
        #endif
        // A new player controller (after casting) has no offer yet.
        skipOffered = nil
        recapControlsKey = nil
        episodeControlsKey = nil
        renderSkip()
        renderRecapOffer()
    }

    private func makePlayerController(_ player: AVPlayer) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.delegate = self
        controller.modalPresentationStyle = .fullScreen
        #if os(iOS)
            controller.allowsPictureInPicturePlayback = true
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            controller.entersFullScreenWhenPlaybackBegins = false
        #endif
        return controller
    }

    /// Closes the player: playback ended and the screen dismissed.
    private func finish() {
        guard !finished else { return }
        finished = true
        PictureInPictureKeeper.release(self)
        dropRecap()
        if let backgroundToken { NotificationCenter.default.removeObserver(backgroundToken) }
        let onClose = playback.options.onClose
        #if os(iOS)
            // A film left playing on the TV would stay counted against the plan.
            cast?.stop()
            cast?.dispose()
        #endif
        Task {
            await playback.close()
            if presentingViewController != nil {
                dismiss(animated: true)
            }
            onClose?()
        }
    }

    @objc private func closeTapped() {
        finish()
    }

    // MARK: End screen and the app's overlay

    private var isInAdBreak: Bool {
        #if canImport(GoogleInteractiveMediaAds)
            inAdBreak
        #else
            false
        #endif
    }

    /// What should be over AVKit's player now: the app's overlay for this
    /// moment, else the end screen, else nothing. Never in an ad break.
    private func wantedOverPlayer() -> UIViewController? {
        guard !isInAdBreak, playback.state == .playing else { return nil }
        // The viewer opened it: it wins while it shows.
        if let recapScreen { return recapScreen }
        if let episodesPanel {
            // The end screen, when it comes, takes its place.
            if let phase = playback.endScreenPhase, playback.endScreen != nil,
               !dismissedMoments.contains("end:\(phase.rawValue)") {
                self.episodesPanel = nil
            } else {
                return episodesPanel
            }
        }
        let ended = playback.isAtEnd
        let signal = ended ? nil : playback.activeSignal
        let moment = ended ? "ended" : signal.map { "signal:\($0.id)" }
        if let provider = playback.options.overlay, let moment, !dismissedMoments.contains(moment) {
            if overlayMoment != moment {
                overlayMoment = moment
                overlayController = provider(EYZFlowOverlayContext(signal: signal, ended: ended, controls: overlayControls(moment)))
                if let overlayController, overlayController.modalPresentationStyle == .automatic {
                    overlayController.modalPresentationStyle = .overFullScreen
                }
            }
            if let overlayController { return overlayController }
        } else if moment == nil {
            overlayMoment = nil
            overlayController = nil
        }
        guard let phase = playback.endScreenPhase, let options = playback.endScreen,
              !dismissedMoments.contains("end:\(phase.rawValue)") else { return nil }
        if let endScreen {
            endScreen.setPhase(phase)
            return endScreen
        }
        let screen = EndScreenViewController(
            endScreen: options,
            settings: playback.endScreenSettings,
            theme: playback.config.theme,
            phase: phase
        )
        screen.onPick = { [weak self] item, autoplay in self?.picked(item, autoplay: autoplay) }
        screen.onBack = { [weak self, weak screen] in
            guard let self, let screen else { return }
            self.dismissedMoments.insert("end:\(screen.phase.rawValue)")
            self.syncOverPlayer()
        }
        screen.onClose = { [weak self] in self?.finish() }
        endScreen = screen
        return screen
    }

    private func overlayControls(_ moment: String) -> EYZFlowOverlayControls {
        EYZFlowOverlayControls(
            skip: { [weak self] in self?.playback.skipSignal() },
            seek: { [weak self] in self?.playback.seek(to: $0) },
            play: { [weak self] in self?.playback.play() },
            pause: { [weak self] in self?.playback.pause() },
            dismiss: { [weak self] in
                self?.dismissedMoments.insert(moment)
                self?.syncOverPlayer()
            }
        )
    }

    /// Presents what should be over AVKit's player and dismisses what should
    /// not. One transition at a time; each one ends by checking again.
    private func syncOverPlayer() {
        guard !overTransitioning, !finished, let playerController, playerShown else { return }
        let wanted = wantedOverPlayer()
        if let shown = overPlayer, shown !== wanted {
            if shown === endScreen { endScreen = nil }
            placeVideo(corner: false)
            guard shown.presentingViewController != nil else {
                overPlayer = nil
                syncOverPlayer()
                return
            }
            overTransitioning = true
            shown.dismiss(animated: true) { [weak self] in
                self?.overTransitioning = false
                self?.overPlayer = nil
                self?.syncOverPlayer()
                #if os(tvOS) && canImport(GoogleInteractiveMediaAds)
                    // An ad break waits for this screen to go.
                    self?.syncAdScreen()
                #endif
            }
            return
        }
        guard let wanted else { return }
        if overPlayer === wanted {
            placeVideo(corner: wantsCornerVideo)
            return
        }
        // Not over AVKit's own sheets (the Cast picker) or the ad screen.
        guard playerController.presentingViewController != nil, playerController.presentedViewController == nil else { return }
        overTransitioning = true
        overPlayer = wanted
        playerController.present(wanted, animated: true) { [weak self] in
            guard let self else { return }
            self.overTransitioning = false
            self.syncOverPlayer()
        }
    }

    /// The film's video in the end screen's corner: over the credits, with
    /// `shrinkVideo` on.
    private var wantsCornerVideo: Bool {
        guard let endScreen, overPlayer === endScreen, endScreen.phase == .credits else { return false }
        return playback.endScreenSettings.shrinkVideo
    }

    /// Moves the film's video into the end screen's corner, or back to AVKit's
    /// player. An AVPlayer shows in one layer at a time.
    private func placeVideo(corner: Bool) {
        guard let playerController, let player = playback.player else { return }
        // The recap's front photo has the picture until the recap closes.
        if recapVideo != nil { return }
        if corner, let endScreen {
            if playerController.player != nil { playerController.player = nil }
            endScreen.showVideo(player)
        } else {
            endScreen?.showVideo(nil)
            if playerController.player == nil { playerController.player = player }
        }
    }

    /// The viewer, or the countdown, picked a film: the app hears it first;
    /// unless it prevents it, the film plays here.
    private func picked(_ item: EndScreenItem, autoplay: Bool) {
        // The next episode as "Up next": played as an episode.
        if let id = item.userInfo[Self.episodeMarker]?.stringValue,
           let episode = series?.episodes.first(where: { $0.catalogueID == id }) {
            playEpisode(episode, source: .upNext)
            return
        }
        let selection = EndScreenSelection(item: item, autoplay: autoplay)
        playback.options.endScreen?.onSelect?(selection)
        guard !selection.isPrevented else { return }
        play(item)
    }

    /// Plays `item` in place: the old playback closed (position, last beat,
    /// session), a new one with its own key check, session and FairPlay, in
    /// the same AVKit player.
    private func play(_ item: EndScreenItem) {
        var options = playback.options
        options.streamID = item.streamID
        options.title = item.title
        options.description = item.description
        options.poster = item.poster
        options.sourceType = item.sourceType
            ?? (options.isProtected ? .film(catalogueID: item.streamID) : .trailer(catalogueID: item.streamID))
        options.progressSeconds = nil
        // The app's recap URLs and its recap-on-start belong to its own
        // stream, not to one the end screen picked.
        if case .url = options.recap { options.recap = .stream }
        options.seasonRecap = nil
        options.openRecapOnStart = false
        options.lastWatchedAt = nil
        // A picked film is another catalogue entry, with no offer or
        // catalogue id of its own here: it saves nothing to the EYZFlow watch
        // history. An app's own store still gets it, as before.
        if options.watchProgressStore == nil { options.saveWatchProgress = false }
        swapPlayback(options)
    }

    /// The playback for `options` replaces the one playing, in the same
    /// AVKit player: the old one closed (position, last beat, session), the
    /// new one with its own key check, session and FairPlay.
    private func swapPlayback(_ options: EYZFlowPlayerOptions) {
        // A recap belongs to the film it was opened on.
        dropRecap()
        closeEpisodesPanel()
        let old = playback
        placeVideo(corner: false)
        unhook(old)
        let next = EYZFlowPlayback(options: options)
        playback = next
        hook(next)
        dismissedMoments = []
        recapControlsKey = nil
        overlayMoment = nil
        overlayController = nil
        skipOffered = nil
        episodeControlsKey = nil
        updateUpNext()
        renderSkip()
        syncOverPlayer()
        render(next.state)
        Task {
            await old.close()
            await next.start()
        }
    }

    // MARK: Skip intro, recap and credits

    /// Offers to skip the signal playback is in: while there is one, the
    /// config's `features.skipButtons` is on, and no ad break is under way.
    private func renderSkip() {
        var signal = playback.activeSignal.flatMap { playback.config.showsSkipButton(for: $0.type) ? $0 : nil }
        #if canImport(GoogleInteractiveMediaAds)
            if inAdBreak { signal = nil }
        #endif
        guard signal?.id != skipOffered?.id else { return }
        skipOffered = signal
        #if os(iOS)
            skipButton.show(signal)
            renderRecapOffer()
        #else
            // AVKit's own skip button over the transport bar, which the
            // remote focuses (with the Recap button, when there is no skip).
            recapControlsKey = nil
            renderRecapOffer()
        #endif
    }

    #if os(iOS)
    /// The skip button, over AVKit's player above its bottom bar, styled by
    /// the config's theme.
    private func addSkipButton(to controller: AVPlayerViewController) {
        if skipButton.superview !== controller.view {
            skipButton.removeFromSuperview()
            skipButton.apply(theme: playback.config.theme)
            skipButton.addTarget(self, action: #selector(skipTapped), for: .touchUpInside)
            skipButton.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(skipButton)
            let guide = controller.view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                skipButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
                skipButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -72),
            ])
        } else {
            controller.view.bringSubviewToFront(skipButton)
        }
    }

    @objc private func skipTapped() {
        playback.skipSignal()
    }
    #endif

    // MARK: Views

    private func buildViews() {
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        messageLabel.textColor = .white
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.font = .preferredFont(forTextStyle: .headline)
        messageLabel.isHidden = true
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(messageLabel)

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark")
        configuration.baseForegroundColor = .white
        closeButton.configuration = configuration
        closeButton.accessibilityLabel = NSLocalizedString("Close", comment: "Closes the player")
        closeButton.addTarget(self, action: #selector(closeTapped), for: .primaryActionTriggered)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        #if os(iOS)
            castingView.isHidden = true
            castingView.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(castingView)
            NSLayoutConstraint.activate([
                castingView.topAnchor.constraint(equalTo: view.topAnchor),
                castingView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                castingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                castingView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        #endif
        view.addSubview(closeButton)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 32),
            messageLabel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -32),
            closeButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            closeButton.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 8),
        ])
    }
}

// MARK: - Chromecast

#if os(iOS)
extension EYZFlowPlayerViewController {
    private func setUpCast() {
        guard let cast else { return }
        castingView.onPlayPause = { [weak self] in
            guard let cast = self?.cast else { return }
            if case .active(_, let playback) = cast.state, playback.state == .playing {
                cast.pause()
            } else {
                cast.play()
            }
        }
        castingView.onSeek = { [weak self] position in self?.cast?.seek(to: position) }
        castingView.onTrackSelected = { [weak cast] kind, id in cast?.selectTrack(kind, id: id) }
        castingView.onStop = { [weak self] in self?.cast?.stop() }
        cast.onChange = { [weak self] in self?.castChanged() }
        cast.onPlayback = { [weak self] playback in self?.playback.castReported(playback) }
        cast.onEnded = { [weak self] reason, position in self?.castEnded(reason, at: position) }
    }

    /// Looks for TVs from when the film first plays, every 10 s until one is
    /// found: the first scan also asks for the Local Network permission and
    /// usually ends before the viewer answers.
    private func scanForCastDevicesOnce() {
        guard let cast, !castScanned else { return }
        castScanned = true
        Task { [weak self] in
            while let self, !self.finished, cast.devices.isEmpty {
                await cast.scan()
                if !cast.devices.isEmpty { break }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func castChanged() {
        guard let cast else { return }
        castButton.isHidden = cast.devices.isEmpty || cast.isCasting || inAdBreak
        castButton.superview?.bringSubviewToFront(castButton)
        if playback.state == .casting { castingView.render(cast.state) }
        renderRecapOffer()
    }

    /// The Cast button, over AVKit's player. AVKit has no place for it in its
    /// own controls on iPhone, so it sits one row below AVKit's top bar, under
    /// the volume control.
    private func addCastButton(to controller: AVPlayerViewController) {
        guard cast != nil else { return }
        castButton.applyStyle()
        castButton.accessibilityLabel = NSLocalizedString("Cast to a TV", comment: "Opens the Chromecast picker")
        castButton.removeTarget(nil, action: nil, for: .allEvents)
        castButton.addTarget(self, action: #selector(castTapped), for: .primaryActionTriggered)
        castButton.controlsOwner = controller
        castButton.isHidden = (cast?.devices.isEmpty ?? true) || (cast?.isCasting ?? false) || inAdBreak
        castButton.pin(in: controller.view)
    }

    @objc private func castTapped() {
        guard let cast, let presenter = playerController else { return }
        let picker = UIAlertController(
            title: NSLocalizedString("Cast to", comment: "Chromecast picker title"),
            message: nil,
            preferredStyle: .actionSheet
        )
        for target in cast.devices {
            picker.addAction(UIAlertAction(title: target.name, style: .default) { [weak self] _ in
                self?.startCasting(to: target)
            })
        }
        picker.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Closes the picker"), style: .cancel))
        picker.popoverPresentationController?.sourceView = castButton
        picker.popoverPresentationController?.sourceRect = castButton.bounds
        presenter.present(picker, animated: true)
    }

    private func startCasting(to target: CastTarget) {
        guard let cast, let appID = playback.options.castReceiverAppID else { return }
        Task { [weak self, playback] in
            await playback.prepareTracksForCast()
            guard let self, !finished, self.playback === playback,
                  let media = playback.handOverToCast(using: cast) else { return }
            castingView.show(title: playback.options.title, poster: playback.options.poster)
            castingView.render(.connecting(target))
            castingView.isHidden = false
            view.bringSubviewToFront(closeButton)
            presentedViewController?.dismiss(animated: true)
            await cast.cast(media, to: target, appID: appID)
        }
    }

    private func castEnded(_ reason: CastEndReason, at position: Duration) {
        // Closing the player stops casting too; nothing to hand back then.
        guard !finished else { return }
        var failure: String?
        if reason == .failed, case .failed(let target, _) = cast?.state {
            failure = String(format: NSLocalizedString("Could not play on %@", comment: "Casting failed"), target.name)
        }
        playback.castEnded(reason, at: position, failure: failure)
        if reason == .finished {
            finish()
            return
        }
        if let failure { playback.options.onError?(failure) }
        // The phone plays on where the TV was (`render(.playing)`).
    }
}
#endif

// MARK: - Recap

extension EYZFlowPlayerViewController {
    #if os(iOS)
    /// The Recap icon (beside the Cast button, following AVKit's controls)
    /// and the Recap button over the video (in the skip button's place).
    private func addRecapButtons(to controller: AVPlayerViewController) {
        recapIcon.applyStyle()
        recapIcon.removeTarget(nil, action: nil, for: .allEvents)
        recapIcon.addTarget(self, action: #selector(recapIconTapped), for: .primaryActionTriggered)
        recapIcon.controlsOwner = controller
        recapIcon.isHidden = recapOffer == nil
        recapIcon.pin(in: controller.view)

        if recapOfferButton.superview !== controller.view {
            recapOfferButton.removeFromSuperview()
            recapOfferButton.apply(theme: playback.config.theme)
            recapOfferButton.removeTarget(nil, action: nil, for: .allEvents)
            recapOfferButton.addTarget(self, action: #selector(recapOfferTapped), for: .touchUpInside)
            recapOfferButton.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(recapOfferButton)
            let guide = controller.view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                recapOfferButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
                recapOfferButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -72),
            ])
        } else {
            controller.view.bringSubviewToFront(recapOfferButton)
        }
        renderRecapOffer()
    }
    #endif

    /// Works out whether a recap is offered now (`RecapOffer.at`) and shows
    /// or hides the icon and the button over the video.
    func renderRecapOffer() {
        if openRecapOnStartIfAsked() { return }
        let offer = currentRecapOffer()
        recapOffer = offer
        let labels = RecapLabels.for(
            playback.recap?.language ?? playback.options.preferredSubtitleLanguage ?? playback.options.preferredAudioLanguage
        )
        let iconLabel = offer?.kind == .season ? labels.previously : labels.recap
        // What VoiceOver says for the icon, as the web player's tooltip.
        let iconAccessibilityLabel = offer?.kind == .season ? labels.previously : labels.openRecap
        let buttonLabel: String? = offer.flatMap { offer in
            guard offer.button else { return nil }
            if offer.kind == .season { return labels.previously }
            return offer.prominent ? labels.catchUp : labels.recap
        }
        #if os(iOS)
            let castShown = castButton.superview != nil && !castButton.isHidden
            recapIcon.slot = castShown ? 1 : 0
            recapIcon.isHidden = offer == nil
            renderEpisodeButtons(after: (castShown ? 1 : 0) + (offer == nil ? 0 : 1))
            recapIcon.accessibilityLabel = iconAccessibilityLabel
            recapOfferButton.show(label: buttonLabel, hint: labels.openRecap, prominent: offer?.prominent ?? false)
            #if canImport(GoogleInteractiveMediaAds)
                let overVideo = skipOffered != nil || buttonLabel != nil
                adCountdownBottom?.constant = overVideo ? -128 : -72
            #endif
        #else
            renderTVRecapControls(
                offer: offer,
                iconLabel: iconLabel,
                iconAccessibilityLabel: iconAccessibilityLabel,
                buttonLabel: buttonLabel
            )
        #endif
    }

    #if os(tvOS)
    /// Apple TV: a Recap item in the transport bar wherever a recap is
    /// offered, and the button over the video (AVKit's contextual action,
    /// which the remote focuses, like the skip button) for its first
    /// seconds. The skip button wins that place.
    private func renderTVRecapControls(
        offer: RecapOffer?,
        iconLabel: String,
        iconAccessibilityLabel: String,
        buttonLabel: String?
    ) {
        guard let playerController else { return }
        let skip = skipOffered
        let episodes = tvEpisodeItems()
        let key = [offer.map { "\($0.kind)" } ?? "-", iconLabel, buttonLabel ?? "-", skip?.id ?? "-", episodes.key].joined(separator: "|")
        guard key != recapControlsKey else { return }
        recapControlsKey = key
        let image = UIImage(systemName: "clock.arrow.circlepath")
        // Next episode and Episodes first, then Recap: the transport bar's
        // own order on streaming apps.
        var items = episodes.items
        if let offer {
            let kind = offer.kind
            let item = UIAction(title: iconLabel, image: image) { [weak self] _ in self?.openRecap(kind) }
            item.accessibilityLabel = iconAccessibilityLabel
            items.append(item)
        }
        playerController.transportBarCustomMenuItems = items
        if let skip {
            playerController.contextualActions = [
                UIAction(title: skip.skipLabel()) { [weak self] _ in self?.playback.skipSignal() },
            ]
        } else if let offer, let buttonLabel {
            let kind = offer.kind
            // No icon: AVKit's contextual button cuts long titles.
            playerController.contextualActions = [
                UIAction(title: buttonLabel) { [weak self] _ in self?.openRecap(kind) },
            ]
        } else {
            playerController.contextualActions = []
        }
    }
    #endif

    /// The app asked for the recap on start: opened once the film plays at
    /// its start position and the recap has loaded; after the first seconds
    /// it no longer interrupts.
    private func openRecapOnStartIfAsked() -> Bool {
        guard playback.options.openRecapOnStart, !recapOnStartHandled, recapScreen == nil,
              playerShown, !finished, playback.state == .playing, !isInAdBreak,
              let played = playback.playedSinceStart else { return false }
        if played > RecapOffer.prominentSeconds {
            recapOnStartHandled = true
            return false
        }
        guard playback.recap != nil else { return false }
        recapOnStartHandled = true
        openRecap(.film)
        return recapScreen != nil
    }

    private func currentRecapOffer() -> RecapOffer? {
        let film = playback.recap
        let season = playback.seasonRecap
        guard film != nil || season != nil else { return nil }
        let position = playback.positionSeconds
        let resumed = (playback.options.progressSeconds ?? 0) > 0
        #if os(iOS)
            let casting = cast?.isCasting ?? false
        #else
            let casting = false
        #endif
        let blocked = !playerShown || finished || playback.state != .playing || isInAdBreak
            || casting || playback.isExternalPlaybackActive || pictureInPictureActive
            || overPlayer != nil || recapScreen != nil || !playback.config.features.controls
        return RecapOffer.at(RecapOffer.Input(
            position: position,
            hasRecap: film != nil,
            slidesSoFar: film.map { recapSlidesUpTo($0.slides, position: position).count } ?? 0,
            hasSeasonRecap: season != nil,
            finished: playback.isAtEnd || playback.endScreenPhase != nil,
            blocked: blocked,
            skipShowing: skipOffered != nil,
            resumed: resumed,
            resumedAfterBreak: resumed && RecapOffer.isLongBreak(playback.options.lastWatchedAt, now: openedAt),
            playedSinceStart: playback.playedSinceStart
        ))
    }

    @objc private func recapIconTapped() {
        if let recapOffer { openRecap(recapOffer.kind) }
    }

    @objc private func recapOfferTapped() {
        if let recapOffer { openRecap(recapOffer.kind) }
    }

    /// Opens the recap: the film pauses and the slides up to here show (the
    /// season recap: all of it, at most 12). With recap video the film's
    /// moments play on the front photo while playback reports nothing.
    private func openRecap(_ kind: RecapOffer.Kind) {
        guard recapScreen == nil, let playerController else { return }
        let chosen = kind == .season ? playback.seasonRecap : playback.recap
        guard let chosen else { return }
        let position = kind == .season ? Double.greatestFiniteMagnitude : playback.positionSeconds
        let slides = condenseRecapSlides(chosen.slides, position: position)
        guard !slides.isEmpty else { return }
        playback.pause()

        closeEpisodesPanel()

        let options = playback.options
        let config = playback.config.features
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        var driver: RecapVideoSurface?
        let episodeMoments = kind == .season && RecapVideo.hasEpisodeMoments(slides)
        let plays = RecapVideo.plays(
            asked: options.recapVideo ?? config.recapVideo,
            season: kind == .season,
            episodeMoments: episodeMoments,
            secondPlayer: Self.playsASecondPlayer,
            ads: playback.hasAds,
            reduceMotion: reduceMotion
        )
        if plays, kind == .season {
            // The earlier episodes' moments, on a second player of their own:
            // the film stays paused in AVKit's player, reporting nothing.
            driver = EpisodeRecapVideoDriver(
                accessHeader: options.isProtected ? playback.accessHeader : nil,
                defaultSound: options.recapSound ?? config.recapSound
            )
        } else if plays, let player = playback.player, let viewer = playback.beginRecapHold() {
            let video = RecapVideoDriver(player: player, viewerPosition: viewer, defaultSound: options.recapSound ?? config.recapSound)
            // A player shows in one layer at a time: the front photo's now.
            playerController.player = nil
            video.attachLayer()
            driver = video
        }
        recapVideo = driver

        let model = RecapSlideshowModel(
            recap: chosen,
            slides: slides,
            theme: playback.config.theme,
            video: driver,
            reduceMotion: reduceMotion
        )
        model.onClose = { [weak self] in self?.closeRecap() }
        recapScreen = RecapHostingController(model: model)
        renderRecapOffer()
        options.onRecapOpen?(RecapOpening(
            language: chosen.language,
            title: chosen.title,
            slides: slides.count,
            season: kind == .season
        ))
        model.start()
        syncOverPlayer()
    }

    /// Back to the film: where the viewer was, with their sound, then it
    /// plays on.
    private func closeRecap() {
        guard let screen = recapScreen, screen.model.onClose != nil else { return }
        screen.model.onClose = nil
        let driver = recapVideo
        driver?.end()
        Task { [weak self, playback] in
            await playback.endRecapHold()
            guard let self, self.recapScreen === screen else { return }
            self.recapVideo = nil
            self.recapScreen = nil
            self.placeVideoBack()
            self.syncOverPlayer()
            if playback === self.playback, playback.state == .playing { playback.play() }
            playback.options.onRecapClose?()
            self.renderRecapOffer()
        }
    }

    /// The recap goes away without closing (the playback failed, casting
    /// started, the player closed): its video lets go and playback may
    /// report again where it is.
    private func dropRecap() {
        guard recapScreen != nil || recapVideo != nil else { return }
        recapVideo?.end()
        recapVideo = nil
        recapScreen?.model.onClose = nil
        recapScreen = nil
        let playback = self.playback
        Task { await playback.endRecapHold() }
    }

    /// AVKit's player takes the picture back from the recap.
    private func placeVideoBack() {
        guard let playerController, let player = playback.player, playerController.player == nil else { return }
        if endScreen?.videoView.playerLayer.player !== player { playerController.player = player }
    }
}

// MARK: - Episodes

extension EYZFlowPlayerViewController {
    /// Marks the end screen's "Up next" as the next episode (its catalogue id).
    fileprivate static let episodeMarker = "eyzflowEpisode"

    /// Whether a season recap's moments may play on a second player here.
    /// Apple TV keeps the stills: the paused film holds its video decoder
    /// and FairPlay session, and a second FairPlay stream next to it is not
    /// dependable there (Apple TV HD has a single hardware decoder).
    fileprivate static var playsASecondPlayer: Bool {
        #if os(tvOS)
            false
        #else
            true
        #endif
    }

    /// The series' episodes: the app's own, or, for an episode on a
    /// storefront, found once from the content API.
    fileprivate func loadSeries() {
        let options = playback.options
        switch options.episodes {
        case .off:
            return
        case .list(let list):
            series = SeriesEpisodes(seriesTitle: "", episodes: Episodes.sorted(list))
            episodesChanged()
        case .automatic:
            guard let catalogueID = options.sourceType?.catalogueID, !catalogueID.isEmpty,
                  let storefrontID = options.episodesStorefrontID else { return }
            let loader = SeriesEpisodesLoader(endpoints: options.endpoints)
            Task { [weak self] in
                let found = await loader.load(
                    storefrontID: storefrontID,
                    catalogueID: catalogueID,
                    authorization: options.drmAuthorization,
                    language: options.episodesLanguage
                )
                guard let self, !self.finished, let found else { return }
                self.series = found
                self.episodesChanged()
            }
        }
    }

    /// The episode playing and its neighbours, by its catalogue id or stream.
    fileprivate var neighbours: EpisodeNeighbours {
        guard let series else { return EpisodeNeighbours() }
        return Episodes.neighbours(
            series.episodes,
            catalogueID: playback.options.sourceType?.catalogueID,
            streamID: playback.options.streamID
        )
    }

    fileprivate var episodeLabels: EpisodeLabels {
        EpisodeLabels.for(playback.options.episodesLanguage)
    }

    private func episodesChanged() {
        updateUpNext()
        episodeControlsKey = nil
        recapControlsKey = nil
        renderRecapOffer()
    }

    /// The end screen's "Up next" is the next episode when the app passes
    /// none; the app's films stay in the row.
    func updateUpNext() {
        let app = playback.options.endScreen
        guard let next = neighbours.next, app?.nextUp == nil, app?.enabled ?? true else {
            playback.setEndScreen(app)
            return
        }
        var screen = app ?? EYZFlowEndScreen()
        let title = next.displayTitle(episodeLabels)
        screen.nextUp = EndScreenItem(
            streamID: next.streamID,
            title: title.isEmpty ? next.badge : title,
            poster: next.image,
            description: next.description,
            duration: next.duration.map { .milliseconds(Int64($0 * 1000)) },
            badge: next.badge.isEmpty ? nil : next.badge,
            sourceType: .film(catalogueID: next.catalogueID),
            userInfo: [Self.episodeMarker: .string(next.catalogueID)]
        )
        playback.setEndScreen(screen)
    }

    /// The viewer picked `episode`: the app hears it first; unless it
    /// prevents it, the episode plays here from the viewer's saved position,
    /// as if the app had passed it.
    func playEpisode(_ episode: EYZFlowEpisode, source: EpisodeChange.Source) {
        let change = EpisodeChange(episode: episode, source: source)
        playback.options.onEpisodeChange?(change)
        closeEpisodesPanel()
        guard !change.isPrevented, !finished else { return }
        rememberProgress()
        var options = playback.options
        options.streamID = episode.streamID
        options.title = [series?.seriesTitle ?? "", episode.badge, episode.title].filter { !$0.isEmpty }.joined(separator: " · ")
        options.description = episode.description
        options.poster = episode.image
        switch options.sourceType {
        case .trailer: options.sourceType = .trailer(catalogueID: episode.catalogueID)
        case .film: options.sourceType = .film(catalogueID: episode.catalogueID)
        case nil: break
        }
        options.offerID = episode.offerID
        options.progressSeconds = episode.startTime
        options.autoplay = true
        // Its own recap from the stream, and its own season recap.
        if case .url = options.recap { options.recap = .stream }
        options.seasonRecap = episode.seasonRecap(RecapLanguage.wanted(
            options.preferredSubtitleLanguage, options.preferredAudioLanguage
        ))
        options.openRecapOnStart = false
        options.lastWatchedAt = nil
        swapPlayback(options)
    }

    /// Where the viewer left the episode playing, for the panel's progress.
    private func rememberProgress() {
        guard var list = series?.episodes, let current = neighbours.current,
              let index = list.firstIndex(where: { $0.catalogueID == current.catalogueID }),
              playback.player != nil else { return }
        list[index].progressSeconds = playback.positionSeconds
        if playback.isAtEnd { list[index].completed = true }
        series?.episodes = list
    }

    /// Whether the episode controls show: on an episode of a known series,
    /// while the film plays here with nothing over it.
    private var episodeControlsShown: Bool {
        #if os(iOS)
            let casting = cast?.isCasting ?? false
        #else
            let casting = false
        #endif
        return neighbours.current != nil && playerShown && !finished && playback.state == .playing
            && !isInAdBreak && !casting && !pictureInPictureActive && recapScreen == nil
            && playback.config.features.controls
    }

    // MARK: Panel

    fileprivate func openEpisodesPanel() {
        guard episodesPanel == nil, recapScreen == nil, let series, episodeControlsShown else { return }
        let current = neighbours.current
        let accent = Color(UIColor(css: playback.config.theme.accentColor) ?? UIColor(css: PlayerTheme().accentColor) ?? .systemPurple)
        let panel = EpisodesPanelView(
            episodes: series.episodes,
            currentID: current?.catalogueID,
            seriesTitle: series.seriesTitle,
            labels: episodeLabels,
            accent: accent,
            onSelect: { [weak self] episode in self?.playEpisode(episode, source: .panel) },
            onClose: { [weak self] in self?.closeEpisodesPanel() }
        )
        episodesPanel = EpisodesHostingController(panel: panel)
        renderRecapOffer()
        syncOverPlayer()
    }

    fileprivate func closeEpisodesPanel() {
        guard episodesPanel != nil else { return }
        episodesPanel = nil
        syncOverPlayer()
        renderRecapOffer()
    }

    @objc fileprivate func nextEpisodeTapped() {
        if let next = neighbours.next { playEpisode(next, source: .next) }
    }

    @objc fileprivate func episodesTapped() {
        openEpisodesPanel()
    }

    #if os(iOS)
    /// The Next episode and Episodes buttons, beside the Recap and Cast
    /// buttons under AVKit's top bar.
    fileprivate func addEpisodeButtons(to controller: AVPlayerViewController) {
        nextEpisodeButton.applyStyle()
        nextEpisodeButton.removeTarget(nil, action: nil, for: .allEvents)
        nextEpisodeButton.addTarget(self, action: #selector(nextEpisodeTapped), for: .primaryActionTriggered)
        nextEpisodeButton.controlsOwner = controller
        if nextEpisodeButton.interactions.isEmpty {
            nextEpisodeButton.addInteraction(UIContextMenuInteraction(delegate: self))
        }
        nextEpisodeButton.pin(in: controller.view)
        episodesButton.applyStyle()
        episodesButton.removeTarget(nil, action: nil, for: .allEvents)
        episodesButton.addTarget(self, action: #selector(episodesTapped), for: .primaryActionTriggered)
        episodesButton.controlsOwner = controller
        episodesButton.pin(in: controller.view)
        episodeControlsKey = nil
        renderRecapOffer()
    }

    /// Shows the buttons in the slots after the Cast and Recap buttons.
    fileprivate func renderEpisodeButtons(after taken: Int) {
        let shown = episodeControlsShown && overPlayer == nil
        let next = shown ? neighbours.next : nil
        let panel = shown && (series?.episodes.count ?? 0) > 1
        episodesButton.slot = taken
        episodesButton.isHidden = !panel
        nextEpisodeButton.slot = taken + (panel ? 1 : 0)
        nextEpisodeButton.isHidden = next == nil
        let labels = episodeLabels
        episodesButton.accessibilityLabel = labels.episodes
        if let next {
            nextEpisodeButton.accessibilityLabel = labels.nextEpisode
            nextEpisodeButton.accessibilityValue = [next.badge, next.displayTitle(labels)].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
    #endif

    #if os(tvOS)
    /// Apple TV: Next episode and Episodes in AVKit's transport bar, which
    /// the Siri Remote reaches by swiping down; the next episode's number
    /// and title under the item's name.
    fileprivate func tvEpisodeItems() -> (items: [UIMenuElement], key: String) {
        guard episodeControlsShown, episodesPanel == nil else { return ([], "-") }
        let labels = episodeLabels
        var items: [UIMenuElement] = []
        var key: [String] = []
        if let next = neighbours.next {
            let action = UIAction(title: labels.nextEpisode, image: UIImage(systemName: "forward.end.fill")) { [weak self] _ in
                self?.nextEpisodeTapped()
            }
            action.subtitle = [next.badge, next.displayTitle(labels)].filter { !$0.isEmpty }.joined(separator: " · ")
            items.append(action)
            key.append("next:\(next.catalogueID)")
        }
        if (series?.episodes.count ?? 0) > 1 {
            items.append(UIAction(title: labels.episodes, image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
                self?.openEpisodesPanel()
            })
            key.append("panel")
        }
        return (items, key.joined(separator: ","))
    }
    #endif
}

#if os(iOS)
extension EYZFlowPlayerViewController: UIContextMenuInteractionDelegate {
    /// Pressing and holding Next episode shows the next episode's card.
    public func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let next = neighbours.next else { return nil }
        let labels = episodeLabels
        return UIContextMenuConfiguration(identifier: nil) {
            let card = UIHostingController(rootView: NextEpisodeCard(episode: next, labels: labels))
            card.view.backgroundColor = .clear
            card.preferredContentSize = card.sizeThatFits(in: CGSize(width: 300, height: 1000))
            return card
        } actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: labels.nextEpisode, image: UIImage(systemName: "play.fill")) { _ in
                    self?.playEpisode(next, source: .next)
                },
            ])
        }
    }

    public func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
        animator: any UIContextMenuInteractionCommitAnimating
    ) {
        animator.addCompletion { [weak self] in self?.nextEpisodeTapped() }
    }
}
#endif

// MARK: - Ads

#if canImport(GoogleInteractiveMediaAds)
extension EYZFlowPlayerViewController {
    #if os(iOS)
    /// The ad view, over AVKit's player (and moved to a new player after
    /// casting hands playback back).
    private func addAdView(to controller: AVPlayerViewController) {
        if adView.superview !== controller.view {
            adView.removeFromSuperview()
            adView.backgroundColor = .clear
            adView.isUserInteractionEnabled = inAdBreak
            adView.translatesAutoresizingMaskIntoConstraints = false
            adSpinner.color = .white
            adSpinner.hidesWhenStopped = true
            adSpinner.translatesAutoresizingMaskIntoConstraints = false
            if adSpinner.superview == nil { adView.addSubview(adSpinner) }
            controller.view.addSubview(adView)
            NSLayoutConstraint.activate([
                adView.topAnchor.constraint(equalTo: controller.view.topAnchor),
                adView.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
                adView.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
                adView.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
                adSpinner.centerXAnchor.constraint(equalTo: adView.centerXAnchor),
                adSpinner.centerYAnchor.constraint(equalTo: adView.centerYAnchor),
            ])
        } else {
            controller.view.bringSubviewToFront(adView)
        }
        addAdCountdownView(to: controller)
        playback.adContainerAppeared()
    }

    /// The countdown, over the ad view, above AVKit's bottom bar. It takes
    /// no touches.
    private func addAdCountdownView(to controller: AVPlayerViewController) {
        if adCountdownView.superview !== controller.view {
            adCountdownView.removeFromSuperview()
            adCountdownView.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(adCountdownView)
            let guide = controller.view.safeAreaLayoutGuide
            let bottom = adCountdownView.bottomAnchor.constraint(
                equalTo: guide.bottomAnchor,
                constant: skipOffered == nil ? -72 : -128
            )
            adCountdownBottom = bottom
            NSLayoutConstraint.activate([
                adCountdownView.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
                bottom,
            ])
        } else {
            controller.view.bringSubviewToFront(adCountdownView)
        }
        adCountdownView.show(playback.adCountdown)
    }
    #else
    /// The countdown, in AVKit's content overlay: over the picture, under
    /// the transport bar, never focusable.
    private func addAdCountdownView(to controller: AVPlayerViewController) {
        guard let overlay = controller.contentOverlayView else { return }
        if adCountdownView.superview !== overlay {
            adCountdownView.removeFromSuperview()
            adCountdownView.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(adCountdownView)
            let guide = overlay.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                adCountdownView.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -90),
                adCountdownView.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -60),
            ])
        }
        adCountdownView.show(playback.adCountdown)
    }

    /// Presents the ad screen over AVKit's player while a break is under
    /// way, and dismisses it after. One transition at a time; each one ends
    /// by checking again.
    fileprivate func syncAdScreen() {
        guard !adScreenTransitioning, let playerController else { return }
        let shown = adScreen.presentingViewController != nil
        let wanted = inAdBreak && playerShown && !finished && playerController.presentingViewController != nil
        if wanted, !shown {
            guard playerController.presentedViewController == nil else { return }
            adScreenTransitioning = true
            adScreen.onAppear = { [weak self] in self?.playback.adContainerAppeared() }
            adScreen.onMenu = { [weak self] in
                // Menu leaves the player, as it does outside an ad; this screen
                // showing again closes the playback (`viewDidAppear`).
                self?.dismiss(animated: true)
            }
            adScreen.onPlayPause = { [weak self] in self?.playback.toggleAdPause() }
            playerController.present(adScreen, animated: false) { [weak self] in
                self?.adScreenTransitioning = false
                self?.syncAdScreen()
            }
        } else if !wanted, shown {
            adScreenTransitioning = true
            adScreen.dismiss(animated: false) { [weak self] in
                self?.adScreenTransitioning = false
                self?.syncAdScreen()
            }
        }
    }
    #endif
}

extension EYZFlowPlayerViewController: AdContainerHost {
    var adContainer: (view: UIView, viewController: UIViewController)? {
        #if os(iOS)
            guard let playerController, adView.superview === playerController.view, adView.window != nil else { return nil }
            return (adView, playerController)
        #else
            guard adScreen.viewIfLoaded?.window != nil else { return nil }
            return (adScreen.view, adScreen)
        #endif
    }

    func adStateChanged(inBreak: Bool, adPlaying: Bool) {
        inAdBreak = inBreak
        if inBreak { episodesPanel = nil }
        // AVKit's controls (seek, tracks, Picture in Picture, AirPlay) and the
        // Cast button are off during a break.
        playerController?.showsPlaybackControls = !inBreak
        #if os(iOS)
            // The ad view takes the touches.
            playerController?.canStartPictureInPictureAutomaticallyFromInline = !inBreak
            adView.isUserInteractionEnabled = inBreak
            adView.backgroundColor = adPlaying ? .black : .clear
            if inBreak, !adPlaying {
                adSpinner.startAnimating()
            } else {
                adSpinner.stopAnimating()
            }
            castButton.isHidden = (cast?.devices.isEmpty ?? true) || (cast?.isCasting ?? false) || inBreak
            renderRecapOffer()
        #else
            // No scrubbing past the break; the ad screen takes the focus.
            playerController?.requiresLinearPlayback = inBreak
            adScreen.render(waiting: inBreak && !adPlaying, adPlaying: adPlaying)
            syncAdScreen()
            renderRecapOffer()
        #endif
        renderSkip()
        syncOverPlayer()
    }

    func adCountdownChanged(_ seconds: Int?) {
        adCountdownView.show(seconds)
    }

    #if os(tvOS)
    func adFocusChanged(_ environment: (any UIFocusEnvironment)?) {
        adScreen.adFocusEnvironment = environment
    }
    #endif
}

/// The notice before a mid-roll: a small rounded label. Not interactive:
/// touches go through to the player, and VoiceOver reads it as text.
final class AdCountdownView: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = UIColor(white: 0, alpha: 0.72)
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        label.textColor = .white
        let base = UIFont.preferredFont(forTextStyle: .footnote)
        label.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: base.pointSize, weight: .medium))
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .updatesFrequently]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Seconds (5 … 1) to show, or nil to hide.
    func show(_ seconds: Int?) {
        guard let seconds else {
            isHidden = true
            return
        }
        let text = AdCountdown.label(seconds)
        let appearing = isHidden
        label.text = text
        accessibilityLabel = text
        isHidden = false
        // Spoken once when it appears, not every second.
        if appearing, UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}

#if os(tvOS)
/// The ad screen on Apple TV, presented over AVKit's player for an ad break:
/// IMA's display container. Focus goes to IMA's focus environment (a
/// skippable ad's skip button) when it has one. Menu leaves the player,
/// Play/Pause pauses or resumes the ad, and no press reaches AVKit's player
/// underneath, so the content cannot be played or moved during the ad.
final class AdBreakViewController: UIViewController {
    var onAppear: (() -> Void)?
    var onMenu: (() -> Void)?
    var onPlayPause: (() -> Void)?

    /// IMA's `IMAAdDisplayContainer.focusEnvironment`.
    var adFocusEnvironment: (any UIFocusEnvironment)? {
        didSet {
            guard (adFocusEnvironment as AnyObject?) !== (oldValue as AnyObject?) else { return }
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
    }

    private let spinner = UIActivityIndicatorView(style: .large)

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear?()
        setNeedsFocusUpdate()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if let adFocusEnvironment { return [adFocusEnvironment] }
        return super.preferredFocusEnvironments
    }

    /// Waiting for the ad: the paused content shows through, with a spinner.
    /// Playing: black under IMA's ad.
    func render(waiting: Bool, adPlaying: Bool) {
        loadViewIfNeeded()
        view.backgroundColor = adPlaying ? .black : .clear
        if waiting {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.filter { !AdBreakPress.swallowed($0.type) }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            switch AdBreakPress.action(for: press.type) {
            case .leave: onMenu?()
            case .togglePause: onPlayPause?()
            case .ignore, .none: break
            }
        }
        let rest = presses.filter { !AdBreakPress.swallowed($0.type) }
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.filter { !AdBreakPress.swallowed($0.type) }
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.filter { !AdBreakPress.swallowed($0.type) }
        if !rest.isEmpty { super.pressesChanged(rest, with: event) }
    }
}

/// The ad screen's view of a press: what `AdBreakRemoteAction` decides.
enum AdBreakPress {
    static func action(for type: UIPress.PressType) -> AdBreakRemoteAction? {
        let button: AdBreakRemoteButton = switch type {
        case .menu: .menu
        case .playPause: .playPause
        case .select: .select
        default: .other
        }
        return AdBreakRemoteAction(button)
    }

    /// Not passed on to AVKit's player underneath.
    static func swallowed(_ type: UIPress.PressType) -> Bool { action(for: type) != nil }
}
#endif
#endif

// MARK: - AVPlayerViewControllerDelegate

extension EYZFlowPlayerViewController: AVPlayerViewControllerDelegate {
    #if os(iOS)
    public nonisolated func playerViewControllerWillStartPictureInPicture(_ controller: AVPlayerViewController) {
        MainActor.assumeIsolated {
            pictureInPictureActive = true
            renderRecapOffer()
        }
    }

    public nonisolated func playerViewControllerDidStopPictureInPicture(_ controller: AVPlayerViewController) {
        MainActor.assumeIsolated {
            pictureInPictureActive = false
            renderRecapOffer()
            if restoringFromPictureInPicture {
                restoringFromPictureInPicture = false
            } else if presentingViewController == nil {
                // The floating window was closed without returning to the app's
                // player: the playback ends.
                finish()
            }
        }
    }

    public nonisolated func playerViewController(
        _ controller: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        let completion = Unchecked(completionHandler)
        MainActor.assumeIsolated {
            restoringFromPictureInPicture = true
            guard let host = Self.topViewController() else {
                completion.value(false)
                return
            }
            if presentingViewController == nil {
                host.present(self, animated: false) { [self] in
                    present(controller, animated: true) { completion.value(true) }
                }
            } else if controller.presentingViewController == nil {
                present(controller, animated: true) { completion.value(true) }
            } else {
                completion.value(true)
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    #endif
}

/// Keeps a player alive while it plays only in the Picture in Picture window,
/// with its screen dismissed.
@MainActor
enum PictureInPictureKeeper {
    private static var players: [ObjectIdentifier: EYZFlowPlayerViewController] = [:]

    static func keep(_ player: EYZFlowPlayerViewController) {
        players[ObjectIdentifier(player)] = player
    }

    static func release(_ player: EYZFlowPlayerViewController) {
        players[ObjectIdentifier(player)] = nil
    }
}

/// Presents the EYZFlow player full screen.
@MainActor
public enum EYZFlowPlayer {
    /// Presents a player for `options` from `presenter`, or from the key
    /// window's top view controller. Returns it, or nil with no window.
    @discardableResult
    public static func present(
        _ options: EYZFlowPlayerOptions,
        from presenter: UIViewController? = nil
    ) -> EYZFlowPlayerViewController? {
        let player = EYZFlowPlayerViewController(options: options)
        let host = presenter ?? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
            var top = window?.rootViewController
            while let presented = top?.presentedViewController { top = presented }
            return top
        }()
        guard let host else { return nil }
        host.present(player, animated: true)
        return player
    }
}
#endif

#if os(iOS)
/// The skip button: a rounded label over the player in the theme's bar and
/// text colours, with a thin outline. VoiceOver reads it as a button.
final class SkipSignalButton: UIButton {
    private var theme = PlayerTheme()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        apply(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func apply(theme: PlayerTheme) {
        self.theme = theme
        let fallback = PlayerTheme()
        let background = UIColor(css: theme.controlsBarColor) ?? UIColor(css: fallback.controlsBarColor)!
        let text = UIColor(css: theme.textColor) ?? UIColor(css: fallback.textColor)!
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = background
        configuration.baseForegroundColor = text
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 18, bottom: 11, trailing: 18)
        configuration.background.cornerRadius = CGFloat(cssLength(theme.borderRadius) ?? 10)
        configuration.background.strokeColor = text.withAlphaComponent(0.55)
        configuration.background.strokeWidth = 1
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline)
                .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
            return attributes
        }
        configuration.title = self.configuration?.title
        self.configuration = configuration
    }

    /// The signal to offer, or nil to hide.
    func show(_ signal: StreamSignal?) {
        guard let signal else {
            isHidden = true
            return
        }
        configuration?.title = signal.skipLabel()
        accessibilityLabel = signal.skipLabel()
        isHidden = false
    }
}
#endif
