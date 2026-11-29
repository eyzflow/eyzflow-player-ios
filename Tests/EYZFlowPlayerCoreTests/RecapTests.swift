import Foundation
import Testing
@testable import EYZFlowPlayerCore

/// The web player's fixtures (eyzflow-player `fixtures/recap`).
private func fixture(_ path: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/recap/\(path)", withExtension: nil))
    return try String(contentsOf: url, encoding: .utf8)
}

private func slide(at: Double, priority: Int? = nil) -> RecapSlide {
    RecapSlide(start: 0, end: 5, image: "x.jpg", at: at, ownMoment: true, priority: priority, title: "", body: "")
}

struct RecapParseTests {
    @Test func readsTheFixture() throws {
        let doc = RecapVTT.parse(try fixture("r1/recap.de.1.vtt"))
        #expect(doc.language == "de")
        #expect(doc.title == "Kein Sterbenswort")
        #expect(doc.slides.count == 4)
        #expect(doc.slides[0] == RecapSlide(
            start: 0, end: 7, image: "images/001.jpg", at: 60, ownMoment: true, priority: nil,
            title: "Der See",
            body: "Alex und Margot verbringen einen Sommerabend am See, wie jedes Jahr seit ihrer Kindheit."
        ))
        #expect(doc.slides[1].start == 7 && doc.slides[1].end == 13.5 && doc.slides[1].at == 120)
        #expect(doc.slides[1].title == "Der Anruf")
        #expect(doc.slides[1].body.split(separator: "\n").count == 2)
    }

    @Test func slideWithoutMomentTakesThePreviousOne() throws {
        let doc = RecapVTT.parse(try fixture("r1/recap.de.1.vtt"))
        #expect(doc.slides[2].image == "images/003.jpg")
        #expect(doc.slides[2].at == 120)
        #expect(!doc.slides[2].ownMoment)
        #expect(doc.slides[3].at == 300)
    }

    @Test func leadingSlidesWithoutMomentTakeZero() {
        let doc = RecapVTT.parse("WEBVTT\n\n00:00.000 --> 00:05.000\na.jpg\nA\n\n00:05.000 --> 00:09.000\nb.jpg#t=40\nB\n")
        #expect(doc.slides.map(\.at) == [0, 40])
    }

    @Test func toleratesBOMCRLFAndCueSettings() {
        let text = "\u{FEFF}WEBVTT\r\n\r\nNOTE language: fr\r\n\r\n00:01.000 --> 00:06.500 line:90%\r\nimg/1.png#t=12.5\r\nTitre\r\nTexte\r\n"
        let doc = RecapVTT.parse(text)
        #expect(doc.language == "fr")
        #expect(doc.slides == [RecapSlide(
            start: 1, end: 6.5, image: "img/1.png", at: 12.5, ownMoment: true, priority: nil, title: "Titre", body: "Texte"
        )])
    }

    @Test func skipsBadCuesAndNonVTT() {
        let doc = RecapVTT.parse("WEBVTT\n\n1\n00:00.000 --> 00:05.000\n\n2\n00:09.000 --> 00:05.000\nx.jpg\nT\n")
        #expect(doc.slides.isEmpty)
        #expect(RecapVTT.parse("<html>Not found</html>").slides.isEmpty)
        #expect(RecapVTT.parse("").slides.isEmpty)
        #expect(RecapVTT.parse("WEBVTTX\n\n00:00.000 --> 00:05.000\na.jpg\n").slides.isEmpty)
    }

    @Test func readsTheBackendSamplePackage() throws {
        let en = RecapVTT.parse(try fixture("backend-sample/recap.en.vtt"))
        #expect(en.language == "en")
        #expect(en.title == "Sample")
        #expect(en.slides == [
            RecapSlide(start: 0, end: 5, image: "images/001.png", at: 754, ownMoment: true, title: "The call",
                       body: "An email changes everything."),
            RecapSlide(start: 5, end: 10, image: "images/002.png", at: 1312, ownMoment: true, title: "On the run",
                       body: "The police are after him."),
        ])
        let de = RecapVTT.parse(try fixture("backend-sample/recap.de.vtt"))
        #expect(de.language == "de")
        #expect(de.slides.map(\.image) == en.slides.map(\.image))
        #expect(de.slides.map(\.at) == en.slides.map(\.at))
    }
}

