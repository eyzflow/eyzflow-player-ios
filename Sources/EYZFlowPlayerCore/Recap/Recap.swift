import Foundation

// Recaps: a slideshow (image, title, text per slide) that catches the viewer
// up on the film so far, as in the web player (0.13.0). A stream publishes
// `{streamID}/recaps/index.json` on the stream CDN, listing one WebVTT file
// per language. The VTT is read here and never added to the player as a text
// track, or AVKit would offer it as subtitles.
//
// A cue's times are the slideshow's own clock. Its first line is the image
// path relative to the VTT, optionally with `#t=<seconds>`: the film moment
// the slide is about, and `&p=<1-3>`: how much it matters (3 = a turning
// point). The second line is the slide title, the rest its text.

/// One entry of `recaps/index.json`. `url` is relative to `recaps/`.
public struct RecapIndexEntry: Sendable, Hashable {
    public var language: String
    public var title: String?
    public var url: String
    public var slides: Int?
    public var duration: Double?

    public init(language: String, title: String? = nil, url: String, slides: Int? = nil, duration: Double? = nil) {
        self.language = language
        self.title = title
        self.url = url
        self.slides = slides
        self.duration = duration
    }
}

/// `recaps/index.json`: `{ "version": 1, "recaps": [...] }`.
public struct RecapIndex: Sendable, Hashable {
    public var recaps: [RecapIndexEntry]

    public init(recaps: [RecapIndexEntry]) {
        self.recaps = recaps
    }

    /// Nil for anything but version 1 with a `recaps` array. Entries without
    /// a `url` are left out.
    public init?(json data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["version"] as? NSNumber, version.doubleValue == 1,
              CFGetTypeID(version) != CFBooleanGetTypeID(),
              let list = object["recaps"] as? [Any] else { return nil }
        recaps = list.compactMap { item in
            guard let entry = item as? [String: Any],
                  let url = entry["url"] as? String, !url.isEmpty else { return nil }
            return RecapIndexEntry(
                language: entry["language"] as? String ?? "",
                title: entry["title"] as? String,
                url: url,
                slides: (entry["slides"] as? NSNumber)?.intValue,
                duration: (entry["duration"] as? NSNumber)?.doubleValue
            )
        }
    }
}

/// One slide of a recap.
public struct RecapSlide: Sendable, Hashable {
    /// Seconds on the slideshow clock.
    public var start: Double
    public var end: Double
    /// The image path as written in the VTT, without `#t`.
    public var image: String
    /// The image, resolved against the VTT's URL; nil until resolved.
    public var imageURL: URL?
    /// The film moment the slide is about, in seconds. A slide without `#t`
    /// takes the previous slide's (the first one 0).
    public var at: Double
    /// Whether `at` is the slide's own (`#t` in the file), not the previous
    /// slide's: only then can its moment be played.
    public var ownMoment: Bool
    /// How much the slide matters, 1–3 (3 = a turning point); nil when the
    /// file gives none (older files).
    public var priority: Int?
    /// The stream `at` is a moment of, when it is another one (`&s=`): a
    /// season recap's slide names its episode (EYF-542). Nil for the recap's
    /// own stream, and for a slide without its own `#t`.
    public var stream: String?
    public var title: String
    public var body: String

    public init(
        start: Double,
        end: Double,
        image: String,
        imageURL: URL? = nil,
        at: Double,
        ownMoment: Bool,
        priority: Int? = nil,
        stream: String? = nil,
        title: String,
        body: String
    ) {
        self.start = start
        self.end = end
        self.image = image
        self.imageURL = imageURL
        self.at = at
        self.ownMoment = ownMoment
        self.priority = priority
        self.stream = stream
        self.title = title
        self.body = body
    }

    /// How long the slide shows: its cue's length, else 7 seconds.
    public var seconds: Double {
        end > start ? end - start : RecapSlide.fallbackSeconds
    }

    /// Seconds a slide shows when its cue has no usable length.
    public static let fallbackSeconds: Double = 7
}

