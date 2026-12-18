import EYZFlowPlayerCore
import Foundation
import Testing
@testable import EYZFlowPlayer

@Suite("EYZFlowPlayerOptions for a picked episode")
struct EpisodeSwitchOptionsTests {
    private let episode4 = EYZFlowEpisode(
        catalogueID: "adbd92b0-0739-4db4-b4f1-57f7d8c86e97",
        streamID: "f7670834-b118-454c-9ee4-66c7fc1f4ce2",
        offerID: "ea3011a8-41bc-45fb-955c-e1dbd382b39a",
        season: 1,
        episode: 4,
        title: "",
        description: "With the Muggles",
        image: URL(string: "https://static.eyzflow.com/c/adbd92b0/img_cover-t.webp"),
        duration: 1560,
        progressSeconds: 600,
        seasonRecaps: [
            EpisodeSeasonRecap(language: "de", url: URL(string: "https://stream.eyzflow.com/f7/recaps/previously/recap.de.vtt")!),
            EpisodeSeasonRecap(language: "en", url: URL(string: "https://stream.eyzflow.com/f7/recaps/previously/recap.en.vtt")!),
        ]
    )

    private func episode3(_ change: (inout EYZFlowPlayerOptions) -> Void = { _ in }) -> EYZFlowPlayerOptions {
        var options = EYZFlowPlayerOptions(
            streamID: "d1855b28-8ccb-4f90-8a26-cce135fc0d96",
            title: "Ballroom S1 E3",
            sourceType: .film(catalogueID: "1924030b-96b4-422c-ae53-1b6c6eba5280"),
            progressSeconds: 900,
            drmAuthorization: "Bearer viewer",
            storefrontID: "59d15b9f-e1c9-476c-bbab-3c9cc3d28e22",
            offerID: "d65a02d9-c1f6-482d-b211-cc48f3345597",
            autoplay: false,
            recap: .url(URL(string: "https://example.com/recap.vtt")!),
            seasonRecap: URL(string: "https://example.com/season-e3.vtt"),
            preferredSubtitleLanguage: "en",
            lastWatchedAt: Date(timeIntervalSince1970: 0),
            openRecapOnStart: true
        )
        change(&options)
        return options
    }

    @Test("a picked episode plays in full, also from a highlight")
    func playsInFull() {
        let options = episode3 {
            $0.playback = .highlight
            $0.highlightMuted = false
        }
        #expect(EYZFlowPlayerOptions(streamID: "s", title: "t").playback == .full)
        #expect(EYZFlowPlayerOptions(streamID: "s", title: "t").highlightMuted)
        #expect(options.switched(to: episode4, seriesTitle: "Ballroom").playback == .full)
    }

    @Test("the episode's stream, catalogue entry and offer: watch progress and royalties go to it")
    func playsTheEpisodeAsTheApp() {
        let options = episode3().switched(to: episode4, seriesTitle: "Ballroom")
        #expect(options.streamID == episode4.streamID)
        #expect(options.sourceType == .film(catalogueID: episode4.catalogueID))
        #expect(options.offerID == episode4.offerID)
        #expect(options.isProtected)
        #expect(options.title == "Ballroom · S1 E4")
        #expect(options.description == "With the Muggles")
        #expect(options.poster == episode4.image)
        // The viewer's credentials and watch progress settings stay.
        #expect(options.drmAuthorization == "Bearer viewer")
        #expect(options.storefrontID == "59d15b9f-e1c9-476c-bbab-3c9cc3d28e22")
        #expect(options.saveWatchProgress)
        #expect(options.resolvedWatchProgressStore() is EYZFlowWatchHistoryStore)
    }

    @Test("from the viewer's saved position, at once")
    func startsWhereTheViewerStopped() {
        #expect(episode3().switched(to: episode4, seriesTitle: nil).progressSeconds == 600)
        #expect(episode3().switched(to: episode4, seriesTitle: nil).autoplay)
        var finished = episode4
        finished.completed = true
        #expect(episode3().switched(to: finished, seriesTitle: nil).progressSeconds == nil)
    }

    @Test("its own recap and season recap; the app's recap on start and last watched do not carry over")
    func ownRecaps() {
        let options = episode3().switched(to: episode4, seriesTitle: nil)
        #expect(options.recap == .stream)
        #expect(options.seasonRecap?.absoluteString.hasSuffix("recap.en.vtt") == true)
        #expect(!options.openRecapOnStart)
        #expect(options.lastWatchedAt == nil)
        let german = episode3 { $0.preferredSubtitleLanguage = "de-DE" }.switched(to: episode4, seriesTitle: nil)
        #expect(german.seasonRecap?.absoluteString.hasSuffix("recap.de.vtt") == true)
        var none = episode4
        none.seasonRecaps = []
        #expect(episode3().switched(to: none, seriesTitle: nil).seasonRecap == nil)
        let off = episode3 { $0.recap = .off }.switched(to: episode4, seriesTitle: nil)
        #expect(off.recap == .off)
    }

    @Test("the source kind stays: a trailer plays the episode clear")
    func sourceKindStays() {
        let trailer = episode3 { $0.sourceType = .trailer(catalogueID: "x") }.switched(to: episode4, seriesTitle: nil)
        #expect(trailer.sourceType == .trailer(catalogueID: episode4.catalogueID))
        let none = episode3 { $0.sourceType = nil }.switched(to: episode4, seriesTitle: nil)
        #expect(none.sourceType == nil)
    }

    @Test("an episode with a title of its own")
    func titled() {
        var titled = episode4
        titled.title = "With the Muggles"
        #expect(episode3().switched(to: titled, seriesTitle: "Ballroom").title == "Ballroom · S1 E4 · With the Muggles")
    }
}
