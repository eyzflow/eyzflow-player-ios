import Foundation

/// When the player offers a recap, and how. Wherever a recap is offered, a
/// Recap icon sits beside the player's other icon buttons (and shows and
/// hides with AVKit's controls). Right after a resume or at the start of an
/// episode, a Recap button also shows over the video for a short while,
/// shaped like the Skip intro button:
///
/// | Moment                                               | Icon         | Button over the video   |
/// | ---------------------------------------------------- | ------------ | ----------------------- |
/// | Film not started, or less than 5 minutes in          | no           | no                      |
/// | 5 minutes in, with at least 2 slides up to here      | yes          | no                      |
/// | Resuming there (first 20 s)                          | yes          | yes                     |
/// | Resuming after several days (first 20 s)             | yes          | yes, prominently        |
/// | Start of an episode with a season recap (first 5 min)| yes (season) | first 20 s, prominently |
/// | Film finished (ended, end screen)                    | no           | no                      |
/// | No recap for the stream                              | no           | no                      |
/// | An ad, casting, AirPlay, the app's overlay, a recap  | no           | no                      |
/// | A skip button showing                                | yes          | no                      |
public struct RecapOffer: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        /// The film's own recap: the story so far.
        case film
        /// The season recap: the episodes before.
        case season
    }

    public var kind: Kind
    /// The Recap button over the video shows too.
    public var button: Bool
    /// In the accent colour ("Catch up on the story", "Previously").
    public var prominent: Bool

    public init(kind: Kind, button: Bool, prominent: Bool) {
        self.kind = kind
        self.button = button
        self.prominent = prominent
    }

    /// Seconds into the film before its own recap is offered.
    public static let minPosition: Double = 5 * 60
    /// Slides up to the position a recap needs to be worth offering.
    public static let minSlides = 2
    /// For this many seconds after playback starts (a resume, an episode's
    /// start), the button over the video shows.
    public static let prominentSeconds: Double = 20
    /// Days since the viewer last watched from which a resume counts as
    /// "after a long break".
    public static let resumeBreakDays: Double = 3

    public struct Input: Sendable, Hashable {
        /// Seconds into the film.
        public var position: Double
        /// The film's own recap was found.
        public var hasRecap: Bool
        /// Its slides up to `position`.
        public var slidesSoFar: Int
        /// A season recap (the episodes before) was found.
        public var hasSeasonRecap: Bool
        /// Ended, or the end screen shows.
        public var finished: Bool
        /// Something else owns the screen: loading, an ad, casting, AirPlay,
        /// Picture in Picture, the app's overlay, an open recap.
        public var blocked: Bool
        /// A skip button shows over the video, where the Recap button would go.
        public var skipShowing: Bool
        /// Playback started away from the beginning (`progressSeconds`).
        public var resumed: Bool
        /// The viewer is resuming after `resumeBreakDays` or more.
        public var resumedAfterBreak: Bool
        /// Seconds played since playback started; nil before it starts.
        public var playedSinceStart: Double?

        public init(
            position: Double,
            hasRecap: Bool,
            slidesSoFar: Int,
            hasSeasonRecap: Bool,
            finished: Bool,
            blocked: Bool,
            skipShowing: Bool,
            resumed: Bool,
            resumedAfterBreak: Bool,
            playedSinceStart: Double?
        ) {
            self.position = position
            self.hasRecap = hasRecap
            self.slidesSoFar = slidesSoFar
            self.hasSeasonRecap = hasSeasonRecap
            self.finished = finished
            self.blocked = blocked
            self.skipShowing = skipShowing
            self.resumed = resumed
            self.resumedAfterBreak = resumedAfterBreak
            self.playedSinceStart = playedSinceStart
        }
    }

    /// Which recap is offered now, and whether with the button over the
    /// video. Nil: no recap is offered, not even as the icon.
    public static func at(_ input: Input) -> RecapOffer? {
        if input.blocked || input.finished { return nil }
        let early = input.playedSinceStart.map { $0 < prominentSeconds } ?? true
        let button = early && !input.skipShowing

        // The start of an episode: the season so far.
        if input.position < minPosition {
            guard input.hasSeasonRecap else { return nil }
            return RecapOffer(kind: .season, button: button, prominent: button)
        }

        guard input.hasRecap, input.slidesSoFar >= minSlides else { return nil }
        let resumeButton = button && input.resumed
        return RecapOffer(kind: .film, button: resumeButton, prominent: resumeButton && input.resumedAfterBreak)
    }

    /// Whether `lastWatchedAt` lies `resumeBreakDays` or more before `now`.
    /// False without a date.
    public static func isLongBreak(_ lastWatchedAt: Date?, now: Date) -> Bool {
        guard let lastWatchedAt else { return false }
        return now.timeIntervalSince(lastWatchedAt) >= resumeBreakDays * 24 * 60 * 60
    }
}

