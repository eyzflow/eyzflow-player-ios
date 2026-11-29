#if os(iOS) || os(tvOS)
import AVFoundation
import Combine
import EYZFlowPlayerCore
import UIKit

/// Where a recap's moments play: a player layer on the front photo, which
/// fades in over the still once the moment is on screen. The film's own
/// moments (`RecapVideoDriver`) and a season recap's episodes
/// (`EpisodeRecapVideoDriver`) both show through it.
@MainActor
class RecapVideoSurface: ObservableObject {
    /// The front photo's video: the player's picture, shown over the still.
    let layerView = PlayerLayerView()
    /// The moment plays: the video fades in over the still.
    @Published var showing = false
    /// The sound under the moments.
    @Published var sound: Bool

    /// The front photo's landing; the video appears only after it, on the
    /// photo at rest.
    static let landSeconds = 0.85

    init(sound: Bool) {
        self.sound = sound
        layerView.playerLayer.videoGravity = .resizeAspectFill
        layerView.isUserInteractionEnabled = false
    }

    /// Plays `slide`'s moment, if it has one: the still shows until the
    /// photo has landed and the moment plays.
    func show(_ slide: RecapSlide, seconds: Double) {}
    /// The slideshow paused, or finished: the moment holds still with it.
    func setPaused(_ value: Bool) {}
    /// The viewer's speaker button.
    func setSound(_ on: Bool) {}
    /// The recap closed.
    func end() {}
}

/// The recap's moments of the film, played on the film's own `AVPlayer` (the
/// main stream, FairPlay included) in a layer on the front photo, while the
/// playback holds every reporter (`EYZFlowPlayback.beginRecapHold`). One
/// moment at a time: `show` for each slide, `end` when the recap closes.
///
/// Not preloaded: AVPlayer buffers only around its own playhead and HLS
/// segments do not go through a cache the app can warm, so the next moment
/// would need a second player (a second FairPlay licence and a second stream
/// against the viewer's limits). Instead each moment seeks with half a
/// second of tolerance (the nearest keyframe, never past the viewer), the
/// picture is capped at 720p and the forward buffer kept short, so every
/// seek fetches little.
@MainActor
final class RecapVideoDriver: RecapVideoSurface {
    private let player: AVPlayer
    private let viewerPosition: Double
    private let saved: (volume: Float, muted: Bool)
    private let defaults: UserDefaults
    private var current: (moment: RecapVideoMoment, landsAt: Date, id: Int)?
    private var shownAt: Double?
    private var paused = false
    private var observer: Any?
    private var nextID = 0
    private var ended = false

    init(player: AVPlayer, viewerPosition: Double, defaultSound: Bool, defaults: UserDefaults = .standard) {
        self.player = player
        self.viewerPosition = viewerPosition
        self.defaults = defaults
        saved = (player.volume, player.isMuted)
        super.init(sound: RecapVideo.sound(stored: defaults.string(forKey: RecapVideo.soundDefaultsKey), defaultOn: defaultSound))
        player.isMuted = true
        player.volume = 0
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    /// Shows the player's picture in the front photo's layer. AVKit's player
    /// must have let go of it first: a player shows in one layer at a time.
    func attachLayer() {
        guard !ended else { return }
        layerView.playerLayer.player = player
    }

    override func show(_ slide: RecapSlide, seconds: Double) {
        guard !ended else { return }
        stopMoment()
        guard let moment = RecapVideoMoment.for(slide, slideSeconds: seconds, viewerPosition: viewerPosition) else { return }
        nextID += 1
        let id = nextID
        current = (moment, Date().addingTimeInterval(Self.landSeconds), id)
        let tolerance = CMTime(value: 1, timescale: 2)
        player.seek(
            to: CMTime(seconds: moment.from, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] finished in
            Task { @MainActor in
                guard let self, finished, self.current?.id == id, !self.paused, !self.ended else { return }
                self.player.play()
            }
        }
    }

    /// The slideshow paused, or finished: the moment holds still with it.
    override func setPaused(_ value: Bool) {
        paused = value
        guard let current, !ended else { return }
        if value {
            player.pause()
        } else if player.currentTime().seconds < current.moment.until {
            player.play()
        }
    }

    /// The viewer's speaker button: remembered on the device, and it wins
    /// over the player's default from then on.
    override func setSound(_ on: Bool) {
        sound = on
        defaults.set(on ? "on" : "off", forKey: RecapVideo.soundDefaultsKey)
        tick(player.currentTime().seconds)
    }

    /// Stops the moment on screen (a step to another slide).
    func stopMoment() {
        current = nil
        shownAt = nil
        if showing { showing = false }
        guard !ended else { return }
        player.pause()
        player.volume = 0
        player.isMuted = true
    }

    /// The recap closed: the player's sound back as it was and the layer
    /// let go, so AVKit's player can take the picture again.
    override func end() {
        guard !ended else { return }
        stopMoment()
        ended = true
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        layerView.playerLayer.player = nil
        player.volume = saved.volume
        player.isMuted = saved.muted
    }

    private func tick(_ time: Double) {
        guard let current, !ended, time.isFinite else { return }
        // Shown once it plays at the moment, after the landing: the frame on
        // screen is the moment's, not the one before the seek.
        if shownAt == nil, player.timeControlStatus == .playing,
           time >= current.moment.from - 0.5, time < current.moment.until, Date() >= current.landsAt {
            shownAt = time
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
