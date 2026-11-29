import Foundation

// Recap with video (`recapVideo`): a slide plays its own moment of the film on
// the front photo instead of the still, from the main stream. The still shows
// first and the video fades in over it once the moment plays.

/// A slide's moment plays from `from` and stops at `until` (film seconds).
public struct RecapVideoMoment: Sendable, Hashable {
    public var from: Double
    public var until: Double

    public init(from: Double, until: Double) {
        self.from = from
        self.until = until
    }

    /// A moment ends this long before the viewer's position, so the recap
    /// never plays into what comes next.
    public static let marginSeconds: Double = 1
    /// The shortest moment worth playing; a shorter one keeps its still.
    public static let minSeconds: Double = 2

    /// The part of the film a slide plays: from its own moment for as long as
    /// the slide shows (and a second more, so it never runs dry before the
    /// next slide lands), never past the viewer's position. Nil keeps the
    /// still: a slide without its own `#t` (it would repeat the slide
    /// before), or one too close to where the viewer is.
    public static func `for`(_ slide: RecapSlide, slideSeconds: Double, viewerPosition: Double) -> RecapVideoMoment? {
        guard slide.ownMoment, slide.at.isFinite, slide.at >= 0 else { return nil }
        let until = min(slide.at + slideSeconds + 1, viewerPosition - marginSeconds)
        guard until - slide.at >= minSeconds else { return nil }
        return RecapVideoMoment(from: slide.at, until: until)
    }

    /// The part of an earlier episode a season recap's slide plays (EYF-542):
    /// its moment in that episode, for as long as the slide shows and a
    /// second more. The viewer's position does not limit it (another
    /// episode, already watched). Nil keeps the still: no episode named, or
    /// no moment of its own.
    public static func episode(_ slide: RecapSlide, slideSeconds: Double) -> (moment: RecapVideoMoment, stream: String)? {
        guard let stream = slide.stream, !stream.isEmpty,
              let moment = self.for(slide, slideSeconds: slideSeconds, viewerPosition: .infinity) else { return nil }
        return (moment, stream)
    }
}

public enum RecapVideo {
    /// The recap's video is about two thirds of the screen wide: 720p is
    /// plenty, and makes every seek lighter.
    public static let maxHeight = 720
    /// With sound on, the film plays this loud under the recap: atmosphere
    /// under the text, not the scene's dialogue up front.
    public static let soundVolume: Float = 0.3
    /// A moment's sound fades in over this long once it shows, and out over
    /// the same length at its end.
    public static let fadeSeconds: Double = 0.6
    /// Where the viewer's own sound choice is kept (`on` / `off`), the same
    /// key as the web and Flutter players.
    public static let soundDefaultsKey = "eyzflow-recap-sound"

    /// Whether this recap may play moments of the film: asked for, not with
    /// ads (the ad scheduler watches the playhead), and not with Reduce
    /// Motion. A season recap plays only when its slides name the episodes
    /// their moments are in (`episodeMoments`, EYF-542) and the device can
    /// play them on a second player (`secondPlayer`); otherwise it keeps its
    /// stills.
    public static func plays(
        asked: Bool,
        season: Bool,
        episodeMoments: Bool = false,
        secondPlayer: Bool = true,
        ads: Bool,
        reduceMotion: Bool
    ) -> Bool {
        if season, !(episodeMoments && secondPlayer) { return false }
        return asked && !ads && !reduceMotion
    }

    /// Whether a season recap's slides name the episodes their moments are in
    /// (`&s=` with `#t`), so they can be played.
    public static func hasEpisodeMoments(_ slides: [RecapSlide]) -> Bool {
        slides.contains { $0.ownMoment && $0.stream?.isEmpty == false }
    }

    /// A moment of another episode that shows no frame within this long
    /// keeps its still (no rights to that episode, a slow network).
    public static let episodeStartTimeout: Double = 5

    /// The volume a moment plays at, `time` seconds into it (`from` to
    /// `until`), with sound on: rising over the first `fadeSeconds` after it
    /// appeared (`shownAt`, nil while the still shows), falling over the last
    /// `fadeSeconds`. Silent before it shows.
    public static func volume(at time: Double, shownAt: Double?, until: Double) -> Float {
        guard let shownAt, time >= shownAt else { return 0 }
        let fadeIn = min(1, (time - shownAt) / fadeSeconds)
        let fadeOut = max(0, min(1, (until - time) / fadeSeconds))
        return soundVolume * Float(min(fadeIn, fadeOut))
    }

    /// Sound under the moments: the viewer's own choice on this device when
    /// they ever toggled it, else `defaultOn`.
    public static func sound(stored: String?, defaultOn: Bool) -> Bool {
        switch stored {
        case "on": true
        case "off": false
        default: defaultOn
        }
    }
}
