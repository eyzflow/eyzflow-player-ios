import Foundation

/// What a playback plays: the whole stream, or only its highlight (the most
/// catchy part, marked in the dashboard's Stream → Signals), e.g. as a muted
/// preview. A stream without a highlight plays in full either way. The same
/// as the web player's `playback` (0.21.0).
public enum PlaybackMode: String, Sendable, Hashable, CaseIterable {
    case full
    case highlight
}

/// Further than this before the highlight's start counts as outside it.
public let highlightStartSlack: Duration = .milliseconds(500)

/// The stream's highlight among `signals`, if it marks one (the backend
/// writes at most one).
public func streamHighlight(in signals: [StreamSignal]) -> StreamSignal? {
    signals.first { $0.type == .highlight }
}

/// What playback should do at a position while only the highlight plays.
public enum HighlightStep: Sendable, Hashable {
    /// Inside the highlight: play on.
    case play
    /// More than `highlightStartSlack` before its start: go to the start.
    case toStart
    /// Within `signalEndSlack` of its end, or past it: the highlight ended.
    case end
}

/// What playback should do at `position` while only `highlight` plays.
public func highlightStep(_ highlight: StreamSignal, at position: Duration) -> HighlightStep {
    if position < highlight.start - highlightStartSlack { return .toStart }
    if position >= highlight.end - signalEndSlack { return .end }
    return .play
}

/// Where a highlight-only playback starts: `requested` (the app's start
/// position) when it is inside the highlight, otherwise the highlight's
/// start.
public func highlightStartPosition(_ highlight: StreamSignal, requested: Duration?) -> Duration {
    guard let requested, requested > .zero, highlightStep(highlight, at: requested) == .play else {
        return highlight.start
    }
    return max(requested, highlight.start)
}

/// A seek bar's view of the highlight: positions from its start, its length
/// as the duration, both clamped to 0…length.
public struct HighlightView: Sendable, Hashable {
    public var position: Duration
    public var duration: Duration
    public var buffered: Duration

    public init(position: Duration, duration: Duration, buffered: Duration) {
        self.position = position
        self.duration = duration
        self.buffered = buffered
    }
}

/// The view of `highlight` on a seek bar, from the stream's `position` and
/// `buffered` end. For an app that draws its own controls.
public func highlightView(_ highlight: StreamSignal, position: Duration, buffered: Duration = .zero) -> HighlightView {
    let length = max(.zero, highlight.end - highlight.start)
    func clamp(_ time: Duration) -> Duration { min(length, max(.zero, time - highlight.start)) }
    return HighlightView(position: clamp(position), duration: length, buffered: clamp(buffered))
}

/// A position on the highlight's seek bar (0…its length) as a position in
/// the stream.
public func highlightToStream(_ highlight: StreamSignal, _ position: Duration) -> Duration {
    let length = max(.zero, highlight.end - highlight.start)
    return highlight.start + min(length, max(.zero, position))
}

/// Where a viewer's scrub lands while only the highlight plays: inside it.
/// Apple TV's AVKit asks for this (`timeToSeekAfterUserNavigatedFrom`).
public func highlightScrubTarget(_ highlight: StreamSignal, _ target: Duration) -> Duration {
    min(max(target, highlight.start), highlight.end)
}

/// The parts of a stream of `duration` outside `highlight`, in order: before
/// it and after it, each left out when empty. Apple TV's AVKit collapses
/// them to a dot on its timeline (`interstitialTimeRanges`).
public func highlightOutsideRanges(_ highlight: StreamSignal, duration: Duration?) -> [Range<Duration>] {
    var ranges: [Range<Duration>] = []
    if highlight.start > .zero { ranges.append(.zero..<highlight.start) }
    if let duration, duration > highlight.end { ranges.append(highlight.end..<duration) }
    return ranges
}

/// Keeps a highlight-only playback inside the highlight: the decisions,
/// without the player. The host feeds it what the player does and carries
/// out the action it answers.
public struct HighlightKeeper: Sendable {
    /// What the host does next.
    public enum Action: Sendable, Hashable {
        case none
        /// Seek to the highlight's start, keeping the play state.
        case seekToStart
        /// Seek to the highlight's start and play (looping).
        case restart
        /// Pause at the end; `notify`: tell the app (`onHighlightEnd`), once
        /// per run through the highlight.
        case pause(notify: Bool)
    }

    public let highlight: StreamSignal
    /// Start the highlight again at its end instead of pausing.
    public var loops: Bool
    /// The end was reported, until playback starts again.
    public private(set) var endReported = false
    /// Whether the last report said playing: a change to playing is Play.
    public private(set) var wasPlaying = false

    public init(highlight: StreamSignal, loops: Bool) {
        self.highlight = highlight
        self.loops = loops
    }

    /// A position report, with whether the player plays. Only while
    /// playing: a paused viewer may scrub anywhere. The first report that
    /// plays after one that didn't is Play (`willPlay(at:)`), wherever it
    /// comes from, so Play at the end starts the highlight over instead of
    /// pausing at the end again.
    public mutating func position(_ position: Duration, playing: Bool) -> Action {
        guard playing else {
            wasPlaying = false
            return .none
        }
        if !wasPlaying { return willPlay(at: position) }
        switch highlightStep(highlight, at: position) {
        case .play: return .none
        case .toStart: return .seekToStart
        case .end: return reachedEnd()
        }
    }

    /// Playback reached the highlight's end (a boundary, a tick past it, or
    /// the end of the stream itself).
    public mutating func reachedEnd() -> Action {
        if loops {
            wasPlaying = true
            return .restart
        }
        wasPlaying = false
        defer { endReported = true }
        return .pause(notify: !endReported)
    }

    /// Playback is about to play (or started) at `position`: outside the
    /// highlight (at its end, say) it starts over.
    public mutating func willPlay(at position: Duration) -> Action {
        endReported = false
        wasPlaying = true
        return highlightStep(highlight, at: position) == .play ? .none : .seekToStart
    }
}

/// The text of the button that turns a muted highlight's sound on (Apple
/// TV), in `language` (en, de, fr, nl; English otherwise), by default the
/// device's.
public func highlightSoundOnLabel(_ language: String? = nil) -> String {
    let tag = language ?? Locale.preferredLanguages.first ?? "en"
    let code = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? "en"
    switch code {
    case "de": return "Ton an"
    case "fr": return "Activer le son"
    case "nl": return "Geluid aan"
    default: return "Sound on"
    }
}
