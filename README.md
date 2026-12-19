# EYZFlowPlayer

The EYZFlow video player for iOS and tvOS apps, as a Swift package.

It plays EYZFlow streams full screen in AVKit's own player, with the EYZFlow
rules built in, the same as the EYZFlow web player and the Flutter package
[`eyzflow_player`](https://pub.dev/packages/eyzflow_player):

- **FairPlay** through `AVContentKeySession`, with the viewer's DRM access token,
- **AirPlay**, **Picture in Picture**, subtitle and audio menus from AVKit, and
  on Apple TV the scrubbing previews from the streams' I-frame playlists,
- **Chromecast** on iPhone and iPad, to the EYZFlow Cast receiver, with no
  Google Cast SDK,
- the **player key check** (`POST /v1/player/license`) and its renewal,
- **playback sessions** for the plan's stream and device limits (and whether
  the plan plays ads), with the same messages as the web and Flutter players,
- **playback quality analytics** ("beats", `POST /v1/player/beat`),
- **watch progress** for films, saved to the EYZFlow watch history or where
  the app says,
- **ads** on iPhone, iPad and Apple TV from the player config, through
  Google IMA, at the stream's ad break markers.

Requirements: iOS 16, iPadOS 16, tvOS 16, Swift 6. One third-party
dependency, Google's IMA SDK, as two packages:
[for iOS](https://github.com/googleads/swift-package-manager-google-interactive-media-ads-ios)
(linked on iOS only) and
[for tvOS](https://github.com/googleads/swift-package-manager-google-interactive-media-ads-tvos)
(`GoogleInteractiveMediaAdsTvOS`, linked on tvOS only). Both frameworks are
the module `GoogleInteractiveMediaAds`.

## Install

```swift
.package(url: "https://github.com/eyzflow/eyzflow-player-ios", from: "0.13.0"),
// …
.product(name: "EYZFlowPlayer", package: "EYZFlowPlayer"),
```

```swift
import EYZFlowPlayer
```

## Use

```swift
EYZFlowPlayer.present(EYZFlowPlayerOptions(
    streamID: streamID,                         // the EYZFlow stream id
    title: "The film",
    sourceType: .film(catalogueID: catalogueID), // .trailer(…) plays without DRM
    progressSeconds: 754,                       // resume, or nil
    playerKey: "pk_…",                          // optional: key check and analytics
    drmAuthorization: "Bearer \(viewerToken)",
    storefrontID: storefrontID,                 // stream and device limits
    offerID: offerID,                           // royalties: the seconds watched
    onLimitReached: { limit in /* STREAM_LIMIT, DEVICE_LIMIT, … */ },
    onClose: { /* the viewer closed the player */ },
    preferredSubtitleLanguage: "de",            // German subtitles from the start, when there
    preferredAudioLanguage: "de"                // start in German audio when the stream has it
))
```

Or present `EYZFlowPlayerViewController(options:)` yourself. It shows a
spinner while the key check and the playback session run, then AVKit's
player, and a message with a Close button when playback is refused or fails.
`EYZFlowPlayback` is the same without UI, for an app with its own player
screen: it gives you the `AVPlayer`.

### Watch progress

A film (`sourceType: .film(catalogueID:)`) saves the viewer's position for
"Continue watching" by itself. With `drmAuthorization` and `storefrontID` it
goes to the EYZFlow watch history,
`PUT /v1/content/storefront/{storefrontID}/watch-history` with
`catalogue_id`, `progress_seconds` (whole seconds), `completed` and, when you
pass `offerID`, `offer_id`. Without those credentials nothing is sent.
Trailers save nothing.

Films save their position every 10 seconds while playing, on a pause, a seek
and when the app leaves, and as completed at the end. A film counts as
completed from 95 % of its duration on, or from the player config's
`watchProgress.completedPercent` (50–100; 100 means only the end itself).
A resumed film saves nothing until playback reaches the resume point (or the
viewer seeks), so a resume never overwrites the viewer's place with 0, and a
film opened and closed at once is not saved at 0 s.

To save somewhere else, for example your own backend, pass a
`WatchProgressStore` of your own. It replaces the EYZFlow watch history:

```swift
struct MyWatchHistory: WatchProgressStore {
    func save(catalogueID: String, progressSeconds: Double, completed: Bool) async throws {
        try await api.saveProgress(catalogueID, progressSeconds, completed)
    }
}

EYZFlowPlayerOptions(…, watchProgressStore: MyWatchHistory())
```

`saveWatchProgress: false` saves nothing at all. An app that already saves
watch progress to the EYZFlow API itself should pass it, or each position is
saved twice.

### Royalties

Licensor royalties are counted from the seconds viewers watch. With
`offerID` (the film or episode played), `drmAuthorization` and
`storefrontID`, the player reports them itself to
`POST /v1/content/storefront/{storefrontID}/playback-events`: every 30
seconds while the film plays, at once on a pause, at the end and when the app
goes to the background, and a last time when the player closes. Only time
spent playing the film counts: not ads, pauses, seeks or stalls, while
casting included. Each report carries the seconds since the previous one (at
most 120) and one session id per playback; seconds a report could not
deliver go with the next one. The film's catalogue id goes with it.

Trailers report nothing. It works with or without a player key and
analytics. An app that sends these events itself should stop once it passes
`offerID`, or the seconds are counted twice.

### Host setup

- **Picture in Picture:** add the `audio` background mode
  (`UIBackgroundModes`) to your app. When the viewer starts it, the player
  screen closes and the app is usable while the film plays on; tapping the
  window's restore button brings the player back.
- **Player key:** add your app's bundle id to the key's allowed apps, with the
  platform `ios` or `tvos`.
- **Chromecast:** add to your Info.plist

  ```xml
  <key>NSLocalNetworkUsageDescription</key>
  <string>Finds TVs on your network to play films on.</string>
  <key>NSBonjourServices</key>
  <array><string>_googlecast._tcp</string></array>
  ```

  The player looks for TVs once the film plays (the first time, iOS asks the
  viewer for the Local Network permission) and shows a Cast button when it
  finds one. The button appears and fades with the native playback controls.
  Casting starts at the phone's position and carries over the
  selected audio and subtitle languages when the TV offers them. The phone
  shows progress and controls for play, pause, seeking and track selection.
  Analytics and watch progress continue during casting. Stop casting returns
  to the TV's position with its last confirmed language choices, including
  subtitles off. If the playback session is revoked, the player stops the TV.
  `castReceiverAppID: nil`
  turns Chromecast off.
- **Ads:** nothing to add for the player. IMA is a dynamic framework that
  Xcode embeds with the package. If your app asks for tracking
  permission (App Tracking Transparency), ask before playback so IMA can use
  the advertising identifier; otherwise IMA requests ads without it.

### Errors

The player handles some errors on its own: it plays on without a licence
token when the key check can't be made, and it shows its failure screen when
AVFoundation or FairPlay fails. To send those errors to your crash reporter,
set `onEYZFlowPlayerError` once at launch:

```swift
onEYZFlowPlayerError = { what, error in
    // what: e.g. "licence check failed", "playback failed"
    SentrySDK.capture(error: error)
}
```

`error` is the raw error. It can hold stream or licence URLs with tokens in
their queries, so redact it before it leaves the device. A failure that
AVFoundation only gives as text arrives as `EYZFlowPlaybackFailure`. The
handler runs on the main actor.

### Ads

The player plays ads on iPhone, iPad and Apple TV when its config has **Ads** on and an
**Ad tag URL** (dashboard: Player → Configs; `features.ads` and
`ads.adTagUrl`), either from `configID` or from `config`, which wins over the
dashboard config:

```swift
EYZFlowPlayerOptions(
    streamID: streamID,
    title: "The film",
    configID: "cfg_…",                       // or, inline:
    config: PlayerConfigOverride(
        features: PlayerFeaturesOverride(ads: true),
        ads: PlayerAdsConfig(adTagURL: "https://pubads.g.doubleclick.net/gampad/ads?…")
    )
)
```

With Ads off, or an empty tag, no ad request is made at all.

**The viewer's plan:** with `storefrontID` and `drmAuthorization`, the
playback session (opened for clear streams too) says whether the viewer's plan
plays ads for the title. `ads: false` means no ads at all, whatever the config
says. `ads: true`, or no answer (an older backend, no session, a failed
request), leaves it to the config. The session's `ad_targeting` key-values
(e.g. `plan=basic-ads`, `access=svod`) go into the tag's `cust_params`; the
tag's own value wins on the same key. The session answers before the pre-roll
is requested.

The tag is a
VAST or VMAP tag, requested through Google IMA, which draws the ad, its
countdown, skip button and click-through over the player.

- **Streams with ad break markers** (Stream → Signals → Ad break; the backend
  writes them into the HLS playlists as SCTE-35 `EXT-X-DATERANGE`s): ads play
  only at the markers. A marker at the start is a pre-roll; every other one
  is a mid-roll, requested from the tag when playback reaches it. Each plays
  once; markers passed by seeking do not play. The markers win over a VMAP's
  own schedule: at a marker only its pre-roll plays (none if it has no
  pre-roll), and its mid-rolls and post-roll never do, so use a VAST tag for
  these streams.
- **Streams without markers** follow the tag: a VAST pre-roll, or a VMAP's
  pre-roll, mid-rolls and post-roll.
- The content waits at a break until the ad starts, at most 12 s; an empty,
  failed or blocked tag lets it play on, with no error.
- During an ad AVKit's controls, Picture in Picture and the Cast button are
  off. No ads play on AirPlay or while casting, and when casting hands the
  film back, neither the pre-roll nor a break already played plays again.
- **Countdown before a mid-roll:** a small corner notice, "Ad in 5" … "Ad
  in 1", for the last seconds before each mid-roll (never a pre-roll or
  post-roll), in en, de, fr or nl by the device language, English otherwise.
  The length is 5 s, or the config's `ads.countdownSeconds` (1–30, rounded
  and clamped); `playback.adCountdownLength` changes it while playing.
  It counts towards the unplayed markers (a marker passed by seeking gets it
  again when approached later), or on a stream without markers towards a
  VMAP's mid-roll cue points (one played through does not come back after a
  rewind). It hides while paused, seeking, during an ad, on AirPlay or
  casting, and when the viewer seeks past the break. It takes no touches;
  VoiceOver reads it. Only when ads play for the viewer. `features.adCountdown`
  in the config turns it off (`false`); missing means on, for configs saved
  before it. `playback.showsAdCountdown` changes it while playing, without
  reloading the stream.