struct RecapHelperTests {
    @Test func timestamps() {
        #expect(RecapVTT.parseTimestamp("01:02:03.500") == 3723.5)
        #expect(RecapVTT.parseTimestamp("02:03.5") == 123.5)
        #expect(RecapVTT.parseTimestamp("soon") == nil)
        #expect(RecapVTT.parseTimestamp("1:2:3:4") == nil)
    }

    @Test func imageRefs() {
        func split(_ ref: String) -> [String] {
            let r = RecapVTT.splitImageRef(ref)
            return [r.image, r.at.map { "\($0)" } ?? "-", r.priority.map { "\($0)" } ?? "-"]
        }
        #expect(split("images/001.jpg#t=754") == ["images/001.jpg", "754.0", "-"])
        #expect(split("a.jpg#t=10,20") == ["a.jpg", "10.0", "-"])
        #expect(split("a.jpg#t=00:01:00") == ["a.jpg", "60.0", "-"])
        #expect(split("a.jpg#xywh=0,0,1,1") == ["a.jpg", "-", "-"])
        #expect(split("a.jpg") == ["a.jpg", "-", "-"])
        #expect(split("images/007.jpg#t=3367&p=3") == ["images/007.jpg", "3367.0", "3"])
        #expect(split("a.jpg#p=2&t=10") == ["a.jpg", "10.0", "2"])
        #expect(split("a.jpg#t=10&p=4") == ["a.jpg", "10.0", "-"])
        #expect(split("a.jpg#t=10&p=") == ["a.jpg", "10.0", "-"])
        #expect(split("a.jpg#p=3") == ["a.jpg", "-", "3"])
        #expect(split("a.jpg#t=npt:12") == ["a.jpg", "12.0", "-"])
    }