// MARK: - Labels

/// The recap's texts in one language (en, de, fr, nl; English otherwise).
public struct RecapLabels: Sendable, Hashable {
    public var recap: String
    /// The Recap button's accessibility hint.
    public var openRecap: String
    /// The Recap button when resuming after a long break.
    public var catchUp: String
    /// The Recap button for the season recap (the episodes before).
    public var previously: String
    public var previous: String
    public var next: String
    public var pause: String
    public var play: String
    public var close: String
    public var continueWatching: String
    public var soundOn: String
    public var soundOff: String

    private static let all: [String: RecapLabels] = [
        "en": RecapLabels(
            recap: "Recap", openRecap: "Recap: the story so far", catchUp: "Catch up on the story",
            previously: "Previously", previous: "Back", next: "Next", pause: "Pause", play: "Play",
            close: "Close recap", continueWatching: "Continue watching",
            soundOn: "Turn sound on", soundOff: "Turn sound off"
        ),
        "de": RecapLabels(
            recap: "Rückblick", openRecap: "Rückblick: was bisher geschah", catchUp: "Was bisher geschah",
            previously: "Bisher", previous: "Zurück", next: "Weiter", pause: "Anhalten", play: "Abspielen",
            close: "Rückblick schließen", continueWatching: "Weiterschauen",
            soundOn: "Ton einschalten", soundOff: "Ton ausschalten"
        ),
        "fr": RecapLabels(
            recap: "Résumé", openRecap: "Résumé : l’histoire jusqu’ici", catchUp: "L’histoire jusqu’ici",
            previously: "Précédemment", previous: "Retour", next: "Suivant", pause: "Pause", play: "Lecture",
            close: "Fermer le résumé", continueWatching: "Reprendre la lecture",
            soundOn: "Activer le son", soundOff: "Couper le son"
        ),
        "nl": RecapLabels(
            recap: "Samenvatting", openRecap: "Samenvatting: het verhaal tot nu toe",
            catchUp: "Het verhaal tot nu toe", previously: "Eerder", previous: "Terug", next: "Volgende",
            pause: "Pauzeren", play: "Afspelen", close: "Samenvatting sluiten", continueWatching: "Verder kijken",
            soundOn: "Geluid aanzetten", soundOff: "Geluid uitzetten"
        ),
    ]

    /// The texts for `language`, else the device's language, else English.
    public static func `for`(_ language: String?) -> RecapLabels {
        let tag = language ?? Locale.preferredLanguages.first ?? "en"
        return all[RecapLanguage.normalize(tag)] ?? all["en"]!
    }
}

// MARK: - Stepping through the slides

/// A slide shown earlier, still in the stack behind the current one: which
/// slide, and the step it was shown at.
public struct RecapStackedSlide: Sendable, Hashable {
    public var index: Int
    public var run: Int
}

/// Where the slideshow is. `run` goes up by one on every step, so each
/// showing of a slide has its own identity. `trail` holds the slides shown
/// before, the latest first, so they stay in the stack behind the new one.
/// `direction`: 1 forward, -1 back.
public struct RecapSlideState: Sendable, Hashable {
    public var index: Int = 0
    public var done = false
    public var run = 0
    public var direction = 1
    public var trail: [RecapStackedSlide] = []

    /// How many earlier slides the stack keeps: two fanned out behind the
    /// front one, and one fading away.
    public static let stackDepth = 3

    public init() {}

    /// To slide `to` (clamped to `0..<count`).
    public mutating func go(to: Int, count: Int) {
        let target = max(0, min(count - 1, to))
        trail = Array(([RecapStackedSlide(index: index, run: run)] + trail).prefix(Self.stackDepth))
        direction = target < index ? -1 : 1
        index = target
        run += 1
        done = false
    }

    /// Past the last slide: it stays, with "Continue watching" highlighted.
    public mutating func finish() {
        done = true
    }

    /// The next slide, or finished after the last.
    public mutating func forward(count: Int) {
        if index >= count - 1 { finish() } else { go(to: index + 1, count: count) }
    }
}
