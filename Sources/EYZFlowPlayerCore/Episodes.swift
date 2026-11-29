import Foundation

// Episodes of a series (EYF-557), as in the web player 0.14.0: the Next
// episode button, the Episodes panel and the end screen's "Up next". The
// player finds them itself from the episode it plays (its catalogue id) on
// the storefront, or the app passes its own list.

/// One episode the player can switch to.
public struct EYZFlowEpisode: Sendable, Hashable, Identifiable {
    /// The episode's catalogue entry (watch progress is saved to it).
    public var catalogueID: String
    /// The stream it plays (its offer's full film).
    public var streamID: String
    /// The offer, for licensor royalties.
    public var offerID: String?
    public var season: Int?
    public var episode: Int?
    /// Its own title, without the series title and the "S01E03" code; may
    /// be empty (`displayTitle` then says "Episode 3").
    public var title: String
    public var description: String?
    /// A picture of the episode.
    public var image: URL?
    /// Length in seconds.
    public var duration: Double?
    /// Where the viewer stopped, in seconds; nil when not started.
    public var progressSeconds: Double?
    /// The viewer watched it to the end.
    public var completed: Bool
    /// Its season recaps ("Previously"), one per language: offered at the
    /// start of the episode.
    public var seasonRecaps: [EpisodeSeasonRecap]
    /// Anything of the app's own, handed back with `onEpisodeChange`.
    public var data: JSONValue?

    public var id: String { catalogueID }

    public init(
        catalogueID: String,
        streamID: String,
        offerID: String? = nil,
        season: Int? = nil,
        episode: Int? = nil,
        title: String = "",
        description: String? = nil,
        image: URL? = nil,
        duration: Double? = nil,
        progressSeconds: Double? = nil,
        completed: Bool = false,
        seasonRecaps: [EpisodeSeasonRecap] = [],
        data: JSONValue? = nil
    ) {
        self.catalogueID = catalogueID
        self.streamID = streamID
        self.offerID = offerID
        self.season = season
        self.episode = episode
        self.title = title
        self.description = description
        self.image = image
        self.duration = duration
        self.progressSeconds = progressSeconds
        self.completed = completed
        self.seasonRecaps = seasonRecaps
        self.data = data
    }

    /// "S1 E3", "E3" without a season, "" without either.
    public var badge: String {
        [season.map { "S\($0)" }, episode.map { "E\($0)" }].compactMap { $0 }.joined(separator: " ")
    }

    /// The title to show: its own, else "Episode 3" in the labels' language.
    public func displayTitle(_ labels: EpisodeLabels) -> String {
        if !title.isEmpty { return title }
        return episode.map(labels.episode) ?? ""
    }

    /// Where to start it: the viewer's position, unless it is finished or
    /// barely started (nil starts at the beginning).
    public var startTime: Double? {
        let at = progressSeconds ?? 0
        if completed || at < 10 { return nil }
        if let duration, duration > 0, at >= duration - 30 { return nil }
        return at
    }

    /// How much the viewer watched, 0 to 1.
    public var progress: Double {
        if completed { return 1 }
        guard let duration, duration > 0, let progressSeconds, progressSeconds > 0 else { return 0 }
        return min(1, progressSeconds / duration)
    }

    /// The season recap in the first wanted language the episode has, else
    /// its first one, else nil.
    public func seasonRecap(_ wanted: [String]) -> URL? {
        for language in wanted {
            if let match = seasonRecaps.first(where: { RecapLanguage.matches($0.language, language) }) { return match.url }
        }
        return seasonRecaps.first?.url
    }
}

/// One of an episode's season recaps.
public struct EpisodeSeasonRecap: Sendable, Hashable {
    public var language: String
    public var url: URL

    public init(language: String, url: URL) {
        self.language = language
        self.url = url
    }
}

/// The episode playing and the ones before and after it in viewing order.
public struct EpisodeNeighbours: Sendable, Hashable {
    public var current: EYZFlowEpisode?
    public var previous: EYZFlowEpisode?
    public var next: EYZFlowEpisode?