    @Test func indexURL() {
        #expect(Recap.indexURL(streamCDN: "https://stream.eyzflow.com", streamID: "s 1")?.absoluteString
            == "https://stream.eyzflow.com/s%201/recaps/index.json")
        #expect(Recap.indexURL(streamCDN: "https://cdn.test/", streamID: "s1")?.absoluteString
            == "https://cdn.test/s1/recaps/index.json")
    }

    @Test func readsTheIndex() throws {
        let index = try #require(RecapIndex(json: Data(try fixture("index.json").utf8)))
        #expect(index.recaps.map(\.language) == ["de", "en"])
        #expect(index.recaps[1] == RecapIndexEntry(language: "en", title: "Tell No One", url: "r1/recap.en.1.vtt", slides: 4, duration: 25))
        #expect(RecapIndex(json: Data(#"{"version":2,"recaps":[]}"#.utf8)) == nil)
        #expect(RecapIndex(json: Data(#"{"version":true,"recaps":[]}"#.utf8)) == nil)
        #expect(RecapIndex(json: Data("<html></html>".utf8)) == nil)
        #expect(RecapIndex(json: Data(#"{"version":1,"recaps":[{"language":"de"}]}"#.utf8))?.recaps.isEmpty == true)
    }

    @Test func picksTheWantedLanguage() throws {
        let index = try #require(RecapIndex(json: Data(try fixture("index.json").utf8)))
        #expect(index.pick(["en-GB", "de"])?.language == "en")
        #expect(index.pick(["deu"])?.language == "de")
        #expect(index.pick(["it"])?.language == "de")
        #expect(RecapIndex(recaps: []).pick(["de"]) == nil)
    }

    @Test func appLanguagesComeBeforeTheDevice() {
        let wanted = RecapLanguage.wanted("de", nil, device: ["en-US", "en"])
        #expect(wanted == ["de", "en-US", "en"])
        let index = RecapIndex(recaps: [
            RecapIndexEntry(language: "en", url: "en.vtt"),
            RecapIndexEntry(language: "de", url: "de.vtt"),
        ])
        #expect(index.pick(wanted)?.language == "de")
        #expect(index.pick(RecapLanguage.wanted(nil, "fr", device: ["en-US"]))?.language == "en")
        #expect(!RecapLanguage.matches("und", "und"))
    }

    @Test func resolvesImages() throws {
        let url = URL(string: "https://cdn.test/s1/recaps/r1/recap.de.1.vtt")!
        let recap = RecapVTT.parse(try fixture("r1/recap.de.1.vtt")).resolved(against: url)
        #expect(recap.slides[0].imageURL?.absoluteString == "https://cdn.test/s1/recaps/r1/images/001.jpg")
        #expect(recap.title == "Kein Sterbenswort")
        let entry = RecapIndexEntry(language: "de", title: "Aus dem Index", url: "r1/recap.de.1.vtt")
        #expect(RecapVTT.parse(try fixture("r1/recap.de.1.vtt")).resolved(against: url, entry: entry).title == "Aus dem Index")
    }

    @Test func slidesOnlyUpToThePosition() throws {
        let slides = RecapVTT.parse(try fixture("r1/recap.de.1.vtt")).slides
        let recap = Recap(language: nil, title: nil, url: URL(string: "https://cdn.test/r.vtt")!, slides: slides)
        #expect(recap.availableFrom == 60)
        #expect(recapSlidesUpTo(slides, position: 30).isEmpty)
        #expect(recapSlidesUpTo(slides, position: 60).map(\.title) == ["Der See"])
        #expect(recapSlidesUpTo(slides, position: 200).map(\.title) == ["Der See", "Der Anruf", "Die Polizei"])
        #expect(recapSlidesUpTo(slides, position: 5000).count == 4)
    }

    @Test func labels() {
        #expect(RecapLabels.for("de").recap == "Rückblick")
        #expect(RecapLabels.for("nl-BE").continueWatching == "Verder kijken")
        #expect(RecapLabels.for("xx").recap == "Recap")
        #expect(RecapLabels.for("fr").soundOn == "Activer le son")
        #expect(RecapLabels.for("ger").previously == "Bisher")
    }
}

/// A 95-minute film's recap as the backend writes it: 27 slides, one every
/// 210 s, priorities 1–3 (some missing).
private func denseRecap() -> String {
    var cues = ["WEBVTT", "", "NOTE", "eyzrecap: 1", "language: en", "title: Dense", ""]
    func ts(_ s: Int) -> String { String(format: "00:%02d:%02d.000", s / 60, s % 60) }
    for i in 0..<27 {
        let at = (i + 1) * 210
        let p = i % 9 == 4 ? "&p=3" : i % 3 == 0 ? "&p=2" : i % 5 == 1 ? "" : "&p=1"
        cues += ["\(i + 1)", "\(ts(i * 6)) --> \(ts(i * 6 + 6))", String(format: "images/%03d.jpg#t=\(at)\(p)", i + 1), "Slide \(i + 1)", "One sentence.", ""]
    }
    return cues.joined(separator: "\n")
}

struct RecapCondenseTests {
    let slides = RecapVTT.parse(denseRecap()).slides

    @Test func readsAllSlidesWithPriorities() {
        #expect(slides.count == 27)
        #expect(Array(slides.map(\.priority).prefix(10)) == [2, nil, 1, 2, 3, 1, 2, 1, 1, 2])
    }

    @Test func twentyMinutesShowsAllSoFar() {
        #expect(condenseRecapSlides(slides, position: 20 * 60).map(\.at) == [210, 420, 630, 840, 1050])
    }

    @Test func fiftyMinutesKeepsRecentAndImportant() {
        let shown = condenseRecapSlides(slides, position: 50 * 60)
        #expect(shown.map(\.at) == [210, 840, 1050, 1260, 1470, 1680, 1890, 2100, 2310, 2520, 2730, 2940])
    }

