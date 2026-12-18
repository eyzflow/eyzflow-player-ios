import EYZFlowPlayerCore
import Foundation
#if os(iOS) || os(tvOS)
import UIKit
#endif

/// What to play and how: the stream, the viewer's credentials and the hooks
/// the app wants. The Flutter package's `EYZFlowPlayer` parameters.
public struct EYZFlowPlayerOptions: Sendable {
    /// The EYZFlow stream id (not the catalogue id).
    public var streamID: String
    public var title: String
    public var description: String?
    /// Shown while casting and on the TV.
    public var poster: URL?
    /// A film plays with FairPlay; a trailer, or nil, plays clear. Either
    /// opens a playback session with `storefrontID` and `drmAuthorization`.
    public var sourceType: EYZFlowSourceType?
    /// Where to start, in seconds; nil starts at the beginning.
    public var progressSeconds: Double?

    /// `pk_…` from the dashboard's Player → Keys. Without it there is no key
    /// check and no analytics. The app's bundle id must be on the key's
    /// allowed apps.
    public var playerKey: String?
    /// A player config from the dashboard (Player → Configs), `cfg_…`. Its
    /// ads (`features.ads` and `ads.adTagUrl`) play on iPhone, iPad and Apple TV.
    public var configID: String?
    /// Wins over the dashboard config, field by field, as the web player's
    /// inline `config`; e.g. `PlayerConfigOverride(features: .init(ads: true),
    /// ads: PlayerAdsConfig(adTagURL: tag))`.
    public var config: PlayerConfigOverride?
    /// The viewer's `Authorization` for DRM and the playback session, e.g.
    /// `Bearer <token>`.
    public var drmAuthorization: String?
    /// Opens a playback session (with `drmAuthorization`, for clear streams
    /// too) for the stream and device limits and the plan's ads answer.
    public var storefrontID: String?
    /// Extra DRM access-token parameters.
    public var drmParameters: [String: JSONValue]
    /// The offer (film or episode) `streamID` plays. With `drmAuthorization`
    /// and `storefrontID`, the player reports the seconds the viewer watched
    /// for licensor royalties. Trailers report nothing.
    public var offerID: String?
    /// Shown in the viewer's device list.
    public var deviceName: String?
    /// The EYZFlow API and CDN origins; production by default.
    public var endpoints: EYZFlowEndpoints
    /// False turns beats off even when the key has analytics on.
    public var analytics: Bool
    /// False saves no watch progress at all, not even to `watchProgressStore`.
    /// By default a film saves its position for "Continue watching": to
    /// `watchProgressStore`, or else, with `drmAuthorization` and
    /// `storefrontID`, to the EYZFlow watch history.
    public var saveWatchProgress: Bool
    /// Where a film's watch progress goes instead of the EYZFlow watch
    /// history, e.g. the app's own backend. Nil: the EYZFlow watch history
    /// (`EYZFlowWatchHistoryStore`).
    public var watchProgressStore: (any WatchProgressStore)?
    /// Start playing as soon as the stream is ready.
    public var autoplay: Bool
    /// The bitrate playback starts at, in bits per second, e.g. 20_000_000 to
    /// start background and short videos at the top quality instead of
    /// blurry: the player starts on the highest quality at or below it.
    /// Quality still adapts after the start. Wins over the config's
    /// `startBitrate`; nil: the config's, else AVPlayer's own start.
    public var startBitrate: Int?
    /// With `startBitrate`: also leaves the qualities below half of the start
    /// one out of the playlist, so AVPlayer cannot fall back to the lowest
    /// before it has measured the connection, which it otherwise does on all
    /// but fast connections. If playback stalls, the player plays on from the
    /// full playlist at the same position. Off by default: on a slow
    /// connection the first seconds can stall before that happens. Suits
    /// short and background videos. Wins over the config's
    /// `keepStartQuality`; nil: the config's, else off.
    public var keepStartQuality: Bool?
    /// The Cast receiver films play on: the EYZFlow receiver by default. Nil
    /// turns Chromecast off. iPhone and iPad only.
    public var castReceiverAppID: String?

