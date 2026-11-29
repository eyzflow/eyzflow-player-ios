import Foundation
import Testing
@testable import EYZFlowPlayerCore

/// The content API's answers for Ballroom on the Sooner storefront (trimmed).
private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/episodes/\(name)", withExtension: nil))
    return try Data(contentsOf: url)
}

private func episode(_ season: Int?, _ number: Int?, id: String? = nil) -> EYZFlowEpisode {
    let key = id ?? "s\(season.map(String.init) ?? "-")e\(number.map(String.init) ?? "-")"
    return EYZFlowEpisode(catalogueID: key, streamID: "stream-\(key)", season: season, episode: number)
}

private let storefront = "59d15b9f-e1c9-476c-bbab-3c9cc3d28e22"
private let episode3 = "1924030b-96b4-422c-ae53-1b6c6eba5280"
private let series = "d93dbef6-aa3b-44cb-8fe2-0de3aac1b9bc"

struct EpisodeTitleTests {
    @Test func dropsTheSeriesTitleAndTheCode() {
        #expect(Episodes.cleanTitle("Ballroom, danser pour exister - S01E03", seriesTitle: "Ballroom, danser pour exister") == "")
        #expect(Episodes.cleanTitle("Ballroom - S01E03", seriesTitle: "Ballroom") == "")
        #expect(Episodes.cleanTitle("Ballroom: The Ball - S1E3", seriesTitle: "ballroom") == "The Ball")
        #expect(Episodes.cleanTitle("Go with a Mustache", seriesTitle: "Ballroom") == "Go with a Mustache")
        #expect(Episodes.cleanTitle("  The Ball s02e10 ", seriesTitle: nil) == "The Ball")
        #expect(Episodes.cleanTitle("The Ball – S2 E10", seriesTitle: nil) == "The Ball")
    }

    @Test func keepsACodeInTheMiddle() {
        #expect(Episodes.cleanTitle("S01E03 revisited", seriesTitle: nil) == "S01E03 revisited")
    }

    @Test func badgeAndDisplayTitle() {
        let labels = EpisodeLabels.for("en")
        let empty = EYZFlowEpisode(catalogueID: "a", streamID: "b", season: 1, episode: 3)
        #expect(empty.badge == "S1 E3")
        #expect(empty.displayTitle(labels) == "Episode 3")
        #expect(empty.displayTitle(EpisodeLabels.for("de-DE")) == "Folge 3")
        #expect(EYZFlowEpisode(catalogueID: "a", streamID: "b", episode: 3).badge == "E3")
        #expect(EYZFlowEpisode(catalogueID: "a", streamID: "b").badge == "")
        #expect(EYZFlowEpisode(catalogueID: "a", streamID: "b", episode: 2, title: "The Ball").displayTitle(labels) == "The Ball")
    }

    @Test func labelsFallBackToEnglish() {
        #expect(EpisodeLabels.for("ja").nextEpisode == "Next episode")
        #expect(EpisodeLabels.for("fr").season(2) == "Saison 2")
        #expect(EpisodeLabels.for("nl").minutes(28) == "28 min")
    }
}

struct EpisodeOrderTests {
    @Test func sortsBySeasonThenEpisodeUnnumberedLast() {
        let list = [episode(2, 1), episode(nil, nil, id: "extra"), episode(1, 2), episode(1, 1), episode(1, nil, id: "special")]
        #expect(Episodes.sorted(list).map(\.catalogueID) == ["s1e1", "s1e2", "special", "s2e1", "extra"])
    }

    @Test func neighboursByCatalogueThenStream() {
        let list = [episode(1, 3), episode(1, 1), episode(2, 1), episode(1, 2)]
        let byCatalogue = Episodes.neighbours(list, catalogueID: "s1e3", streamID: "unrelated")
        #expect(byCatalogue.current?.catalogueID == "s1e3")
        #expect(byCatalogue.previous?.catalogueID == "s1e2")
        #expect(byCatalogue.next?.catalogueID == "s2e1")

        let byStream = Episodes.neighbours(list, catalogueID: "not-in-the-list", streamID: "stream-s1e1")
        #expect(byStream.current?.catalogueID == "s1e1")
        #expect(byStream.previous == nil)
        #expect(byStream.next?.catalogueID == "s1e2")

        let last = Episodes.neighbours(list, catalogueID: "s2e1", streamID: "")
        #expect(last.next == nil && last.previous?.catalogueID == "s1e3")

        #expect(Episodes.neighbours(list, catalogueID: nil, streamID: "film") == EpisodeNeighbours())
    }