    @Test func ninetyMinutesFillsByPriorityLaterWinning() {
        let shown = condenseRecapSlides(slides, position: 90 * 60)
        #expect(shown.map(\.at) == [840, 1050, 1470, 2100, 2730, 2940, 3360, 3990, 4620, 4830, 5040, 5250])
    }

    @Test func missingPriorityCountsAsOne() {
        let flat = (0..<20).map { slide(at: Double($0 * 10), priority: $0 == 0 ? 3 : nil) }
        #expect(condenseRecapSlides(flat, position: 190).map(\.at) == flat.suffix(12).map(\.at))
        let spread = (0..<14).map { slide(at: Double($0 * 600), priority: $0 == 2 ? 1 : nil) }
        #expect(condenseRecapSlides(spread, position: 7800).map(\.at)
            == [1200, 1800, 2400, 3000, 3600, 4200, 4800, 5400, 6000, 6600, 7200, 7800])
    }
}

struct RecapLoaderTests {
    let cdn = "https://cdn.test"

    func serve(_ files: [String: FakeResponse]) -> FakeHTTPClient {
        FakeHTTPClient { request in files[request.url.absoluteString] ?? FakeResponse(404, "Not found") }
    }

    func loader(_ http: FakeHTTPClient) -> RecapLoader {
        RecapLoader(http: http, endpoints: EYZFlowEndpoints(streamCDN: cdn))
    }

    @Test func loadsTheWantedLanguageThroughTheIndex() async throws {
        let http = serve([
            "\(cdn)/s1/recaps/index.json": FakeResponse(200, try fixture("index.json")),
            "\(cdn)/s1/recaps/r1/recap.de.1.vtt": FakeResponse(200, try fixture("r1/recap.de.1.vtt")),
        ])
        let recap = await loader(http).load(streamID: "s1", languages: ["de-DE"])
        #expect(recap?.language == "de")
        #expect(recap?.slides.count == 4)
        #expect(recap?.slides[3].imageURL?.absoluteString == "\(cdn)/s1/recaps/r1/images/004.jpg")
    }

    @Test func nilQuietlyOnEveryFailure() async throws {
        let index = try fixture("index.json")
        #expect(await loader(serve([:])).load(streamID: "s1", languages: []) == nil)
        #expect(await loader(serve(["\(cdn)/s1/recaps/index.json": FakeResponse(403)])).load(streamID: "s1", languages: []) == nil)
        #expect(await loader(serve(["\(cdn)/s1/recaps/index.json": FakeResponse(200, "<html></html>")])).load(streamID: "s1", languages: []) == nil)
        #expect(await loader(serve(["\(cdn)/s1/recaps/index.json": FakeResponse(200, index)])).load(streamID: "s1", languages: ["de"]) == nil)
        let offline = FakeHTTPClient { _ in throw Offline() }
        #expect(await loader(offline).load(streamID: "s1", languages: []) == nil)
    }

    @Test func readsAnExplicitURLWithoutTheIndex() async throws {
        let http = serve(["https://other.test/x/recap.vtt": FakeResponse(200, try fixture("r1/recap.de.1.vtt"))])
        let recap = await loader(http).load(streamID: "s1", url: URL(string: "https://other.test/x/recap.vtt"), languages: ["en"])
        #expect(http.requests.count == 1)
        #expect(recap?.language == "de")
        #expect(recap?.title == "Kein Sterbenswort")
        #expect(recap?.slides[0].imageURL?.absoluteString == "https://other.test/x/images/001.jpg")
    }

