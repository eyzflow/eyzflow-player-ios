# Changelog

## 0.13.0

- Highlight only (EYF-1107), as in the web player 0.21.0: `playback:
  .highlight` in `EYZFlowPlayerOptions` plays only the stream's highlight,
  the most catchy part marked in Stream → Signals, e.g. as a muted preview.
  It starts there (autoplay waits until the player is at it), muted unless
  `highlightMuted` is false, and at its end playback pauses
  (`onHighlightEnd`, once) or starts it again with the config's
  `features.loop`; Play outside it starts it over. No ads, skip buttons,
  recap, end screen, overlay, Cast, watch progress or watched seconds. A
  stream without a highlight plays like any other; only highlight playback
  waits for the playlist's markers. On Apple TV, AVKit's timeline collapses
  the film outside the highlight (`interstitialTimeRanges`) and scrubs land
  inside it, and a "Sound on" contextual button unmutes it; on iPhone and
  iPad AVKit's scrubber still shows the whole film and the player keeps
  playback inside the highlight. `highlightView` / `highlightToStream` serve
  an app's own seek bar.
  `EYZFlowPlayerViewController.setPlayback(_:)` switches a running player
  by loading the stream again. New: `PlaybackMode`,
  `EYZFlowPlayerOptions.playback`, `highlightMuted`, `onHighlightEnd`,
  `EYZFlowPlayback.highlight`, `HLSMarkers.highlight`, `streamHighlight(in:)`,
  `HighlightStep`, `highlightStep(_:at:)`, `highlightStartPosition`,
  `HighlightView`, `highlightView`, `highlightToStream`, `HighlightKeeper`,
  `highlightStartSlack`, `highlightScrubTarget`, `highlightOutsideRanges`,
  `highlightSoundOnLabel`, `StreamSignalType.isSkippable`,
  `PlaybackCoordinator.stopUsageReports()`, `UsageReporter.cancel()`.
- `StreamSignalType` now includes `.highlight`. Apps with an exhaustive
  `switch` over it need a case (`onSignal` and the signal events never
  report it, and its `skipLabel` is empty).

## 0.12.0

- Starting quality (EYF-1003), as in the web player 0.20.0: `startBitrate` in
  `EYZFlowPlayerOptions`, or `startBitrate` in the player config, starts
  playback on the highest quality at or below it, so background and short
  videos can start at the top quality instead of opening blurry. Quality
  still adapts after the start. AVPlayer only starts on the master
  playlist's first quality, so the player moves the one to start on to the
  top and serves that playlist itself. New: `HLSStartVariant`,
  `hlsStartVariant(master:url:startBitrate:)`, `loadHLSStartVariant`,
  `validStartBitrate`, `imaAdBitrateKbps`, `PlayerConfig.startBitrate`,
  `PlayerConfigOverride.startBitrate`. Ads start at the same quality: IMA
  picks the ad's media file at or below `startBitrate`, and a season recap's
  episode moments start at it within 720p (`hlsStartVariant(maxHeight:)`).
- `keepStartQuality` in `EYZFlowPlayerOptions` (off by default): with
  `startBitrate`, the served playlist leaves out the qualities below half of
  the start one, so AVPlayer cannot fall back to the lowest before its first
  frame, which it does on all but fast connections. A stall, or 3 seconds of
  waiting for data, switches to the full playlist at the same position. Also
  read from the player config (`PlayerConfig.keepStartQuality`,
  `PlayerConfigOverride.keepStartQuality`); the options' value wins. New:
  `hlsStartVariant(floor:)`, `startQualityFloor`, `startFloorPatience`.

## 0.11.0

- Errors (EYF-954), as in the Flutter player 0.13.0: set
  `onEYZFlowPlayerError` to receive the errors the player handles on its own,
  with what it was doing: `licence check failed`, `playback session failed`,
  `device id unavailable` and `playback failed` (AVFoundation or FairPlay).
  The error is raw, so the host must redact it. New:
  `EYZFlowPlayerErrorHandler`, `EYZFlowPlaybackFailure`.

## 0.10.0

- Episodes (EYF-557), as in the web player 0.14.0: on an episode, a Next
  episode button and an Episodes button beside the Recap and Cast buttons, and an Episodes panel
  over the right of the player with the seasons as tabs, each episode's
  picture, number, length, progress and story, the one playing marked.
  The end screen's "Up next" is the next episode when the app passes none.
  The player finds the episodes from the episode's catalogue id and
  `storefrontID` (content API), or takes `episodes: .list(…)`;
  `episodes: .off` turns them off. A picked episode plays in place from the
  viewer's saved position, with its own offer, watch progress, recap and
  season recap, after `onEpisodeChange`, which can prevent it. **An app
  with its own next-episode controls gets the player's as well unless it
  passes `episodes: .off`.**