/// A parsed recap VTT.
public struct RecapDocument: Sendable, Hashable {
    /// From the VTT's NOTE header (`language:`), if any.
    public var language: String?
    /// From the VTT's NOTE header (`title:`), if any.
    public var title: String?
    public var slides: [RecapSlide]

    public init(language: String? = nil, title: String? = nil, slides: [RecapSlide] = []) {
        self.language = language
        self.title = title
        self.slides = slides
    }
}

/// A recap ready to show: slides with absolute image URLs.
public struct Recap: Sendable, Hashable {
    public var language: String?
    public var title: String?
    /// The VTT's URL.
    public var url: URL
    public var slides: [RecapSlide]

    public init(language: String?, title: String?, url: URL, slides: [RecapSlide]) {
        self.language = language
        self.title = title
        self.url = url
        self.slides = slides
    }
}

/// What the viewer opened or closed, for `onRecapOpen`.
public struct RecapOpening: Sendable, Hashable {
    public var language: String?
    public var title: String?
    /// How many slides show: those up to the viewer's position, at most 12.
    public var slides: Int
    /// The season recap (the episodes before), not the film's own.
    public var season: Bool

    public init(language: String?, title: String?, slides: Int, season: Bool = false) {
        self.language = language
        self.title = title
        self.slides = slides
        self.season = season
    }
}