- **Apple TV:** the same rules (markers, the plan, the countdown, no ads
  on AirPlay), through Google's IMA SDK for tvOS. Each break shows on a
  screen presented over AVKit's player, which takes the focus and the
  remote: the transport bar is off and scrubbing is locked during the ad,
  a skippable ad's skip button takes the focus (IMA's `focusEnvironment`),
  Play/Pause pauses or resumes the ad, Select does nothing (no click-through
  on Apple TV), and Menu leaves the player as it does outside an ad. The
  countdown sits in AVKit's content overlay, over the picture and under the
  transport bar, and never takes the focus.
- `EYZFlowPlayback` on its own (an app with its own player UI) plays no
  ads: they need the player screen's ad layer.
- Events: `adBreakStarted` and `adBreakEnded` around each break, including
  one that turns out to have no ad. Analytics count the content only: ad
  time is neither played, paused nor startup time.

### Starting quality

Before it has measured the network, AVPlayer starts a stream at a low
quality and sharpens it over the first seconds; short or looping background
videos show that every time. `startBitrate` (or `startBitrate` in the player
config) sets where playback starts instead, in bits per second:

```swift
EYZFlowPlayerOptions(streamID: streamID, title: "", startBitrate: 20_000_000)
```

The player starts on the highest quality at or below it (the lowest when all
are above it), and quality still adapts after the start, so a slow connection
steps down instead of stalling. The options' value wins over the config's.