    public init(current: EYZFlowEpisode? = nil, previous: EYZFlowEpisode? = nil, next: EYZFlowEpisode? = nil) {
        self.current = current
        self.previous = previous
        self.next = next
    }
}

/// A season of episodes, for the panel's tabs; `season` nil when none has a
/// number.
public struct EpisodeSeason: Sendable, Hashable {
    public var season: Int?
    public var episodes: [EYZFlowEpisode]
}

public enum Episodes {
    /// The episodes in viewing order: season, then episode; unnumbered ones
    /// last, in their order.
    public static func sorted(_ list: [EYZFlowEpisode]) -> [EYZFlowEpisode] {
        func rank(_ n: Int?) -> Int { n ?? .max }
        return list.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            if rank(x.season) != rank(y.season) { return rank(x.season) < rank(y.season) }
            if rank(x.episode) != rank(y.episode) { return rank(x.episode) < rank(y.episode) }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// The episode playing (by catalogue entry, else by stream) and its
    /// neighbours in viewing order; all nil when it is not in the list.
    public static func neighbours(_ list: [EYZFlowEpisode], catalogueID: String?, streamID: String) -> EpisodeNeighbours {
        let ordered = sorted(list)
        var index = catalogueID.flatMap { id in ordered.firstIndex { $0.catalogueID == id } }
        if index == nil { index = ordered.firstIndex { $0.streamID == streamID } }
        guard let index else { return EpisodeNeighbours() }
        return EpisodeNeighbours(
            current: ordered[index],
            previous: index > 0 ? ordered[index - 1] : nil,
            next: index + 1 < ordered.count ? ordered[index + 1] : nil
        )
    }

    /// The episodes grouped by season, in order.
    public static func bySeason(_ list: [EYZFlowEpisode]) -> [EpisodeSeason] {
        var groups: [EpisodeSeason] = []
        for episode in sorted(list) {
            if let last = groups.indices.last, groups[last].season == episode.season {
                groups[last].episodes.append(episode)
            } else {
                groups.append(EpisodeSeason(season: episode.season, episodes: [episode]))
            }
        }
        return groups
    }

    /// An episode's title for the player: without the series title in front
    /// and the "S01E03" code behind ("Ballroom - S01E03" → ""); empty when
    /// nothing but those is left (the badge says enough).
    public static func cleanTitle(_ raw: String, seriesTitle: String?) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let series = seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !series.isEmpty,
           title.lowercased().hasPrefix(series.lowercased()) {
            title = String(title.dropFirst(series.count))
        }
        if let code = title.range(of: #"\s*[-–—:|]?\s*S\d{1,3}\s*E\d{1,4}\s*$"#, options: [.regularExpression, .caseInsensitive]) {
            title.removeSubrange(code)
        }
        if let lead = title.range(of: #"^\s*[-–—:|]\s*"#, options: .regularExpression) {
            title.removeSubrange(lead)
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - The content API

/// One content API episode (`catalogues/{series}/hierarchy`).
struct APIEpisode: Decodable {
    struct Localization: Decodable {
        var language_code: String?
        var title: String?
        var overview: String?
        var pitch: String?
    }
    struct Artwork: Decodable {
        var thumb_url: String?
        var url: String?
    }
    struct Recap: Decodable {
        var language: String?
        var url: String?
    }
    struct FullFilm: Decodable {
        var id: String?
        var season_recaps: [Recap]?
    }
    struct Offer: Decodable {
        var id: String?
        var availability: String?
        var full_film: FullFilm?
    }
    struct Progress: Decodable {
        var progress_seconds: Double?
        var completed: Bool?
    }

    var id: String?
    var title: String?
    var season_number: Int?
    var episode_number: Int?
    var runtime: Double?
    var localizations: [Localization]?
    var artworks: [Artwork]?
    var offers: [Offer]?
    var watch_progress: Progress?
}

extension EYZFlowEpisode {
    /// A content API episode, or nil without a playable full film. Text in
    /// `language` when it has it; the title cleaned of `seriesTitle` and its
    /// "S01E03" code.
    init?(api item: APIEpisode, language: String?, seriesTitle: String?) {
        let offers = item.offers ?? []
        let offer = offers.first { $0.full_film?.id?.isEmpty == false && $0.availability != "licence_ended" }
            ?? offers.first { $0.full_film?.id?.isEmpty == false }
        guard let id = item.id, !id.isEmpty, let streamID = offer?.full_film?.id else { return nil }
        let localizations = item.localizations ?? []
        let localization = localizations.first { RecapLanguage.matches($0.language_code, language) } ?? localizations.first
        let ownTitle = localization?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let description = (localization?.pitch.flatMap { $0.isEmpty ? nil : $0 } ?? localization?.overview ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let artwork = (item.artworks ?? []).lazy.compactMap { $0.thumb_url.nonEmpty ?? $0.url.nonEmpty }.first
        self.init(
            catalogueID: id,
            streamID: streamID,
            offerID: offer?.id.nonEmpty,
            season: item.season_number,
            episode: item.episode_number,
            title: Episodes.cleanTitle(ownTitle.isEmpty ? item.title ?? "" : ownTitle, seriesTitle: seriesTitle),
            description: description.isEmpty ? nil : description,
            image: artwork.flatMap(URL.init(string:)),
            duration: item.runtime.flatMap { $0 > 0 ? $0 * 60 : nil },
            progressSeconds: item.watch_progress?.progress_seconds,
            completed: item.watch_progress?.completed ?? false,
            seasonRecaps: (offer?.full_film?.season_recaps ?? []).compactMap { recap in
                guard let language = recap.language.nonEmpty, let url = recap.url.nonEmpty.flatMap(URL.init(string:)) else { return nil }
                return EpisodeSeasonRecap(language: language, url: url)
            }
        )
    }
}

extension Optional where Wrapped == String {
    fileprivate var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}

/// A series and its episodes, in viewing order.
public struct SeriesEpisodes: Sendable, Hashable {
    /// The series title in the wanted language, else its own.
    public var seriesTitle: String
    public var episodes: [EYZFlowEpisode]

    public init(seriesTitle: String, episodes: [EYZFlowEpisode]) {
        self.seriesTitle = seriesTitle
        self.episodes = episodes
    }
}

/// Reads a series' episodes from the EYZFlow content API.
public struct SeriesEpisodesLoader: Sendable {
    public let http: any HTTPClient
    public let endpoints: EYZFlowEndpoints
    public var timeout: Duration

    /// The pages of episodes read at most (100 each).
    public static let maxPages = 5

    public init(
        http: any HTTPClient = URLSessionHTTPClient(),
        endpoints: EYZFlowEndpoints = EYZFlowEndpoints(),
        timeout: Duration = .seconds(10)
    ) {
        self.http = http
        self.endpoints = endpoints
        self.timeout = timeout
    }

    private struct Detail: Decodable {
        struct Series: Decodable {
            var id: String?
            var title: String?
            var localizations: [APIEpisode.Localization]?
        }
        struct Context: Decodable { var series: Series? }
        var content_type: Int?
        var series_context: Context?
    }

    private struct Page: Decodable {
        var items: [APIEpisode]?
        var total: Int?
    }

    /// The series of the episode `catalogueID` and all its episodes, or nil
    /// when it is not an episode or cannot be read. With `authorization`
    /// (the viewer's) the episodes carry the viewer's watch progress; a token
    /// the storefront does not know (401) is dropped and the list read
    /// without it.
    public func load(storefrontID: String, catalogueID: String, authorization: String?, language: String?) async -> SeriesEpisodes? {
        var authorization = authorization.nonEmpty
        let base = "/v1/content/storefront/\(storefrontID.encodedURIComponent)/catalogues/"
        let lang = language.nonEmpty.map { "lang=\($0.encodedURIComponent)" }

        func get<T: Decodable>(_ path: String, as: T.Type) async -> T? {
            guard let url = try? endpoints.apiURL(base + path) else { return nil }
            func send(_ auth: String?) async -> (Data, HTTPURLResponse)? {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.timeoutInterval = timeout.inSecondsDouble
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                if let auth { request.setValue(auth, forHTTPHeaderField: "Authorization") }
                return try? await http.send(request)
            }
            var answer = await send(authorization)
            if answer?.1.statusCode == 401, authorization != nil {
                authorization = nil
                answer = await send(nil)
            }
            guard let (data, response) = answer, response.isSuccess else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }

        guard let detail = await get(catalogueID.encodedURIComponent + (lang.map { "?\($0)" } ?? ""), as: Detail.self),
              detail.content_type == 3,
              let series = detail.series_context?.series,
              let seriesID = series.id.nonEmpty else { return nil }
        let localized = (series.localizations ?? []).first { RecapLanguage.matches($0.language_code, language) }?
            .title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let seriesTitle = localized.nonEmpty ?? series.title ?? ""

        var items: [APIEpisode] = []
        for page in 1...Self.maxPages {
            let query = ["content_type=3", "limit=100", "page=\(page)", lang].compactMap { $0 }.joined(separator: "&")
            guard let result = await get("\(seriesID.encodedURIComponent)/hierarchy?\(query)", as: Page.self),
                  let pageItems = result.items else { break }
            items += pageItems
            if pageItems.isEmpty || items.count >= (result.total ?? 0) { break }
        }
        // Episode titles carry the series' own title ("Ballroom, danser pour
        // exister - S01E03"), not the localized one.
        let rawSeriesTitle = series.title ?? seriesTitle
        let episodes = items.compactMap { EYZFlowEpisode(api: $0, language: language, seriesTitle: rawSeriesTitle) }
        return episodes.isEmpty ? nil : SeriesEpisodes(seriesTitle: seriesTitle, episodes: Episodes.sorted(episodes))
    }
}

// MARK: - Texts

/// The episode controls' texts in the viewer's language (en, de, fr, nl;
/// English otherwise).
public struct EpisodeLabels: Sendable {
    public var nextEpisode: String
    public var episodes: String
    public var season: @Sendable (Int) -> String
    public var episode: @Sendable (Int) -> String
    public var nowPlaying: String
    public var minutes: @Sendable (Int) -> String
    public var close: String

    private static let all: [String: EpisodeLabels] = [
        "en": EpisodeLabels(
            nextEpisode: "Next episode", episodes: "Episodes", season: { "Season \($0)" }, episode: { "Episode \($0)" },
            nowPlaying: "Now playing", minutes: { "\($0) min" }, close: "Close"
        ),
        "de": EpisodeLabels(
            nextEpisode: "Nächste Folge", episodes: "Folgen", season: { "Staffel \($0)" }, episode: { "Folge \($0)" },
            nowPlaying: "Läuft gerade", minutes: { "\($0) Min." }, close: "Schließen"
        ),
        "fr": EpisodeLabels(
            nextEpisode: "Épisode suivant", episodes: "Épisodes", season: { "Saison \($0)" }, episode: { "Épisode \($0)" },
            nowPlaying: "En cours", minutes: { "\($0) min" }, close: "Fermer"
        ),
        "nl": EpisodeLabels(
            nextEpisode: "Volgende aflevering", episodes: "Afleveringen", season: { "Seizoen \($0)" },
            episode: { "Aflevering \($0)" }, nowPlaying: "Speelt nu", minutes: { "\($0) min" }, close: "Sluiten"
        ),
    ]

    /// The texts for `language`, else the device's language, else English.
    public static func `for`(_ language: String?) -> EpisodeLabels {
        let tag = language ?? Locale.preferredLanguages.first ?? "en"
        return all[RecapLanguage.normalize(tag)] ?? all["en"]!
    }
}