    @Test func offerBeforePlay() async throws {
        let http = serve([
            "\(cdn)/s1/recaps/index.json": FakeResponse(200, try fixture("index.json")),
            "\(cdn)/s1/recaps/r1/recap.en.1.vtt": FakeResponse(200, try fixture("r1/recap.en.1.vtt")),
        ])
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let offer = await loader(http).offerBeforePlay(
            streamID: "s1", position: 400, lastWatchedAt: now.addingTimeInterval(-4 * 86_400), languages: ["en"], now: now
        )
        #expect(offer == RecapOfferBeforePlay(prominent: true, slides: 4, language: "en", title: "Tell No One"))
        let requests = http.requests.count
        #expect(await loader(http).offerBeforePlay(streamID: "s1", position: 200, languages: ["en"]) == nil)
        #expect(await loader(http).offerBeforePlay(streamID: "s1", position: 400, completed: true, languages: ["en"]) == nil)
        // Neither fetched anything.
        #expect(http.requests.count == requests)
    }
}

struct RecapOfferTests {
    let base = RecapOffer.Input(
        position: 40 * 60, hasRecap: true, slidesSoFar: 6, hasSeasonRecap: false, finished: false, blocked: false,
        skipShowing: false, resumed: false, resumedAfterBreak: false, playedSinceStart: 300
    )

    func with(_ change: (inout RecapOffer.Input) -> Void) -> RecapOffer? {
        var input = base
        change(&input)
        return RecapOffer.at(input)
    }

    @Test func iconFiveMinutesInWithoutButton() {
        #expect(RecapOffer.at(base) == RecapOffer(kind: .film, button: false, prominent: false))
    }

    @Test func notInTheFirstFiveMinutes() {
        #expect(with { $0.position = 0; $0.playedSinceStart = nil } == nil)
        #expect(with { $0.position = 4 * 60 + 59 } == nil)
        #expect(with { $0.position = 5 * 60 } != nil)
    }

    @Test func notWithoutContent() {
        #expect(with { $0.hasRecap = false } == nil)
        #expect(with { $0.slidesSoFar = 1 } == nil)
    }

    @Test func notWhenFinishedOrBlocked() {
        #expect(with { $0.finished = true } == nil)
        #expect(with { $0.blocked = true } == nil)
    }

    @Test func buttonForTwentySecondsAfterAResume() {
        #expect(with { $0.resumed = true; $0.playedSinceStart = nil } == RecapOffer(kind: .film, button: true, prominent: false))
        #expect(with { $0.resumed = true; $0.playedSinceStart = 12 } == RecapOffer(kind: .film, button: true, prominent: false))
        #expect(with { $0.resumed = true; $0.playedSinceStart = 25 } == RecapOffer(kind: .film, button: false, prominent: false))
    }

    @Test func prominentAfterALongBreak() {
        #expect(with { $0.resumed = true; $0.resumedAfterBreak = true; $0.playedSinceStart = 5 }
            == RecapOffer(kind: .film, button: true, prominent: true))
        #expect(with { $0.resumed = true; $0.resumedAfterBreak = true; $0.playedSinceStart = 25 }
            == RecapOffer(kind: .film, button: false, prominent: false))
    }

    @Test func skipButtonHidesOnlyTheButton() {
        #expect(with { $0.resumed = true; $0.skipShowing = true } == RecapOffer(kind: .film, button: false, prominent: false))
    }

    @Test func seasonRecapAtAnEpisodeStart() {
        func episode(_ position: Double, _ played: Double?) -> RecapOffer? {
            with {
                $0.position = position; $0.hasRecap = false; $0.slidesSoFar = 0; $0.hasSeasonRecap = true
                $0.playedSinceStart = played
            }
        }
        #expect(episode(0, nil) == RecapOffer(kind: .season, button: true, prominent: true))
        #expect(episode(10, 10) == RecapOffer(kind: .season, button: true, prominent: true))
        #expect(episode(60, 60) == RecapOffer(kind: .season, button: false, prominent: false))
        #expect(episode(6 * 60, 360) == nil)
    }

    @Test func longBreak() {
        let now = ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")!
        #expect(RecapOffer.isLongBreak(ISO8601DateFormatter().date(from: "2026-11-25T12:00:00Z"), now: now))
        #expect(!RecapOffer.isLongBreak(ISO8601DateFormatter().date(from: "2026-11-26T12:00:00Z"), now: now))
        #expect(!RecapOffer.isLongBreak(nil, now: now))
    }
}