AVPlayer has no starting bitrate, only "start on the playlist's first
quality", and EYZFlow's playlists list the lowest first. So with
`startBitrate` the player loads the master playlist first, moves the quality
to start on to the top, and serves that playlist to AVPlayer itself (an
`AVAssetResourceLoader` on a scheme of its own; media playlists, segments and
FairPlay keys load as usual). Unlike the web player, there is no
`maxBitrate` cap on iPhone, iPad and Apple TV.

AVPlayer can still step down before the first frame: it measures the
connection on the small playlist files, reads it as slow, and falls back to
the lowest quality. In our tests that happened on everything but fast
connections (about 20 Mbit/s and up). `keepStartQuality` stops it, for short
and background videos:

```swift
EYZFlowPlayerOptions(streamID: streamID, title: "", startBitrate: 20_000_000, keepStartQuality: true)
```

The playlist the player serves then leaves out the qualities below half of
the start one, so AVPlayer has nothing lower to fall back to. If playback
stalls, or waits for data for 3 seconds, the player plays on from the full
playlist at the same position. It is off by default because of that pause:
on a slow connection the first seconds, or a later drop in speed, cost a few
seconds of waiting before playback goes on at a lower quality. The player
config can turn it on too (`keepStartQuality`, "Keep the starting quality" in
the dashboard); the options' value wins over it.

Ads: IMA is told to pick the ad's media file at or below `startBitrate` (or
the closest one when none is). IMA on iPhone and Apple TV prefers an ad's HLS
file, which adapts on its own, so this only picks the file of ads that have
MP4 files only. A season recap's episode moments start at `startBitrate`
too, within the recap's 720p.

### Skip intro, recap and credits

The intro, recap, opening and closing credits marked on a stream in the
dashboard (Stream → Signals) are read from its HLS playlist, in the same
fetch as the ad markers, with or without ads.

- **iPhone and iPad:** while playback is in one, a "Skip intro", "Skip recap"
  or "Skip credits" button shows over the player, above AVKit's bar. A tap
  seeks to the signal's end, never before it (the first keyframe at or
  after it), or to the end of the film, which ends it. It hides during an ad
  break; the ad countdown moves up above it when both show. It takes the
  config's theme: `controlsBarColor`, `textColor` and `borderRadius`.
- **Apple TV:** the same through AVKit's own skip button
  (`contextualActions`), over the transport bar, which the Siri Remote
  focuses.