public enum RecapVTT {
    /// "01:02:03.500", "02:03.500" or "02:03" → seconds; nil when it isn't
    /// a timestamp.
    public static func parseTimestamp(_ value: String) -> Double? {
        let text = value.trimmingCharacters(in: .whitespaces)
        var main = Substring(text)
        var fraction: Double = 0
        if let dot = text.firstIndex(where: { $0 == "." || $0 == "," }) {
            let digits = text[text.index(after: dot)...]
            guard (1...3).contains(digits.count), digits.allSatisfy(\.isASCIIDigit),
                  let ms = Double(digits.padding(toLength: 3, withPad: "0", startingAt: 0)) else { return nil }
            fraction = ms / 1000
            main = text[..<dot]
        }
        let parts = main.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }) else { return nil }
        // Minutes and seconds have one or two digits; hours any number.
        guard parts.suffix(2).allSatisfy({ $0.count <= 2 }) else { return nil }
        let numbers = parts.compactMap { Double($0) }
        guard numbers.count == parts.count else { return nil }
        let hours = numbers.count == 3 ? numbers[0] : 0
        return hours * 3600 + numbers[numbers.count - 2] * 60 + numbers[numbers.count - 1] + fraction
    }

    /// The image path, its `#t` film time, its `&p` priority and its `&s`
    /// stream (each nil without one). `#t=754` and `#t=754,760` both give
    /// 754; `p` counts only as 1, 2 or 3; `s` only as a stream id (a UUID,
    /// lower-cased).
    public static func splitImageRef(_ ref: String) -> (image: String, at: Double?, priority: Int?, stream: String?) {
        guard let hash = ref.firstIndex(of: "#") else { return (ref, nil, nil, nil) }
        let image = String(ref[..<hash])
        let fragment = ref[ref.index(after: hash)...]
        var at: Double?
        var priority: Int?
        var stream: String?
        var sawTime = false
        for pair in fragment.split(separator: "&", omittingEmptySubsequences: true) {
            if pair.hasPrefix("s="), stream == nil {
                let value = String(pair.dropFirst(2))
                if UUID(uuidString: value) != nil, value.count == 36 { stream = value.lowercased() }
            } else if pair.hasPrefix("p="), priority == nil {
                let value = pair.dropFirst(2)
                if value.count == 1, let p = Int(value), (1...3).contains(p) { priority = p }
            } else if pair.hasPrefix("t="), !sawTime {
                sawTime = true
                var raw = pair.dropFirst(2)
                if raw.hasPrefix("npt:") { raw = raw.dropFirst(4) }
                let value = String(raw.prefix { $0 != "," })
                guard !value.isEmpty else { continue }
                let seconds = value.contains(":") ? parseTimestamp(value) : Double(value)
                if let seconds, seconds.isFinite, seconds >= 0 { at = seconds }
            }
        }
        return (image, at, priority, stream)
    }

    /// Reads a recap VTT. Lenient about what WebVTT allows (BOM, CRLF, cue
    /// ids or none, cue settings, `mm:ss.mmm`); cues without an image line
    /// are skipped. Returns no slides for anything that isn't WebVTT.
    public static func parse(_ text: String) -> RecapDocument {
        var doc = RecapDocument()
        var normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") { normalized.removeFirst() }
        // Blocks are separated by lines that are empty or only blank.
        var blocks: [[String]] = []
        var current: [String] = []
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                if !current.isEmpty { blocks.append(current) }
                current = []
            } else {
                current.append(String(line))
            }
        }
        if !current.isEmpty { blocks.append(current) }
        guard let header = blocks.first?.first, header.hasPrefix("WEBVTT"),
              header.count == 6 || header.dropFirst(6).first == " " || header.dropFirst(6).first == "\t" else { return doc }

        var lastAt: Double = 0
        var slides: [(index: Int, slide: RecapSlide)] = []
        for block in blocks.dropFirst() {
            guard let first = block.first else { continue }
            if first == "NOTE" || first.hasPrefix("NOTE ") || first.hasPrefix("NOTE\t") {
                // The header: `key: value` lines, on the NOTE line itself or below it.
                let lines = [String(first.dropFirst(4))] + block.dropFirst()
                for line in lines {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard let colon = trimmed.firstIndex(of: ":") else { continue }
                    let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0 == "_" || $0 == "-" }) else { continue }
                    let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    guard !value.isEmpty else { continue }
                    if key == "language", doc.language == nil { doc.language = value }
                    if key == "title", doc.title == nil { doc.title = value }
                }
                continue
            }
            if ["STYLE", "REGION"].contains(where: { first == $0 || first.hasPrefix($0 + " ") || first.hasPrefix($0 + "\t") }) {
                continue
            }
            guard let timing = block.firstIndex(where: { $0.contains("-->") }), timing <= 1 else { continue }
            let halves = block[timing].components(separatedBy: "-->")
            guard halves.count >= 2,
                  let start = parseTimestamp(halves[0]),
                  let endText = halves[1].trimmingCharacters(in: .whitespaces)
                      .split(whereSeparator: { $0 == " " || $0 == "\t" }).first,
                  let end = parseTimestamp(String(endText)),
                  end > start else { continue }
            let payload = block[(timing + 1)...].map { $0.trimmingCharacters(in: .whitespaces) }
            guard let imageLine = payload.first, !imageLine.isEmpty else { continue }
            let ref = splitImageRef(imageLine)
            guard !ref.image.isEmpty else { continue }
            if let at = ref.at { lastAt = at }
            let slide = RecapSlide(
                start: start,
                end: end,
                image: ref.image,
                at: ref.at ?? lastAt,
                ownMoment: ref.at != nil,
                priority: ref.priority,
                // A slide without its own moment has no episode of its own.
                stream: ref.at != nil ? ref.stream : nil,
                title: payload.count > 1 ? payload[1] : "",
                body: payload.dropFirst(2).filter { !$0.isEmpty }.joined(separator: "\n")
            )
            slides.append((slides.count, slide))
        }
        // By start; the file's order breaks a tie.
        doc.slides = slides.sorted { $0.slide.start != $1.slide.start ? $0.slide.start < $1.slide.start : $0.index < $1.index }
            .map(\.slide)
        return doc
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}

// MARK: - Picking and resolving

public enum RecapLanguage {
    private static let iso639_2: [String: String] = [
        "deu": "de", "ger": "de", "eng": "en", "fra": "fr", "fre": "fr",
        "nld": "nl", "dut": "nl", "ita": "it", "spa": "es", "ara": "ar",
    ]