- Apple TV: Next episode and Episodes in AVKit's transport bar; the
  Episodes panel follows the Siri Remote (focus on the episode playing,
  Select plays, Menu closes).
- Season recaps play their episodes' moments (EYF-542): with recap video on,
  a "Previously" slide that names its episode (`&s=`) plays that episode's
  moment on a second, muted player (720p, the episode's own FairPlay
  licence, no session, analytics, watch progress or royalties); a slide
  whose episode does not play within 5 seconds keeps its still. Apple TV
  keeps the stills for season recaps (a second FairPlay player there could
  not be tried).
- New: `EYZFlowEpisode`, `EYZFlowEpisodeSource`, `EpisodeChange`,
  `EYZFlowPlayerOptions.switched(to:seriesTitle:)`,
  `SeriesEpisodesLoader`, `Episodes`, `RecapSlide.stream`,
  `RecapVideo.hasEpisodeMoments`; `RecapVideo.plays` takes
  `episodeMoments` and `secondPlayer`.

## 0.9.0

- `preferredAudioLanguage` and `preferredSubtitleLanguage` now pick the
  film's starting audio and subtitles when the stream has them (EYF-539), as
  in the web player; `de`, `de-DE`, `deu` and `ger` all match. Before, they
  only chose the recap's language. Tracks handed back from Cast still win.
- Recap video moments play in `preferredAudioLanguage`; the viewer's own
  audio comes back when the recap closes, with no audio-track event.

## 0.8.0

- Recap (EYF-538), as in the web player 0.13.0: "the story so far" as a
  photo-stack slideshow from the stream's `recaps/index.json`, in the app's
  subtitle or audio language or the device's. Only slides the viewer has
  passed, at most 12 (the last 15 minutes and the earlier ones that matter
  most). A Recap icon beside the Cast button from 5 minutes in, and a Recap
  button over the video for 20 seconds after a resume ("Catch up" after 3
  or more days, `lastWatchedAt`) or at an episode's start with a
  `seasonRecap` ("Previously"). The film pauses while it shows and
  plays on when it closes. iPhone, iPad and Apple TV.
- Apple TV: a Recap item in the transport bar and the button over the video
  as AVKit's contextual button. In the slideshow the Siri Remote steps with
  left and right, pauses with Select or Play/Pause, closes with Menu, and
  Down reaches the button row.
- Recap with video (`recapVideo`, `features.recapVideo`, off by default):
  each slide plays its moment of the film on the front photo from the main
  stream, capped at 720p, while events, beats, royalty seconds, watch
  progress, signals and ads are held. Sound (`recapSound`,
  `features.recapSound`, off by default) at 30% with fades and a speaker
  toggle the device remembers.
- New options: `recap`, `seasonRecap`, `recapVideo`, `recapSound`,
  `preferredSubtitleLanguage`, `preferredAudioLanguage`, `lastWatchedAt`,
  `openRecapOnStart`, `onRecapOpen`, `onRecapClose`. New config fields `features.recap`,
  `recapVideo`, `recapSound`. `RecapLoader` (with `offerBeforePlay`) for an
  app's own Recap button before playback.

## 0.7.1

- The Cast button (EYF-494) shows the Google Cast icon instead of a TV
  symbol, in a round button like AVKit's own (glass on iOS 26). On iOS 26
  it sits one row below AVKit's top bar, in line with the volume control,
  in iPhone portrait and landscape and on iPad; it was stuck to the bottom
  of the volume control in landscape. iPhone portrait on earlier iOS uses
  the same place; landscape and iPad there keep the earlier one.

## 0.7.0

- Watch history (EYF-493): a film saves its watch progress to the EYZFlow
  watch history by itself, `PUT /v1/content/storefront/{storefrontID}/watch-history`,
  when `drmAuthorization` and `storefrontID` are set. Apps no longer need a
  `WatchProgressStore` of their own; one passed as `watchProgressStore`
  replaces the default. `EYZFlowPlayerOptions.saveWatchProgress: false`
  saves nothing. Without the viewer's credentials, and for trailers, nothing
  is sent. **An app that already saves watch progress to the EYZFlow API
  itself saves each position twice from this version on, unless it passes
  `saveWatchProgress: false` or keeps its own store.**