- Text in en, de, fr or nl by the device language, English otherwise.
- `features.skipButtons: false` in the config hides the button; missing
  means on. The events still come.
- `skipButtonTypes` picks the types with a button (`intro`, `recap`,
  `openingCredits`, `closingCredits`): by default all but the closing
  credits, where skipping only ends the film. Types left out keep their
  default; an inline `PlayerConfigOverride(skipButtonTypes:)` wins per type.
- Events: `signalStarted` and `signalEnded`, with the `StreamSignal` (type,
  start, end, label), and `EYZFlowPlayerOptions.onSignal` (the signal, then
  nil), e.g. to offer the next episode when `.closingCredits` starts.
  `EYZFlowPlayback.skipSignal()` and `activeSignal` are for an app with its
  own player UI.
- The dashboard's `label` is passed on, not shown.
- The highlight is read with them but is never a signal playback is in: no
  skip button, no `signalStarted`, no `onSignal`. See
  [Highlight only](#highlight-only).

### Highlight only

The highlight is the most catchy part of a stream, marked in the dashboard
(Stream → Signals) and carried in the stream's HLS playlist like the intro
and credits (`X-EYZ-TYPE="highlight"`, at most one per stream).
`playback: .highlight` plays only that part, e.g. as a preview on a film
page, as the web player 0.21.0 does:

```swift
let player = EYZFlowPlayerViewController(options: EYZFlowPlayerOptions(
    streamID: streamID,
    title: "Film",
    sourceType: .film(catalogueID: catalogueID),
    drmAuthorization: "Bearer \(viewerToken)",
    storefrontID: storefrontID,
    playback: .highlight,           // default .full
    highlightMuted: true,           // the default
    onHighlightEnd: { showWatchFilmButton() }
))
```

- It starts at the highlight's start (or at `progressSeconds` when that is
  inside the highlight), muted unless `highlightMuted` is false. With
  `autoplay`, playback waits until the player is at the highlight, so the
  film's opening does not play first.
- At the highlight's end playback pauses and `onHighlightEnd` fires, once;
  Play starts the highlight again. With the config's `features.loop` on, it
  starts the highlight again instead of pausing. Playback that ends up
  before the highlight while playing goes back to its start.
- No ads, skip buttons, recap, end screen, "Up next", app overlay or Cast
  button, and no watch progress or watched seconds are saved. Beats and the
  playback session (stream and device limits) work as for the film, under
  the same access and DRM.
- `onEvent` and `EYZFlowPlayback.seek(to:)` keep positions in the film, not
  on the highlight.
- A stream without a highlight, or one whose playlist can't be read in time
  (5 s per request), plays like any other: from `progressSeconds`, with
  sound, ads, skip buttons and saved progress. Only highlight playback
  waits for the playlist's markers before the player mounts; full playback
  never does.
- The options are read when the playback starts.
  `EYZFlowPlayerViewController.setPlayback(.full)` (or `.highlight`)
  replaces the playback and loads the stream again, as on the web, where
  changing `playback` reloads it. A film picked on the end screen and a
  picked episode play in full.

**AVKit's own controls.** The player shows AVKit's `AVPlayerViewController`
on iPhone, iPad and Apple TV; it keeps playback inside the highlight itself
(the start, the end, Play outside it) and constrains AVKit's controls as far
as AVKit allows:

- **Apple TV:** the film before and after the highlight is set as the item's
  `interstitialTimeRanges`, which AVKit collapses to a dot each on its
  timeline, scrubs over and leaves out of the time remaining, and a scrub
  lands inside the highlight (`timeToSeekAfterUserNavigatedFrom`). The
  elapsed time AVKit shows is still the film's.
- **iPhone and iPad:** AVKit has no public API to shorten its timeline there
  (`interstitialTimeRanges` is read-only on iOS), so the scrubber and times
  show the whole film. A paused viewer can scrub outside the highlight; Play
  brings them back to its start, and playing outside it goes back there.
- `requiresLinearPlayback` would stop all scrubbing, inside the highlight too,
  so it is not used.
- AVKit is told to seek to the highlight's start as soon as the item is
  ready, before it plays; AVKit may show the film's first frame for that
  moment.