    /// The primary language subtag, lower case, two letters where the
    /// three-letter code is known: "de-DE" → "de", "pt_BR" → "pt", "ger" → "de".
    public static func normalize(_ tag: String) -> String {
        let primary = tag.trimmingCharacters(in: .whitespaces).lowercased()
            .split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        return iso639_2[primary] ?? primary
    }

    /// Whether a track's language is the wanted one, ignoring region and
    /// two/three-letter spelling. `und` matches nothing.
    public static func matches(_ language: String?, _ wanted: String?) -> Bool {
        guard let language, let wanted else { return false }
        let a = normalize(language)
        return !a.isEmpty && a != "und" && a == normalize(wanted)
    }

    /// The languages to look for, best first: the app's own (its subtitle
    /// language, then its audio language), then the device's.
    public static func wanted(_ preferred: String?..., device: [String] = Locale.preferredLanguages) -> [String] {
        (preferred.compactMap { $0 } + device).filter { !$0.isEmpty }
    }
}

extension RecapIndex {
    /// The entry to show: the first wanted language the stream has, else the
    /// first entry.
    public func pick(_ wanted: [String]) -> RecapIndexEntry? {
        for language in wanted {
            if let match = recaps.first(where: { RecapLanguage.matches($0.language, language) }) { return match }
        }
        return recaps.first
    }
}

extension RecapDocument {
    /// Resolves the image paths against the VTT's URL. The index entry's
    /// title wins over the file's.
    public func resolved(against vttURL: URL, entry: RecapIndexEntry? = nil) -> Recap {
        let entryTitle = entry?.title.flatMap { $0.isEmpty ? nil : $0 }
        return Recap(
            language: language ?? entry?.language,
            title: entryTitle ?? title,
            url: vttURL,
            slides: slides.map { slide in
                var slide = slide
                slide.imageURL = Recap.resolve(slide.image, against: vttURL)
                return slide
            }
        )
    }
}

extension Recap {
    /// Where a stream's recaps are listed.
    public static func indexURL(streamCDN: String, streamID: String) -> URL? {
        let origin = streamCDN.hasSuffix("/") ? String(streamCDN.dropLast()) : streamCDN
        return URL(string: "\(origin)/\(streamID.encodedURIComponent)/recaps/index.json")
    }

    /// `path` against `base`, as a browser resolves a relative URL. A path
    /// with characters a URL may not hold is percent-encoded first.
    static func resolve(_ path: String, against base: URL) -> URL? {
        if let url = URL(string: path, relativeTo: base) { return url.absoluteURL }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? path
        return URL(string: encoded, relativeTo: base)?.absoluteURL
    }

    /// From this film position on the recap is offered: the first slide's
    /// moment. Nil without slides.
    public var availableFrom: Double? { slides.map(\.at).min() }
}

// MARK: - Which slides show

/// The most slides a recap shows at once; a longer one is condensed.
public let recapMaxShown = 12
/// Every slide from this many seconds before the position stays when a recap
/// is condensed.
public let recapRecentSeconds: Double = 15 * 60

/// The slides the viewer has already seen the moment of: `at` at or before
/// `position`. No spoilers.
public func recapSlidesUpTo(_ slides: [RecapSlide], position: Double) -> [RecapSlide] {
    slides.filter { $0.at <= position + 0.5 }
}