- A film counts as completed from 95 % of its duration on, or from the player
  config's new `watchProgress.completedPercent` (clamped to 50–100; 100
  means only the end). `PlayerWatchProgressConfig`, also inline through
  `PlayerConfigOverride.watchProgress`.
- A resumed film saves nothing until playback reaches the resume point or
  the viewer seeks, so a resume no longer overwrites the viewer's place
  with 0. A film's first save is never 0 s, not completed. Positions are
  saved in whole seconds, and a repeat of the last save is skipped. These
  rules, and the completed share, apply to an app's own store too: it now
  gets `completed: true` from 95 % on, not only at the end.
- A film picked on the end screen saves nothing to the EYZFlow watch history
  (an app's own store still gets it).
- New public API: `EYZFlowWatchHistoryStore`, `resolveWatchProgressStore(…)`,
  `watchProgressCompletedPercent(_:)`, `PlayerConfig.watchProgress` and
  `watchProgressCompletedPercent`; on `WatchProgressRecorder`:
  `startPosition:`, `completedPercent`, `reload(from:)`, `seeked(to:duration:)`
  and a `duration:` on `report` and `checkpoint`.

## 0.6.0

- Chromecast tracks and progress (EYF-483): casting starts the TV with the
  phone's audio and subtitle languages (and subtitles off), sent once the TV
  plays. The casting screen has an Audio and Subtitles menu that switches
  tracks on the TV, and changes made with the TV's remote menu show on the
  phone. Stopping resumes on the phone at the TV's position with the TV's
  languages. The cast clock and watch progress move between the receiver's
  reports and hold while it buffers or seeks. A revoked playback session stops
  the TV. The Cast button shows and fades with AVKit's native controls.

## 0.5.1

- Playback sessions (EYF-466): the heartbeat and the close no longer send
  `Content-Type: application/json` without a body. The API refused them (400),
  so sessions went stale and a closed player kept counting against the plan's
  stream limit.

## 0.5.0

- Royalty usage (EYF-231): with `EYZFlowPlayerOptions.offerID`,
  `drmAuthorization` and `storefrontID`, a film reports the seconds the viewer
  watched to `playback-events` for licensor royalties: every 30 s while
  playing, on a pause, at the end, when the app goes to the background and
  when the player closes. Ads, pauses, seeks and stalls don't count, and it
  works with or without a player key. `PlaybackCoordinatorConfig` takes
  `offerID` and `catalogueID`; `UsageReporter` and `HTTPUsageSender` are
  public for apps with their own player.

## 0.4.0

- Skip intro, recap and credits (EYF-215). The signals marked on a stream
  (Stream → Signals) are read from its HLS playlist. While playback is in
  one, a "Skip intro", "Skip recap" or "Skip credits" button shows over the
  player on iPhone and iPad, and AVKit's own skip button on Apple TV. A skip
  lands at the signal's end, never before it. `features.skipButtons: false`
  hides it. The iPhone and iPad button takes the config's theme. Text in en,
  de, fr and nl.
- `skipButtonTypes` (EYF-223): the skip button per signal type, from the
  player config or inline. By default intro, recap and opening credits; no
  "Skip credits" over the closing credits unless `closingCredits: true`.
- New `PlaybackEvent` cases `signalStarted` and `signalEnded`, and
  `EYZFlowPlayerOptions.onSignal`, for offering the next episode at the
  closing credits. An exhaustive `switch` over `PlaybackEvent` needs the two
  new cases. `EYZFlowPlayback.skipSignal()`, `activeSignal` and `config`.
- The stream's playlist is read once per playback for its markers even
  without ads (`loadHLSMarkers`; `loadHLSAdBreaks` reads it too).
- End screen (EYF-224): `EYZFlowPlayerOptions.endScreen` with the app's
  films (`EndScreenItem`) and a next stream. Over the closing credits (the
  video in a corner), in the last 20 s of a stream without them, and after
  the end: "Up next" with a countdown, a row of films, "Back to credits".
  A pick plays in place with its own key check, session and FairPlay;
  `onSelect` hears it first and can `preventDefault()`. Remote config:
  `features.endScreen` and `endScreen` (`autoplaySeconds`, `showAt`,
  `shrinkVideo`, `secondsBeforeEnd`). Apple TV: Play has the focus, Menu
  goes back. `EYZFlowPlayerViewController.playback` changes after a pick.
- `EYZFlowPlayerOptions.overlay`: the app's own view controller over the
  player at a signal or after the end, with skip, seek, play, pause and
  dismiss. `EYZFlowPlayback.endScreenPhase`, `onEndScreenChange`,
  `isAtEnd`, `seek(to:)`, `play()`, `pause()`.
- `PlaybackSeeked` is reported again, once per seek, with where it started
  and where it landed: for AVKit's controls, scrubbing and `player.seek`, also
  while paused. AVPlayer's time observer fires on a jump before the jump
  notification, so the seek measured 0 s and was dropped. A mid-roll seeked
  over is no longer counted as passed (EYF-217).

## 0.3.0

- Ads on Apple TV, through Google's IMA SDK for tvOS (new dependency,
  `GoogleInteractiveMediaAdsTvOS`, tvOS only), with the same rules as on
  iPhone: the stream's markers, the viewer's plan and targeting, the
  countdown, no ads on AirPlay. During a break the transport bar is off and
  scrubbing locked; a skippable ad's skip button takes the focus;
  Play/Pause pauses the ad, Menu leaves the player.