    @Test func groupsBySeason() {
        let seasons = Episodes.bySeason([episode(2, 1), episode(1, 2), episode(1, 1)])
        #expect(seasons.map(\.season) == [1, 2])
        #expect(seasons[0].episodes.map(\.catalogueID) == ["s1e1", "s1e2"])
        #expect(Episodes.bySeason([episode(nil, 1), episode(nil, 2)]).map(\.season) == [nil])
    }
}

struct EpisodeStartTests {
    @Test func startsWhereTheViewerStopped() {
        var e = EYZFlowEpisode(catalogueID: "a", streamID: "b", duration: 1680, progressSeconds: 600)
        #expect(e.startTime == 600)
        e.progressSeconds = 5
        #expect(e.startTime == nil)
        e.progressSeconds = 1660
        #expect(e.startTime == nil)
        e.progressSeconds = 600
        e.completed = true
        #expect(e.startTime == nil)
        #expect(e.progress == 1)
        e.completed = false
        #expect(e.progress == 600.0 / 1680)
        #expect(EYZFlowEpisode(catalogueID: "a", streamID: "b").progress == 0)
    }

    @Test func picksTheSeasonRecapInTheWantedLanguage() {
        let de = URL(string: "https://stream.eyzflow.com/x/recaps/previously/recap.de.vtt")!
        let en = URL(string: "https://stream.eyzflow.com/x/recaps/previously/recap.en.vtt")!
        let e = EYZFlowEpisode(catalogueID: "a", streamID: "b", seasonRecaps: [
            EpisodeSeasonRecap(language: "de", url: de),
            EpisodeSeasonRecap(language: "en", url: en),
        ])
        #expect(e.seasonRecap(["en-GB", "de"]) == en)
        #expect(e.seasonRecap(["fr", "ger"]) == de)
        #expect(e.seasonRecap(["fr"]) == de)
        #expect(EYZFlowEpisode(catalogueID: "a", streamID: "b").seasonRecap(["de"]) == nil)
    }
}