struct RecapVideoTests {
    @Test func momentForTheSlideLengthAndASecond() {
        #expect(RecapVideoMoment.for(slide(at: 600), slideSeconds: 7, viewerPosition: 3000) == RecapVideoMoment(from: 600, until: 608))
    }

    @Test func stopsBeforeTheViewerPosition() {
        #expect(RecapVideoMoment.for(slide(at: 600), slideSeconds: 7, viewerPosition: 605) == RecapVideoMoment(from: 600, until: 604))
    }

    @Test func stillTooCloseToTheViewer() {
        #expect(RecapVideoMoment.for(slide(at: 600), slideSeconds: 7, viewerPosition: 602) == nil)
        #expect(RecapVideoMoment.for(slide(at: 600), slideSeconds: 7, viewerPosition: 590) == nil)
    }

    @Test func stillWithoutOwnMoment() {
        var borrowed = slide(at: 600)
        borrowed.ownMoment = false
        #expect(RecapVideoMoment.for(borrowed, slideSeconds: 7, viewerPosition: 3000) == nil)
    }

    @Test func whenVideoPlays() {
        #expect(RecapVideo.plays(asked: true, season: false, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: false, season: false, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: true, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: false, ads: true, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: false, ads: false, reduceMotion: true))
    }

    @Test func soundFadesInAndOut() {
        #expect(RecapVideo.volume(at: 601, shownAt: nil, until: 608) == 0)
        #expect(RecapVideo.volume(at: 601, shownAt: 601, until: 608) == 0)
        #expect(abs(RecapVideo.volume(at: 601.3, shownAt: 601, until: 608) - 0.15) < 0.0001)
        #expect(RecapVideo.volume(at: 604, shownAt: 601, until: 608) == 0.3)
        #expect(abs(RecapVideo.volume(at: 607.7, shownAt: 601, until: 608) - 0.15) < 0.0001)
        #expect(RecapVideo.volume(at: 608.2, shownAt: 601, until: 608) == 0)
    }

    @Test func viewerSoundChoiceWins() {
        #expect(RecapVideo.sound(stored: nil, defaultOn: false) == false)
        #expect(RecapVideo.sound(stored: nil, defaultOn: true) == true)
        #expect(RecapVideo.sound(stored: "on", defaultOn: false) == true)
        #expect(RecapVideo.sound(stored: "off", defaultOn: true) == false)
    }
}

struct RecapSlideStateTests {
    @Test func earlierSlideGoesBehindWithDirection() {
        var state = RecapSlideState()
        state.go(to: 1, count: 5)
        #expect(state.index == 1 && state.run == 1 && state.direction == 1)
        #expect(state.trail == [RecapStackedSlide(index: 0, run: 0)])
        state.go(to: 0, count: 5)
        #expect(state.index == 0 && state.run == 2 && state.direction == -1)
        #expect(state.trail == [RecapStackedSlide(index: 1, run: 1), RecapStackedSlide(index: 0, run: 0)])
    }

    @Test func keepsOnlyTheLatestInTheStack() {
        var state = RecapSlideState()
        for i in 1...6 { state.go(to: i, count: 10) }
        #expect(state.trail.map(\.index) == [5, 4, 3])
        #expect(state.trail.map(\.run) == [5, 4, 3])
    }

    @Test func staysWithinAndFinishKeepsTheSlide() {
        var high = RecapSlideState()
        high.go(to: 9, count: 3)
        #expect(high.index == 2)
        var low = RecapSlideState()
        low.go(to: -1, count: 3)
        #expect(low.index == 0)
        var state = RecapSlideState()
        state.forward(count: 2)
        state.forward(count: 2)
        #expect(state.index == 1 && state.done && state.run == 1)
        #expect(state.trail == [RecapStackedSlide(index: 0, run: 0)])
    }
}