- IMA's ad display container is created without companion slots on both
  platforms: the tvOS framework lacks `IMACompanionAdSlot`, and an app using
  that initializer failed to link.

## 0.2.0

- Ads on iPhone and iPad through Google IMA, when the player config has
  `features.ads` on and an `ads.adTagUrl` (from `configID`, or the new
  `config` option); otherwise no ad request at all. Apple TV plays no ads.
- Ad breaks at the stream's SCTE-35 markers (Stream → Signals → Ad break),
  read from its HLS playlist: a marker at the start is a pre-roll, the others
  mid-rolls when playback reaches them, each once, none when passed by
  seeking; markers win over a VMAP's own schedule. Streams without markers
  follow the tag (VAST pre-roll, or a VMAP's pre-, mid- and post-rolls).
- Ads follow the viewer's plan: the playback session's `ads` and
  `ad_targeting` (`PlaybackCoordinator.planAds` / `adTargeting`). `ads: false`
  makes no ad request at all (no pre-roll, no mid-rolls), whatever the
  config says; `true` or no answer (an older backend, no session) leaves it
  to the config. The targeting goes into the tag's `cust_params`, the tag's
  own values winning (`adTagForPlayback(configTag:planAds:targeting:)`,
  `adTagWithTargeting(_:_:)`). Clear streams (trailers) now open a playback
  session too when there is a `storefrontID` and `drmAuthorization`, so the
  plan's stream limits count them.
- AVKit's controls and the Cast button are off during an ad; no ads on
  AirPlay; casting hands back without repeating played breaks.
- `PlaybackEvent.adBreakStarted` and `.adBreakEnded` (new cases: a `switch`
  over `PlaybackEvent` needs them); analytics leave ad time out of played,
  paused and startup time (`BeatCollector.beginAd()` / `endAd()`).
- New dependency: Google's `GoogleInteractiveMediaAds` (iOS only).
- A countdown before each mid-roll, "Ad in 5" … "Ad in 1" (en, de, fr, nl),
  when ads play for the viewer: at the markers, or a VMAP's mid-roll cue
  points on streams without them. `features.adCountdown: false` turns it off
  (missing is on); `EYZFlowPlayback.showsAdCountdown` changes it while
  playing.
- The countdown's length from the config's `ads.countdownSeconds` (1–30,
  rounded and clamped; 5 when missing); `EYZFlowPlayback.adCountdownLength`
  changes it while playing.

## 0.1.0

First release.

- `EYZFlowPlayer.present(_:from:)` and `EYZFlowPlayerViewController`: EYZFlow
  streams full screen in AVKit's player on iPhone, iPad and Apple TV, with
  FairPlay, AirPlay, Picture in Picture, resume, and the limit and key error
  screens. `EYZFlowPlayback` is the same without UI.
- Chromecast on iPhone and iPad to the EYZFlow Cast receiver, with no Google
  Cast SDK: a Cast button, a casting screen, and the hand-over at the current
  position in both directions.
- The EYZFlow rules, the same as the web player and the Flutter package
  `eyzflow_player`: the player key check, playback sessions for stream and
  device limits, playback quality analytics, and watch progress for films
  (`WatchProgressStore`).
- `Example/`: a loader app for iPhone, iPad and Apple TV.
