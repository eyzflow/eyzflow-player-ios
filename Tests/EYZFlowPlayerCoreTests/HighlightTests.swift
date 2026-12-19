import Foundation
import Testing
@testable import EYZFlowPlayerCore

/// A media playlist with a highlight, as the backend writes it: the highlight
/// overlaps the intro.
private let playlist = """
#EXTM3U
#EXT-X-VERSION:6
#EXT-X-TARGETDURATION:6
#EXT-X-PLAYLIST-TYPE:VOD
#EXT-X-PROGRAM-DATE-TIME:1970-01-01T00:00:00.000Z
#EXT-X-DATERANGE:ID="eyz-intro",CLASS="com.eyzflow.signal",START-DATE="1970-01-01T00:00:15.000Z",DURATION=15.000,X-EYZ-TYPE="intro"
#EXT-X-DATERANGE:ID="eyz-highlight",CLASS="com.eyzflow.signal",START-DATE="1970-01-01T00:00:20.000Z",DURATION=75.000,X-EYZ-TYPE="highlight"
#EXT-X-DATERANGE:ID="eyz-closing-credits",CLASS="com.eyzflow.signal",START-DATE="1970-01-01T00:05:00.000Z",DURATION=60.000,X-EYZ-TYPE="closing_credits"
#EXTINF:6.000,
seg-0.ts
#EXT-X-ENDLIST
"""

private let highlight = StreamSignal(id: "eyz-highlight", type: .highlight, start: .seconds(20), end: .seconds(95))
private let master = URL(string: "https://stream.eyzflow.com/film/master.m3u8")!

@Suite("Highlight signal")
@MainActor
struct HighlightSignalTests {
    @Test("reads the highlight DATERANGE beside the other signals")
    func parses() {
        let signals = parseHLSSignals(playlist)
        #expect(signals.map(\.type) == [.intro, .highlight, .closingCredits])
        #expect(streamHighlight(in: signals) == highlight)
        #expect(HLSMarkers(signals: signals).highlight == highlight)
        #expect(HLSMarkers(signals: parseHLSSignals(playlist.replacingOccurrences(of: "highlight", with: "teaser"))).highlight == nil)
    }

    @Test("is never the signal playback is in, also where it overlaps the intro")
    func neverActive() {
        let signals = parseHLSSignals(playlist)
        #expect(signal(at: .seconds(18), in: signals)?.type == .intro)
        #expect(signal(at: .seconds(25), in: signals)?.type == .intro)
        #expect(signal(at: .seconds(31), in: signals) == nil)
        #expect(signal(at: .seconds(60), in: signals) == nil)
        #expect(signal(at: .seconds(60), in: [highlight]) == nil)
    }

    @Test("the tracker never enters it: no onSignal, no events")
    func trackerSkipsIt() {
        let log = Ref<[String]>([])
        let tracker = SignalTracker()
        tracker.onStarted = { log.value.append("start \($0.id)") }
        tracker.onEnded = { log.value.append("end \($0.id)") }
        tracker.signals = parseHLSSignals(playlist)
        for position: Duration? in [.seconds(10), .seconds(22), .seconds(40), .seconds(90), nil] {
            tracker.report(position)
        }
        #expect(log.value == ["start eyz-intro", "end eyz-intro"])
    }

    @Test("gets no skip button and no label")
    func noSkip() {
        #expect(!StreamSignalType.highlight.isSkippable)
        #expect(StreamSignalType.allCases.filter(\.isSkippable) == [.intro, .recap, .openingCredits, .closingCredits])
        #expect(!PlayerConfig.defaults.showsSkipButton(for: .highlight))
        #expect(!PlayerSkipButtonTypes(intro: true, recap: true, openingCredits: true, closingCredits: true).allows(.highlight))
        #expect(highlight.skipLabel(language: "en") == "")
        #expect(highlight.skipLabel(language: "de") == "")
    }

    @Test("the markers bring it with the ad breaks")
    func loads() async {
        let http = FakeHTTPClient { _ in FakeResponse(200, playlist) }
        let markers = await loadHLSMarkers(http: http, master: master)
        #expect(markers.highlight == highlight)
    }
}

@Suite("Highlight only")
struct HighlightTests {
    @Test("step: play inside, to the start before it, end near or past its end")
    func steps() {
        #expect(highlightStep(highlight, at: .zero) == .toStart)
        #expect(highlightStep(highlight, at: .milliseconds(19_400)) == .toStart)
        #expect(highlightStep(highlight, at: .milliseconds(19_500)) == .play)
        #expect(highlightStep(highlight, at: .seconds(20)) == .play)
        #expect(highlightStep(highlight, at: .milliseconds(94_700)) == .play)
        #expect(highlightStep(highlight, at: .milliseconds(94_750)) == .end)
        #expect(highlightStep(highlight, at: .seconds(95)) == .end)
        #expect(highlightStep(highlight, at: .seconds(400)) == .end)
    }

    @Test("starts at the highlight unless the app's start is inside it")
    func start() {
        #expect(highlightStartPosition(highlight, requested: nil) == .seconds(20))
        #expect(highlightStartPosition(highlight, requested: .zero) == .seconds(20))
        #expect(highlightStartPosition(highlight, requested: .seconds(5)) == .seconds(20))
        #expect(highlightStartPosition(highlight, requested: .seconds(40)) == .seconds(40))
        #expect(highlightStartPosition(highlight, requested: .milliseconds(19_800)) == .seconds(20))
        #expect(highlightStartPosition(highlight, requested: .seconds(95)) == .seconds(20))
        #expect(highlightStartPosition(highlight, requested: .seconds(600)) == .seconds(20))
    }