    /// `.highlight` plays only the stream's highlight (its most catchy part,
    /// marked in Stream → Signals), e.g. as a preview: from its start (or
    /// from `progressSeconds` when that is inside it) to its end, where
    /// playback pauses (`onHighlightEnd`), or starts the highlight again when
    /// the config's `features.loop` is on. It starts muted
    /// (`highlightMuted`). No ads, skip buttons, recap, end screen, Cast,
    /// watch progress or watched seconds. A stream without a highlight plays
    /// like any other. Read when the playback starts: to change it, start a
    /// new playback (`EYZFlowPlayerViewController.setPlayback(_:)` does).
    /// Default `.full`.
    public var playback: PlaybackMode
    /// With `playback: .highlight` and a highlight: start muted. Default
    /// true; the viewer can turn the sound on where AVKit offers it.
    public var highlightMuted: Bool
    /// With `playback: .highlight`: the highlight played to its end and
    /// paused there (not when looping). Once per run through it.
    public var onHighlightEnd: (@MainActor @Sendable () -> Void)?

    /// Every playback event, in order.
    public var onEvent: (@MainActor @Sendable (PlaybackEvent) -> Void)?
    /// Playback entered an intro, recap or credits signal marked on the stream
    /// (Stream → Signals), or left one (nil). Never the highlight. For example, offer the next
    /// episode when `.closingCredits` starts. The same as the `signalStarted`
    /// and `signalEnded` events.
    public var onSignal: (@MainActor @Sendable (StreamSignal?) -> Void)?
    /// The built-in end screen with the films you pass (up next, similar
    /// films); nil shows none.
    public var endScreen: EYZFlowEndScreen?
    #if os(iOS) || os(tvOS)
    /// Your own view controller over the player at a signal or after the
    /// end; it wins over `endScreen` when it returns one.
    public var overlay: EYZFlowOverlayProvider?
    #endif
    /// A stream or device limit refused or ended playback.
    public var onLimitReached: (@MainActor @Sendable (PlaybackLimitError) -> Void)?
    /// The player key check refused the app.
    public var onLicenseError: (@MainActor @Sendable (PlayerLicenseError) -> Void)?
    /// The viewer-facing text of every failure.
    public var onError: (@MainActor @Sendable (String) -> Void)?
    /// The player was closed, by the viewer or after a failure.
    public var onClose: (@MainActor @Sendable () -> Void)?

    /// Recap: the story so far as a slideshow, from the stream's
    /// `recaps/index.json` on the stream CDN (`.stream`, the default), from
    /// the URL of a recap VTT (`.url`), or none (`.off`). The config's
    /// `features.recap: false` turns it off too. A stream without a recap
    /// shows no Recap button.
    public var recap: EYZFlowRecapSource
    /// A recap of the episodes before (the URL of a recap VTT, e.g. the
    /// episode offer's `full_film.season_recaps` entry in the viewer's
    /// language), offered in this episode's first 5 minutes.
    public var seasonRecap: URL?
    /// The recap plays each slide's moment of the film on its photo instead
    /// of the still, from the main stream. Nil: the config's
    /// `features.recapVideo` (default off). Film recaps only: a season
    /// recap, a stream with ads, or Reduce Motion keep the stills.
    public var recapVideo: Bool?
    /// With recap video, whether the film's sound plays quietly under the
    /// moments when the viewer never chose: a speaker button in the recap
    /// toggles it, and the viewer's choice is remembered on the device. Nil:
    /// the config's `features.recapSound` (default off).
    public var recapSound: Bool?
    /// The language the viewer picked for subtitles in the app (BCP 47,
    /// e.g. "de"): subtitles in it show from the start when the stream has
    /// them, and the recap comes in it first, then in
    /// `preferredAudioLanguage`, then in the device's languages. The viewer
    /// can still change the subtitles.
    public var preferredSubtitleLanguage: String?
    /// The language the viewer picked for audio in the app (BCP 47, e.g.
    /// "de"): the film starts in it when the stream has it, otherwise in
    /// AVPlayer's pick. Recap moments play in it too, and the viewer's own
    /// audio comes back when the recap closes.
    public var preferredAudioLanguage: String?
    /// When the viewer last watched this film. Resuming 3 or more days later
    /// shows the Recap button prominently ("Catch up").
    public var lastWatchedAt: Date?
    /// Opens the film's recap as soon as the film plays at its start
    /// position, e.g. after a Recap button on the app's film page (see
    /// `RecapLoader.offerBeforePlay`). Once, and only in the first seconds
    /// of playback: a stream without a recap just plays. Closing it plays on.
    public var openRecapOnStart: Bool
    /// The viewer opened the recap (the film pauses).
    public var onRecapOpen: (@MainActor @Sendable (RecapOpening) -> Void)?
    /// The viewer closed the recap; the film plays on.
    public var onRecapClose: (@MainActor @Sendable () -> Void)?