To show only the highlight on a seek bar of your own, drive `EYZFlowPlayback`
and use `playback.highlight` with `highlightView(_:position:buffered:)`
(position, length and buffered end relative to the highlight, clamped) and
`highlightToStream(_:_:)` (a bar position back to the film's).

**Sound.** On iPhone and iPad the viewer turns the sound on with AVKit's
volume control. AVKit on Apple TV has no mute control, so while a highlight
plays muted the player offers "Sound on" (en, de, fr, nl) as AVKit's
contextual button over the transport bar. An app can also set
`playback.player?.isMuted`.

### Recap

"The story so far" as a slideshow, as in the web player (0.13.0): a stack
of photos with a title and a few lines each, from the stream's recap, on
iPhone, iPad and Apple TV.

- **Where it comes from:** `{streamID}/recaps/index.json` on the stream CDN
  (`EYZFlowEndpoints.streamCDN`), one WebVTT file per language, read by the
  player itself (never as a subtitle track). The language: the app's
  `preferredSubtitleLanguage`, then `preferredAudioLanguage`, then the
  device's languages, else the first one. `recap: .url(…)` reads a recap VTT
  instead, `recap: .off` turns it off, and the config's `features.recap:
  false` too. A missing or broken recap (404, odd JSON, no slides) shows no
  button and logs nothing.
- **Which slides:** only those whose moment (`#t=` in the VTT) the viewer
  has passed, at most 12: every one from the last 15 minutes, then the
  earlier ones that matter most (`&p=1-3`), in film order. A slide without
  its own `#t` goes with the slide before.
- **When it is offered:** a Recap icon beside the Cast button (it shows and
  hides with AVKit's controls) from 5 minutes in, with 2 or more slides so
  far. For the first 20 seconds after a resume (`progressSeconds` > 0) a
  "Recap" button also shows over the video, in the skip button's place:
  "Catch up", in the accent colour, when `lastWatchedAt` is 3
  or more days ago. An episode with `seasonRecap` (the episodes before)
  offers "Previously" in its first 5 minutes, with the button for its first
  20 seconds. Nothing is offered when the film is finished or the end
  screen shows, during ads, while casting, AirPlaying or in Picture in
  Picture, or under the app's overlay; a skip button showing hides only the
  button over the video.
- **The slideshow:** the film pauses. Each photo lands from the side the
  slideshow travels, tilted, and drifts slowly; earlier photos move back in
  the stack, tilted the other way and darker, then fade. A blurred glow of
  the picture tints the background, the title and text sit bottom left, and
  there are no slide numbers. Progress segments on top, Back, Play/Pause,
  Next and "Continue watching" at the bottom, close in the header. Each
  slide moves on after its cue's length. Reduce Motion keeps the photos
  still, Dynamic Type sizes the text, VoiceOver reads each slide as it
  comes. Closing (or "Continue watching") plays on.
- **Recap with video** (`recapVideo`, or `features.recapVideo`; default off):
  each slide plays its own moment of the film on the front photo instead of
  the still, from the main stream (the same `AVPlayer`, FairPlay included).
  The still shows first, the video fades in once the moment plays. A moment
  runs the slide's length plus a second, never closer than a second to the
  viewer's position, at most 720p. Meanwhile nothing counts as watching: no
  events, beats, royalty seconds, watch progress, signals or ad breaks, and
  closing or backgrounding the app saves the viewer's own position. Closing
  the recap puts the film back there with its volume. The moments play in
  `preferredAudioLanguage` when the stream has it, and the viewer's own
  audio comes back when the recap closes. Slides without their own `#t`,
  streams with ads and Reduce Motion keep the stills. The next moment is not preloaded: AVPlayer buffers only around
  its own playhead and HLS segments go through no cache an app can warm, so
  it would take a second player (a second FairPlay licence and a second
  stream against the viewer's limits). Each moment seeks to the nearest
  keyframe instead, with a short forward buffer.
- **Season recap with video** (EYF-542): a season recap's slide that names
  its episode (`#t=252.5&s=<stream id>`, written by the backend since
  EYF-542) plays that episode's moment on a second, muted `AVPlayer` of its
  own, while the film stays paused in AVKit's player. That player loads the
  episode's stream at most 720p, never AirPlays, and asks for its FairPlay
  licence at that stream's licence URL with the film's `access-token` (the
  viewer's `drmAuthorization` and the player's parameters). It opens no
  playback session and sends no events, beats, watch progress or royalty
  seconds. A slide whose episode does not play (no licence for this viewer,
  an error, no frame within 5 seconds) keeps its still and the recap goes
  on. Season recaps written before EYF-542 name no episode and keep their
  stills. **Apple TV keeps the stills for season recaps:** a second
  FairPlay player beside the paused film could not be tried on an Apple TV,
  so it is not relied on there. The Simulator keeps them too (no FairPlay).
- **Sound** (`recapSound`, or `features.recapSound`; default off): with
  recap video, the film's sound plays at 30% under the moments, fading in
  and out over 0.6 s. A speaker button in the recap header toggles it; the
  viewer's choice is kept on the device (`UserDefaults`,
  `eyzflow-recap-sound`) and wins over the default.
- **Apple TV:** the Recap item sits in AVKit's transport bar wherever the
  icon would show, and the button over the video is AVKit's focusable
  contextual button, where the skip button goes (the skip button wins). In
  the slideshow, laid out for 1920x1080 inside the TV-safe area, the Siri
  Remote steps with left and right (press or swipe), Select and Play/Pause
  pause and resume, and Menu closes it and plays on. Down moves the focus
  into the button row (Back, Play, Next, the speaker, Continue watching);
  Up or Menu goes back to stepping. On open nothing in the row has the
  focus, so the first left or right steps at once. Recap with video and
  sound work as on iPhone.
- **Callbacks:** `onRecapOpen` (language, title, how many slides, season or
  not) and `onRecapClose`.
- **Before playback:** `RecapLoader().offerBeforePlay(streamID:position:…)`
  says whether a Recap button beside "Continue watching" on the app's film
  page is worth showing, by the same rules; `RecapLoader().load(…)` returns
  the recap itself. `openRecapOnStart: true` then opens it as soon as the
  film plays, once, and only in its first seconds.

### Episodes

On an episode, the viewer can move through the series, as in the web player
(0.14.0, EYF-557):

- **Next episode:** a round button beside the Recap and Cast buttons under
  AVKit's top bar (it shows and hides with AVKit's controls); VoiceOver
  reads the next episode ("S1 E4 Episode 4"). The web player's hover card
  has no touch equivalent here: the Episodes panel shows the same.
- **Episodes:** a button that opens a panel over the right of the player
  while the film plays on: the seasons as tabs, each episode with its
  picture, number, length, the viewer's progress and its story, the one
  playing marked "Now playing". The close button, a tap beside it or the
  escape gesture closes it.
- **Apple TV:** Next episode (with the next episode's number and title
  under it) and Episodes are items in AVKit's transport bar. In the
  Episodes panel the focus starts on the episode playing; up and down move
  through the episodes, up from the first reaches the season tabs, Select
  plays and Menu closes.
- **Up next:** at the closing credits, the end screen offers the next
  episode with its countdown when the app passes no `endScreen.nextUp` (the
  app's films stay in the row). The last episode has none.
- **Where the episodes come from:** with the episode's catalogue id
  (`sourceType: .film(catalogueID:)`) and `storefrontID` (or
  `drmParameters["storefront_id"]`), the player reads the episode's series
  from the content API (`catalogues/{id}`), then all its episodes
  (`catalogues/{series}/hierarchy?content_type=3`, 100 a page): each one's
  full film, picture, text in `preferredSubtitleLanguage` /
  `preferredAudioLanguage`, length, its season recaps, and with the
  viewer's `drmAuthorization` their watch progress (a token the storefront
  does not know is dropped and the list read without it). Titles such as
  "Ballroom, danser pour exister - S01E03" lose the series title and the
  code: the player shows "S1 E3" and "Episode 3". Or pass your own:
  `episodes: .list([EYZFlowEpisode(catalogueID:streamID:offerID:season:episode:title:…)])`;
  `episodes: .off` turns it all off. A film shows nothing.
  **An app with its own next-episode controls gets the player's as well
  from this version on, unless it passes `episodes: .off`.**
- **Switching:** the picked episode plays in place, from the viewer's saved
  position (from the start when finished or nearly), as if the app had
  passed its stream, catalogue id and offer: watch progress and royalties
  go to it, and its own recap and season recap ("Previously") are offered.
  `onEpisodeChange` hears it first with `change.episode` and `change.source`
  (`.next`, `.panel`, `.upNext`); call `change.preventDefault()` to handle
  it yourself (e.g. an episode the viewer still has to buy).
- Text in en, de, fr or nl.

### End screen

Pass films and the next stream, and the player shows a Netflix-like end
screen over the closing credits (the video shrinks into a corner) and after
the film:

```swift
let next = EndScreenItem(streamID: "…", title: "Episode 2", poster: posterURL, duration: .seconds(2700), badge: "S1 E2")
let options = EYZFlowPlayerOptions(
    streamID: streamID,
    title: "Episode 1",
    sourceType: .film(catalogueID: catalogueID),
    endScreen: EYZFlowEndScreen(
        items: [next, similarFilm, otherFilm],
        nextUp: next,
        onSelect: { selection in
            // selection.item, selection.autoplay; preventDefault() to handle it yourself
        }
    )
)
```

- **Up next** counts down (`autoplaySeconds`, 10 by default, 0 for none)
  and plays the next stream; Cancel stops the countdown. Any film in the
  row plays on tap (Apple TV: select).
- A pick plays **in place**, in the same AVKit player: the old playback is
  closed (position saved, last beat, session closed) and the new one runs
  its own key check, session and FairPlay. A film picked during a film
  plays as a film unless the item has its own `sourceType`.
- **When:** over the closing credits signal; on a stream without one, the
  last `secondsBeforeEnd` seconds (20 by default, 0 for only at the end);
  and after the end. `showAt: .end` shows it only after the end.
- **Back:** "Back to credits", a tap on the small video, or Menu on Apple
  TV hides it until the film ends. On iPhone and iPad the close button
  closes the player.
- Remote config: `features.endScreen: false` turns it off; the `endScreen`
  section sets `autoplaySeconds`, `showAt`, `shrinkVideo` and
  `secondsBeforeEnd`. `EYZFlowEndScreen(settings:)` wins over it,
  `enabled: false` turns it off for one player. Without items and a next
  stream nothing shows. Accent and text colours from the theme.
- **Your own overlay:** `options.overlay` is asked at every signal and at
  the end, with the signal and `controls` (skip, seek, play, pause,
  dismiss). The view controller it returns is presented over AVKit's player
  (over full screen unless it sets its own style) and wins over the end
  screen; nil shows the end screen, or nothing.
- Text in en, de, fr or nl.

## Targets

| Target | What |
| --- | --- |
| `EYZFlowPlayerCore` | Foundation only (no UIKit, no AVFoundation). Everything below. |
| `EYZFlowPlayer` | The library product: the AVKit player (`EYZFlowPlayerViewController`, `EYZFlowPlayback`, FairPlay). Re-exports `EYZFlowPlayerCore`. |
| `EYZFlowPlayerCoreTests` | Swift Testing suites, ported from the Flutter package's tests. |

## API

### Playback coordinator

One playback's EYZFlow side. Main-actor isolated, no UI.

```swift
let coordinator = PlaybackCoordinator(
    config: PlaybackCoordinatorConfig(
        streamID: source.id,
        isProtected: source.sourceType?.isProtected ?? false,
        playerKey: "pk_…",
        configID: "cfg_…",
        drmAuthorization: "Bearer \(viewerToken)",
        storefrontID: storefrontID,
        drmParameters: ["source": "internal"],
        deviceName: UIDevice.current.name,
        app: .current,              // PlayerApp(platform: .ios / .tvos, id: bundle id)
        platform: .current,         // .ios or .tvos
        offerID: offerID,           // royalty reports; nil for trailers
        catalogueID: catalogueID
    )
)
coordinator.onLimitReached = { error in … }    // PlaybackLimitError
coordinator.onLicenseError = { error in … }    // PlayerLicenseError
coordinator.onError = { message in … }         // viewer-facing text
coordinator.onStatusChange = { status in … }   // or: for await s in coordinator.statusUpdates()

await coordinator.start()
switch coordinator.status {
case .loading: break
case .ready(let accessHeader): break   // mount the player; send `access-token: accessHeader` with DRM licence requests
case .failed(let failure): break       // show failure.message
}

coordinator.handle(event: .started(sourceId: source.id, position: .zero))   // every PlaybackEvent
coordinator.onBackgrounded()                                                // app went to the background
await coordinator.close()                                                   // final beat, session closed
```

`start()` reads the device id, makes the player key check (a refusal fails;
an unreachable check plays on without a token), starts beats when the key has
analytics on, opens the playback session when there is a storefront and the
viewer's authorization, for clear streams too (a limit fails; another error
plays on; `planAds` and `adTargeting` hold its ads answer), and builds the
access header for a protected stream. While playing it renews the player token (a refusal stops playback only
when the organisation enforces), heartbeats the session (ended elsewhere stops
playback) and sends beats. A playback error whose text names a licence or limit
code (`DEVICE_LIMIT`, `APP_NOT_ALLOWED`, …) fails with that code.