struct EpisodeMappingTests {
    @Test func mapsTheBallroomEpisodes() async throws {
        let catalogue = try fixture("catalogue.json")
        let hierarchy = try fixture("hierarchy.json")
        let http = FakeHTTPClient { request in
            if request.path.hasSuffix("/hierarchy") { return FakeResponse(200, String(decoding: hierarchy, as: UTF8.self)) }
            return FakeResponse(200, String(decoding: catalogue, as: UTF8.self))
        }
        let loaded = await SeriesEpisodesLoader(http: http)
            .load(storefrontID: storefront, catalogueID: episode3, authorization: "mediaroom", language: "en")
        let found = try #require(loaded)
        #expect(found.seriesTitle == "Ballroom")
        #expect(found.episodes.count == 5)

        let e3 = found.episodes[2]
        #expect(e3.catalogueID == episode3)
        #expect(e3.streamID == "d1855b28-8ccb-4f90-8a26-cce135fc0d96")
        #expect(e3.offerID == "d65a02d9-c1f6-482d-b211-cc48f3345597")
        #expect(e3.season == 1 && e3.episode == 3)
        // "Ballroom, danser pour exister - S01E03", with no title of its own.
        #expect(e3.title == "")
        #expect(e3.badge == "S1 E3")
        #expect(e3.displayTitle(EpisodeLabels.for("en")) == "Episode 3")
        #expect(e3.description?.hasPrefix("Go with a Mustache") == true)
        #expect(e3.image?.absoluteString == "https://static.eyzflow.com/c/1924030b-96b4-422c-ae53-1b6c6eba5280/img_cover-t.webp")
        #expect(e3.duration == 1680.0)
        #expect(e3.progressSeconds == nil && !e3.completed)
        #expect(e3.seasonRecaps.map(\.language) == ["de", "en"])
        #expect(e3.seasonRecap(["en"])?.absoluteString.hasSuffix("recap.en.501445262dfd.vtt") == true)
        #expect(found.episodes[0].seasonRecaps.isEmpty)

        let neighbours = Episodes.neighbours(found.episodes, catalogueID: episode3, streamID: "")
        #expect(neighbours.next?.episode == 4)
        #expect(neighbours.previous?.episode == 2)

        #expect(http.requests.map(\.url.absoluteString) == [
            "https://api.eyzflow.com/v1/content/storefront/\(storefront)/catalogues/\(episode3)?lang=en",
            "https://api.eyzflow.com/v1/content/storefront/\(storefront)/catalogues/\(series)/hierarchy?content_type=3&limit=100&page=1&lang=en",
        ])
        #expect(http.requests.allSatisfy { $0.headers["Authorization"] == "mediaroom" })
    }

    @Test func prefersAnOfferStillLicensedAndTheWantedLanguage() throws {
        let json = """
        {"id":"e1","title":"Show - S01E01","season_number":1,"episode_number":1,"runtime":0,
         "localizations":[{"language_code":"de","title":"Der Ball","pitch":""," overview":"x"},
                          {"language_code":"en","title":"The Ball","pitch":"A ball.","overview":"Long"}],
         "artworks":[{"thumb_url":null,"url":"https://static.eyzflow.com/a.jpg"}],
         "offers":[{"id":"old","availability":"licence_ended","full_film":{"id":"s-old"}},
                   {"id":"trailer-only","full_film":null},
                   {"id":"new","availability":"available","full_film":{"id":"s-new"}}],
         "watch_progress":{"progress_seconds":321.5,"completed":false}}
        """
        let item = try JSONDecoder().decode(APIEpisode.self, from: Data(json.utf8))
        let e = try #require(EYZFlowEpisode(api: item, language: "en-US", seriesTitle: "Show"))
        #expect(e.streamID == "s-new" && e.offerID == "new")
        #expect(e.title == "The Ball")
        #expect(e.description == "A ball.")
        #expect(e.image?.absoluteString == "https://static.eyzflow.com/a.jpg")
        #expect(e.duration == nil)
        #expect(e.progressSeconds == 321.5)

        let german = try #require(EYZFlowEpisode(api: item, language: "de", seriesTitle: "Show"))
        #expect(german.title == "Der Ball")
    }

    @Test func noFullFilmIsNoEpisode() throws {
        let item = try JSONDecoder().decode(APIEpisode.self, from: Data(#"{"id":"e1","offers":[{"id":"o"}]}"#.utf8))
        #expect(EYZFlowEpisode(api: item, language: nil, seriesTitle: nil) == nil)
    }

    @Test func anUnknownTokenIsDroppedAndTheListReadWithout() async throws {
        let catalogue = try fixture("catalogue.json")
        let hierarchy = try fixture("hierarchy.json")
        let http = FakeHTTPClient { request in
            if request.headers["Authorization"] != nil { return FakeResponse(401) }
            let body = request.path.hasSuffix("/hierarchy") ? hierarchy : catalogue
            return FakeResponse(200, String(decoding: body, as: UTF8.self))
        }
        let found = await SeriesEpisodesLoader(http: http)
            .load(storefrontID: storefront, catalogueID: episode3, authorization: "Bearer stale", language: nil)
        #expect(found?.episodes.count == 5)
        // Once dropped it stays dropped: the hierarchy is read without it.
        #expect(http.requests.map { $0.headers["Authorization"] } == ["Bearer stale", nil, nil])
        #expect(http.requests.last?.url.query == "content_type=3&limit=100&page=1")
    }

    @Test func aFilmOrAFailureIsNoSeries() async {
        let film = FakeHTTPClient { _ in .json(["content_type": 1, "series_context": .null]) }
        #expect(await SeriesEpisodesLoader(http: film).load(storefrontID: "sf", catalogueID: "c", authorization: nil, language: nil) == nil)
        #expect(film.requests.count == 1)

        let missing = FakeHTTPClient { _ in FakeResponse(404) }
        #expect(await SeriesEpisodesLoader(http: missing).load(storefrontID: "sf", catalogueID: "c", authorization: nil, language: nil) == nil)

        let offline = FakeHTTPClient { _ in throw Offline() }
        #expect(await SeriesEpisodesLoader(http: offline).load(storefrontID: "sf", catalogueID: "c", authorization: nil, language: nil) == nil)
    }

    @Test func readsMorePagesUntilTheTotal() async {
        let http = FakeHTTPClient { request in
            if !request.path.hasSuffix("/hierarchy") {
                return .json(["content_type": 3, "series_context": ["series": ["id": "series", "title": "Show"]]])
            }
            let page = Int(request.url.query?.components(separatedBy: "page=").last?.prefix(1) ?? "") ?? 0
            let items: [JSONValue] = (0..<(page == 1 ? 100 : 20)).map { i in
                let n = (page - 1) * 100 + i + 1
                return [
                    "id": .string("e\(n)"), "title": .string("Show - S01E\(n)"), "season_number": 1, "episode_number": .int(n),
                    "offers": [["id": .string("o\(n)"), "full_film": ["id": .string("s\(n)")]]],
                ]
            }
            return .json(["items": .array(items), "total": 120])
        }
        let found = await SeriesEpisodesLoader(http: http).load(storefrontID: "sf", catalogueID: "c", authorization: nil, language: nil)
        #expect(found?.episodes.count == 120)
        #expect(found?.episodes.last?.episode == 120)
        #expect(http.requests.count == 3)
    }
}

struct SeasonRecapVideoTests {
    private let stream = "7d28c865-fe2a-4585-bd02-594738042eb8"

    @Test func readsTheStreamOfAMoment() {
        let r = RecapVTT.splitImageRef("images/1.jpg#t=252.5&p=2&s=\(stream.uppercased())")
        #expect(r.image == "images/1.jpg" && r.at == 252.5 && r.priority == 2 && r.stream == stream)
        #expect(RecapVTT.splitImageRef("images/1.jpg#s=\(stream)&t=10").stream == stream)
        #expect(RecapVTT.splitImageRef("images/1.jpg#t=10&s=not-a-stream").stream == nil)
        #expect(RecapVTT.splitImageRef("images/1.jpg#t=10&s=\(stream)x").stream == nil)
        #expect(RecapVTT.splitImageRef("images/1.jpg#t=10").stream == nil)
        #expect(RecapVTT.splitImageRef("images/1.jpg").stream == nil)
    }

    @Test func onlyASlideWithItsOwnMomentKeepsItsStream() {
        let doc = RecapVTT.parse("""
        WEBVTT

        00:00.000 --> 00:07.000
        images/1.jpg#t=252.5&p=3&s=\(stream)
        One

        00:07.000 --> 00:12.000
        images/2.jpg#p=1&s=\(stream)
        Two
        """)
        #expect(doc.slides.count == 2)
        #expect(doc.slides[0].stream == stream && doc.slides[0].ownMoment)
        #expect(doc.slides[1].stream == nil && !doc.slides[1].ownMoment)
        #expect(RecapVideo.hasEpisodeMoments(doc.slides))
        #expect(!RecapVideo.hasEpisodeMoments([doc.slides[1]]))
    }

    @Test func anEpisodeMomentIsNotLimitedByTheViewer() throws {
        let slide = RecapSlide(start: 0, end: 7, image: "a.jpg", at: 2500, ownMoment: true, stream: stream, title: "", body: "")
        let found = try #require(RecapVideoMoment.episode(slide, slideSeconds: 7))
        #expect(found.stream == stream)
        #expect(found.moment == RecapVideoMoment(from: 2500, until: 2508))
        var still = slide
        still.stream = nil
        #expect(RecapVideoMoment.episode(still, slideSeconds: 7) == nil)
        still = slide
        still.ownMoment = false
        #expect(RecapVideoMoment.episode(still, slideSeconds: 7) == nil)
    }

    @Test func thePlayRule() {
        // A film recap: as before.
        #expect(RecapVideo.plays(asked: true, season: false, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: false, ads: true, reduceMotion: false))
        // A season recap plays only with its episodes named, on a device with a second player.
        #expect(!RecapVideo.plays(asked: true, season: true, ads: false, reduceMotion: false))
        #expect(RecapVideo.plays(asked: true, season: true, episodeMoments: true, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: true, episodeMoments: true, secondPlayer: false, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: false, season: true, episodeMoments: true, ads: false, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: true, episodeMoments: true, ads: true, reduceMotion: false))
        #expect(!RecapVideo.plays(asked: true, season: true, episodeMoments: true, ads: false, reduceMotion: true))
        // The second player matters only for season recaps.
        #expect(RecapVideo.plays(asked: true, season: false, secondPlayer: false, ads: false, reduceMotion: false))
    }
}