    /// The series' episodes, for the Next episode button, the Episodes panel
    /// and the end screen's "Up next" (EYF-557). `.automatic` (the default)
    /// finds them from the episode's catalogue id (`sourceType`) on
    /// `storefrontID` (or `drmParameters["storefront_id"]`); `.list` takes
    /// the app's own; `.off` shows no episode controls.
    public var episodes: EYZFlowEpisodeSource
    /// The viewer picked another episode (Next episode, the Episodes panel,
    /// "Up next"). Unless the app calls `preventDefault()`, the player plays
    /// it in place, from the viewer's saved position, as if the app had
    /// passed its stream, catalogue id and offer: watch progress and
    /// royalties go to it. With `preventDefault()` the switch is the app's
    /// (e.g. an episode the viewer still has to buy).
    public var onEpisodeChange: (@MainActor @Sendable (EpisodeChange) -> Void)?

    public init(
        streamID: String,
        title: String,
        description: String? = nil,
        poster: URL? = nil,
        sourceType: EYZFlowSourceType? = nil,
        progressSeconds: Double? = nil,
        playerKey: String? = nil,
        configID: String? = nil,
        config: PlayerConfigOverride? = nil,
        drmAuthorization: String? = nil,
        storefrontID: String? = nil,
        drmParameters: [String: JSONValue] = [:],
        offerID: String? = nil,
        deviceName: String? = nil,
        endpoints: EYZFlowEndpoints = EYZFlowEndpoints(),
        analytics: Bool = true,
        watchProgressStore: (any WatchProgressStore)? = nil,
        saveWatchProgress: Bool = true,
        autoplay: Bool = true,
        startBitrate: Int? = nil,
        keepStartQuality: Bool? = nil,
        castReceiverAppID: String? = eyzflowCastReceiverAppID,
        playback: PlaybackMode = .full,
        highlightMuted: Bool = true,
        onHighlightEnd: (@MainActor @Sendable () -> Void)? = nil,
        onEvent: (@MainActor @Sendable (PlaybackEvent) -> Void)? = nil,
        onSignal: (@MainActor @Sendable (StreamSignal?) -> Void)? = nil,
        endScreen: EYZFlowEndScreen? = nil,
        onLimitReached: (@MainActor @Sendable (PlaybackLimitError) -> Void)? = nil,
        onLicenseError: (@MainActor @Sendable (PlayerLicenseError) -> Void)? = nil,
        onError: (@MainActor @Sendable (String) -> Void)? = nil,
        onClose: (@MainActor @Sendable () -> Void)? = nil,
        recap: EYZFlowRecapSource = .stream,
        seasonRecap: URL? = nil,
        recapVideo: Bool? = nil,
        recapSound: Bool? = nil,
        preferredSubtitleLanguage: String? = nil,
        preferredAudioLanguage: String? = nil,
        lastWatchedAt: Date? = nil,
        openRecapOnStart: Bool = false,
        onRecapOpen: (@MainActor @Sendable (RecapOpening) -> Void)? = nil,
        onRecapClose: (@MainActor @Sendable () -> Void)? = nil,
        episodes: EYZFlowEpisodeSource = .automatic,
        onEpisodeChange: (@MainActor @Sendable (EpisodeChange) -> Void)? = nil
    ) {
        self.streamID = streamID
        self.title = title
        self.description = description
        self.poster = poster
        self.sourceType = sourceType
        self.progressSeconds = progressSeconds
        self.playerKey = playerKey
        self.configID = configID
        self.config = config
        self.drmAuthorization = drmAuthorization
        self.storefrontID = storefrontID
        self.drmParameters = drmParameters
        self.offerID = offerID
        self.deviceName = deviceName
        self.endpoints = endpoints
        self.analytics = analytics
        self.watchProgressStore = watchProgressStore
        self.saveWatchProgress = saveWatchProgress
        self.autoplay = autoplay
        self.startBitrate = startBitrate
        self.keepStartQuality = keepStartQuality
        self.castReceiverAppID = castReceiverAppID
        self.playback = playback
        self.highlightMuted = highlightMuted
        self.onHighlightEnd = onHighlightEnd
        self.onEvent = onEvent
        self.onSignal = onSignal
        self.endScreen = endScreen
        self.onLimitReached = onLimitReached
        self.onLicenseError = onLicenseError
        self.onError = onError
        self.onClose = onClose
        self.recap = recap
        self.seasonRecap = seasonRecap
        self.recapVideo = recapVideo
        self.recapSound = recapSound
        self.preferredSubtitleLanguage = preferredSubtitleLanguage
        self.preferredAudioLanguage = preferredAudioLanguage
        self.lastWatchedAt = lastWatchedAt
        self.openRecapOnStart = openRecapOnStart
        self.onRecapOpen = onRecapOpen
        self.onRecapClose = onRecapClose
        self.episodes = episodes
        self.onEpisodeChange = onEpisodeChange
    }