    @Test("the seek bar covers only the highlight, clamped")
    func view() {
        #expect(highlightView(highlight, position: .seconds(50), buffered: .seconds(70))
            == HighlightView(position: .seconds(30), duration: .seconds(75), buffered: .seconds(50)))
        #expect(highlightView(highlight, position: .seconds(3), buffered: .seconds(200))
            == HighlightView(position: .zero, duration: .seconds(75), buffered: .seconds(75)))
        #expect(highlightView(highlight, position: .seconds(95)).position == .seconds(75))
    }

    @Test("a position on the bar maps back into the stream, clamped")
    func toStream() {
        #expect(highlightToStream(highlight, .zero) == .seconds(20))
        #expect(highlightToStream(highlight, .seconds(30)) == .seconds(50))
        #expect(highlightToStream(highlight, .seconds(-5)) == .seconds(20))
        #expect(highlightToStream(highlight, .seconds(500)) == .seconds(95))
    }

    @Test("a scrub lands inside the highlight")
    func scrub() {
        #expect(highlightScrubTarget(highlight, .seconds(3)) == .seconds(20))
        #expect(highlightScrubTarget(highlight, .seconds(50)) == .seconds(50))
        #expect(highlightScrubTarget(highlight, .seconds(300)) == .seconds(95))
    }

    @Test("the film outside the highlight, for Apple TV's timeline")
    func outside() {
        #expect(highlightOutsideRanges(highlight, duration: .seconds(600)) == [Duration.zero ..< Duration.seconds(20), Duration.seconds(95) ..< Duration.seconds(600)])
        #expect(highlightOutsideRanges(highlight, duration: nil) == [Duration.zero ..< Duration.seconds(20)])
        let opening = StreamSignal(id: "h", type: .highlight, start: .zero, end: .seconds(60))
        #expect(highlightOutsideRanges(opening, duration: .seconds(60)).isEmpty)
    }

    @Test("the sound button's text in the viewer's language")
    func soundLabel() {
        #expect(highlightSoundOnLabel("en-US") == "Sound on")
        #expect(highlightSoundOnLabel("de") == "Ton an")
        #expect(highlightSoundOnLabel("fr_BE") == "Activer le son")
        #expect(highlightSoundOnLabel("nl") == "Geluid aan")
        #expect(highlightSoundOnLabel("ja") == "Sound on")
    }

    @Test("the mode's raw values are the web player's")
    func modes() {
        #expect(PlaybackMode.allCases.map(\.rawValue) == ["full", "highlight"])
    }
}

@Suite("Highlight keeper")
struct HighlightKeeperTests {
    @Test("at the end: pauses and tells the app once, until Play starts it over")
    func endsOnce() {
        var keeper = HighlightKeeper(highlight: highlight, loops: false)
        #expect(keeper.position(.seconds(50), playing: true) == .none)
        #expect(keeper.position(.milliseconds(94_800), playing: true) == .pause(notify: true))
        #expect(keeper.reachedEnd() == .pause(notify: false))
        #expect(keeper.position(.seconds(95), playing: false) == .none)
        // Play at the end starts it over, and the next end is told again.
        #expect(keeper.willPlay(at: .milliseconds(94_800)) == .seekToStart)
        #expect(!keeper.endReported)
        #expect(keeper.position(.seconds(21), playing: true) == .none)
        #expect(keeper.reachedEnd() == .pause(notify: true))
    }

    @Test("looping starts the highlight again instead")
    func loops() {
        var keeper = HighlightKeeper(highlight: highlight, loops: true)
        #expect(keeper.position(.seconds(90), playing: true) == .none)
        #expect(keeper.position(.seconds(95), playing: true) == .restart)
        #expect(keeper.reachedEnd() == .restart)
        #expect(!keeper.endReported)
        #expect(keeper.position(.seconds(20), playing: true) == .none)
    }

    @Test("playing before the highlight goes back to its start")
    func before() {
        var keeper = HighlightKeeper(highlight: highlight, loops: false)
        #expect(keeper.position(.seconds(3), playing: true) == .seekToStart)
        #expect(keeper.willPlay(at: .zero) == .seekToStart)
        #expect(keeper.willPlay(at: .seconds(30)) == .none)
    }

    @Test("Play at the end starts it over, even when the end is seen before the play")
    func playAtEndFromPosition() {
        var keeper = HighlightKeeper(highlight: highlight, loops: false)
        #expect(keeper.position(.seconds(21), playing: true) == .none)
        #expect(keeper.position(.milliseconds(94_800), playing: true) == .pause(notify: true))
        // The pause is seen, then Play: a playing report at the end, no willPlay call.
        #expect(keeper.position(.milliseconds(94_800), playing: false) == .none)
        #expect(keeper.position(.milliseconds(94_800), playing: true) == .seekToStart)
        #expect(!keeper.endReported)
        // Even without the paused report in between.
        #expect(keeper.position(.seconds(30), playing: true) == .none)
        #expect(keeper.reachedEnd() == .pause(notify: true))
        #expect(keeper.position(.milliseconds(94_800), playing: true) == .seekToStart)
    }

    @Test("the first report after the start is Play inside the highlight: nothing to do")
    func firstPlay() {
        var keeper = HighlightKeeper(highlight: highlight, loops: false)
        #expect(keeper.position(.seconds(20), playing: true) == .none)
        #expect(keeper.wasPlaying)
    }

    @Test("a paused viewer may scrub anywhere: nothing until Play")
    func pausedScrub() {
        var keeper = HighlightKeeper(highlight: highlight, loops: false)
        #expect(keeper.position(.seconds(3), playing: false) == .none)
        #expect(keeper.position(.seconds(300), playing: false) == .none)
        #expect(!keeper.endReported)
        #expect(keeper.willPlay(at: .seconds(300)) == .seekToStart)
    }
}