`PlaybackEvent` cases: `ready`, `started`, `paused`, `resumed`,
`seeked(from:)`, `bufferingStarted`, `bufferingEnded`, `error(message:)`,
`audioTrackChanged(language:)`, `subtitleTrackChanged(language:)`,
`adBreakStarted`, `adBreakEnded`, `completed`, `closed`; each with
`sourceId`, `position` and `duration`.

### Clients and models

| Type | Does |
| --- | --- |
| `EYZFlowEndpoints` | API and stream CDN origins (production by default). |
| `PlayerPlatform`, `PlayerApp`, `eyzflowPlayerVersion` | What the player says it is (`ios`, `tvos`, …; `ios/0.13.0`). |
| `PlayerLicenseClient.acquire(_:)`, `PlayerLicenseSession` | Player key check and renewal (at `refresh_after`, never sooner than 10 s, a minute after a failure, a refusal reported once). |
| `PlaybackSessionClient` `open` / `heartbeat` / `close` | Stream and device limits (`X-Device-Id`, `platform`). |
| `buildAccessToken(_:parameters:)` | The DRM `access-token` header. |
| `DeviceIDStore`, `UserDefaultsDeviceIDStore` (`eyzflow.deviceId`), `MemoryDeviceIDStore`, `newUUIDv4()` | Device id. |
| `BeatCollector`, `BeatTransport`, `HTTPBeatSender`, `Beat` | Analytics beats (interval floor 10 s; 2xx, 400, 401 and 413 count as delivered; unsent errors go with the next beat; a final beat on stop). |
| `PlaybackEventAdapter` | Feeds `PlaybackEvent`s into a `BeatCollector`. |
| `PlayerConfig`, `PlayerConfigOverride`, `mergePlayerConfig(_:_:)`, `PlayerConfigClient` | Dashboard configs, merged with an inline override; loaded once per API origin and id, nil (the defaults) on failure or after 5 s. |
| `PlayerConfig.adTagToPlay`, `adTagForPlayback(configTag:planAds:targeting:)`, `adTagWithTargeting(_:_:)`, `PlayerAds`, `AdBreakScheduler`, `AdDriver` | The ad gate (the config and the viewer's plan), the tag's `cust_params` targeting, and when ads play (IMA-free; the player's IMA driver does the SDK work). |
| `AdCountdown`, `AdCuePointSchedule` | The countdown before a mid-roll: seconds left (5 … 1) to the nearest break ahead, a VMAP's mid-roll cue points, and the notice's text. |
| `StreamSignal`, `parseHLSSignals(_:)`, `loadHLSMarkers(http:master:)`, `HLSMarkers.highlight`, `streamHighlight(in:)` | The intro, recap, credits and highlight signals from the HLS playlists. |
| `PlaybackMode`, `HighlightKeeper`, `highlightStep(_:at:)`, `highlightStartPosition(_:requested:)`, `highlightView(_:position:buffered:)`, `highlightToStream(_:_:)`, `highlightScrubTarget(_:_:)`, `highlightOutsideRanges(_:duration:)`, `highlightSoundOnLabel(_:)` | Highlight only: where it starts, when it ends or goes back to its start, its seek bar, and Apple TV's timeline and sound button. |
| `AdBreak`, `AdBreakSchedule`, `parseHLSAdBreaks(_:)`, `loadHLSAdBreaks(http:master:)` | Ad break markers from the HLS playlists; each played once, none passed by seeking. |
| `ThumbnailTrack`, `ThumbnailLoader` | WebVTT thumbnail tracks, `at(position)`, loaded once per URL. |
| `EYZFlowSource`, `EYZFlowSourceType` | The stream source: id, title, poster, DRM header, film or trailer, progress, and its HLS, DASH, FairPlay, Widevine and thumbnail URLs. |
| `WatchProgressStore`, `EYZFlowWatchHistoryStore`, `WatchProgressRecorder`, `resolveWatchProgressStore(…)`, `PlayerWatchProgressConfig` | Watch progress: the EYZFlow watch history or the app's store, when to save, and the config's `completedPercent`. |
| `HTTPClient`, `URLSessionHTTPClient` | The network, behind a protocol. |
| `PlaybackScheduler`, `TaskScheduler`, `MonotonicClock` | The timers and clock, injectable for tests. |

Untyped JSON (DRM parameters, limit details) is a `JSONValue`, read field by
field as the Dart and web players do, so a missing or mistyped field falls back
instead of failing.

## Where it comes from

The same rules as the EYZFlow web player and the Flutter package
[`eyzflow_player`](https://pub.dev/packages/eyzflow_player): wire formats,
defaults, codes and viewer messages are the same, and the tests use the same
fixtures and expectations.

## Not yet

- Player configs (`configID`) give the key check, the ads and the skip
  button's look, but do not style AVKit's player.

## Example

`Example/EYZFlowPlayerExample.xcodeproj` is a loader app for iPhone, iPad and
Apple TV: a stream id, the viewer's token, a storefront and a player key, and
a log of every playback event, and an Ad tag URL field that turns ads on
(Google's sample tags work). The launch environment can fill it in:
`EYZFLOW_STREAM_ID`, `EYZFLOW_AD_TAG`, and `EYZFLOW_AUTOPLAY=1` to play at once.
The Recap section turns on recap with video and its sound, and sets how long
ago the viewer last watched and a season recap URL (`EYZFLOW_RECAP_VIDEO=1`,
`EYZFLOW_RECAP_SOUND=1`, `EYZFLOW_LAST_WATCHED_DAYS`); the log shows the
recap opening and closing. With a storefront and an episode's catalogue id
the player finds the series' episodes (`EYZFLOW_CATALOGUE_ID`,
`EYZFLOW_STOREFRONT_ID`, `EYZFLOW_AUTHORIZATION`); the log shows each
episode change.
For a device, put your Apple team in
`Example/Config/Team.xcconfig` (git-ignored): `DEVELOPMENT_TEAM = <team id>`.

## Develop

```sh
swift build
swift test
xcodebuild -scheme EYZFlowPlayer -destination 'generic/platform=iOS Simulator' build
xcodebuild -scheme EYZFlowPlayer -destination 'generic/platform=tvOS Simulator' build
```

The tvOS build needs the tvOS simulator runtime (Xcode → Settings →
Components). Without it, SwiftPM builds against the SDK directly:

```sh
swift build --sdk "$(xcrun --sdk appletvsimulator --show-sdk-path)" --triple arm64-apple-tvos16.0-simulator
```

## Licence

MIT, see `LICENSE`.