/// The slides to show at `position`: those up to it, and when there are more
/// than `max`, `max` of them. Every slide from the last 15 minutes stays (only
/// the latest `max` if even those are more); the rest of the room goes to the
/// earlier slides that matter most (`priority`, missing counts as 1), the
/// later one winning a tie. They show in the recap's own (film) order.
public func condenseRecapSlides(
    _ slides: [RecapSlide],
    position: Double,
    max: Int = recapMaxShown,
    recentSeconds: Double = recapRecentSeconds
) -> [RecapSlide] {
    let shown = recapSlidesUpTo(slides, position: position)
    guard shown.count > max else { return shown }
    let indexed = Array(shown.enumerated())
    let recent = indexed.filter { $0.element.at >= position - recentSeconds }
    if recent.count >= max { return recent.suffix(max).map(\.element) }
    let earlier = indexed
        .filter { $0.element.at < position - recentSeconds }
        .sorted { a, b in
            let pa = a.element.priority ?? 1, pb = b.element.priority ?? 1
            if pa != pb { return pa > pb }
            if a.element.at != b.element.at { return a.element.at > b.element.at }
            return a.offset > b.offset
        }
        .prefix(max - recent.count)
    return (Array(earlier) + recent).sorted { $0.offset < $1.offset }.map(\.element)
}

// MARK: - Loading

/// Loads recaps from the stream CDN. Public, so an app can show its own
/// Recap button before playback with the same slides the player shows.
public struct RecapLoader: Sendable {
    public let http: any HTTPClient
    public let endpoints: EYZFlowEndpoints
    public var timeout: Duration

    public init(
        http: any HTTPClient = URLSessionHTTPClient(),
        endpoints: EYZFlowEndpoints = EYZFlowEndpoints(),
        timeout: Duration = .seconds(10)
    ) {
        self.http = http
        self.endpoints = endpoints
        self.timeout = timeout
    }

    /// The stream's recap in the best of `languages`, or nil. `url`: a recap
    /// VTT to read instead of the stream's `recaps/index.json`. Every failure
    /// (no index, 404, 403, offline, odd JSON, a VTT without slides) means
    /// "no recap" and stays silent.
    public func load(streamID: String, url: URL? = nil, languages: [String]) async -> Recap? {
        var vttURL = url
        var entry: RecapIndexEntry?
        if vttURL == nil {
            guard let indexURL = Recap.indexURL(streamCDN: endpoints.streamCDN, streamID: streamID),
                  let data = await get(indexURL),
                  let index = RecapIndex(json: data),
                  let picked = index.pick(languages) else { return nil }
            entry = picked
            vttURL = Recap.resolve(picked.url, against: indexURL)
        }
        guard let vttURL, let data = await get(vttURL) else { return nil }
        let recap = RecapVTT.parse(String(decoding: data, as: UTF8.self)).resolved(against: vttURL, entry: entry)
        return recap.slides.isEmpty ? nil : recap
    }

    private func get(_ url: URL) async -> Data? {
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout.inSecondsDouble
        guard let (data, response) = try? await http.send(request), response.statusCode == 200 else { return nil }
        return data
    }
}

/// A Recap button outside the player, e.g. beside "Continue watching" on an
/// app's film page: whether the film's recap is worth offering before
/// playback starts, by the same rules as the player's own button.
public struct RecapOfferBeforePlay: Sendable, Hashable {
    public var prominent: Bool
    /// How many slides the recap will show (at most 12).
    public var slides: Int
    public var language: String?
    public var title: String?
}

extension RecapLoader {
    /// The film's recap offer before playback, or nil. Fetches the recap only
    /// from 5 minutes in; any failure means no recap and stays silent.
    /// `languages`: as the player would pick them (see
    /// `RecapLanguage.wanted`).
    public func offerBeforePlay(
        streamID: String,
        position: Double,
        completed: Bool = false,
        lastWatchedAt: Date? = nil,
        url: URL? = nil,
        languages: [String] = RecapLanguage.wanted(),
        now: Date = Date()
    ) async -> RecapOfferBeforePlay? {
        guard !completed, position >= RecapOffer.minPosition else { return nil }
        guard let recap = await load(streamID: streamID, url: url, languages: languages) else { return nil }
        guard recapSlidesUpTo(recap.slides, position: position).count >= RecapOffer.minSlides else { return nil }
        return RecapOfferBeforePlay(
            prominent: RecapOffer.isLongBreak(lastWatchedAt, now: now),
            slides: condenseRecapSlides(recap.slides, position: position).count,
            language: recap.language,
            title: recap.title
        )
    }
}