    /// The source the player plays, before the access header is known.
    public var source: EYZFlowSource {
        EYZFlowSource(
            id: streamID,
            title: title,
            description: description,
            poster: poster,
            sourceType: sourceType,
            progressSeconds: progressSeconds
        )
    }

    /// Where this playback saves watch progress, or nil for nowhere: see
    /// `saveWatchProgress` and `watchProgressStore`.
    func resolvedWatchProgressStore(http: any HTTPClient = URLSessionHTTPClient()) -> (any WatchProgressStore)? {
        resolveWatchProgressStore(
            sourceType: sourceType,
            saveWatchProgress: saveWatchProgress,
            appStore: watchProgressStore,
            authorization: drmAuthorization,
            storefrontID: storefrontID,
            offerID: offerID,
            endpoints: endpoints,
            http: http
        )
    }

    /// Whether this plays with DRM.
    public var isProtected: Bool { sourceType?.isProtected ?? false }

    /// The storefront the episodes are read from: `storefrontID`, else the
    /// DRM parameters' `storefront_id` (an app that opens no playback
    /// session), as the web player reads it.
    var episodesStorefrontID: String? {
        if let storefrontID, !storefrontID.isEmpty { return storefrontID }
        if let id = drmParameters["storefront_id"]?.stringValue, !id.isEmpty { return id }
        return nil
    }

    /// The language the episodes' texts are read in: the app's subtitle
    /// language, then its audio language (nil: the API's default).
    var episodesLanguage: String? { preferredSubtitleLanguage ?? preferredAudioLanguage }
}

extension EYZFlowPlayerOptions {
    /// These options for `episode` in place of the one playing, as if the
    /// app had passed it: its stream, catalogue id (same source kind), offer
    /// and title, from the viewer's saved position, with its own recap and
    /// season recap, playing at once, in full. Watch progress settings stay.
    public func switched(to episode: EYZFlowEpisode, seriesTitle: String?) -> EYZFlowPlayerOptions {
        var options = self
        options.streamID = episode.streamID
        options.title = [seriesTitle ?? "", episode.badge, episode.title].filter { !$0.isEmpty }.joined(separator: " · ")
        options.description = episode.description
        options.poster = episode.image
        switch sourceType {
        case .trailer: options.sourceType = .trailer(catalogueID: episode.catalogueID)
        case .film: options.sourceType = .film(catalogueID: episode.catalogueID)
        case nil: break
        }
        options.offerID = episode.offerID
        options.progressSeconds = episode.startTime
        options.autoplay = true
        if case .url = recap { options.recap = .stream }
        options.seasonRecap = episode.seasonRecap(RecapLanguage.wanted(preferredSubtitleLanguage, preferredAudioLanguage))
        options.openRecapOnStart = false
        options.lastWatchedAt = nil
        // A picked episode plays in full.
        options.playback = .full
        return options
    }
}

/// Where the player finds the series' episodes.
public enum EYZFlowEpisodeSource: Sendable, Hashable {
    /// From the content API, for an episode with a catalogue id and a
    /// storefront. A film finds none and shows nothing.
    case automatic
    /// The app's own list (any order; the player sorts it).
    case list([EYZFlowEpisode])
    /// No episode controls.
    case off
}

/// The viewer picked another episode: `onEpisodeChange` hears it first.
@MainActor
public final class EpisodeChange {
    /// Where the pick came from.
    public enum Source: String, Sendable {
        /// The Next episode button.
        case next
        /// The Episodes panel.
        case panel
        /// The end screen's "Up next", by the viewer or its countdown.
        case upNext
    }

    public let episode: EYZFlowEpisode
    public let source: Source
    public private(set) var isPrevented = false

    init(episode: EYZFlowEpisode, source: Source) {
        self.episode = episode
        self.source = source
    }

    /// The player does not switch: the app handles it.
    public func preventDefault() {
        isPrevented = true
    }
}

/// Where the player finds the stream's recap.
public enum EYZFlowRecapSource: Sendable, Hashable {
    /// `{streamID}/recaps/index.json` on the stream CDN, in the viewer's language.
    case stream
    /// A recap VTT at this URL.
    case url(URL)
    /// No recap.
    case off
}
