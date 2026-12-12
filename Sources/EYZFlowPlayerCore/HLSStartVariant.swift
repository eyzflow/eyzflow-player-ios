import Foundation

/// `startBitrate` as the player uses it: a positive, finite number of bits per
/// second, rounded; nil when missing or not usable.
public func validStartBitrate(_ value: Double?) -> Int? {
    guard let value, value.isFinite, value >= 1, value < Double(Int.max) else { return nil }
    return Int(value.rounded())
}

/// The ad bitrate IMA should pick for `startBitrate` (bits per second), in
/// kbit/s (`IMAAdsRenderingSettings.bitrate`), or nil to leave the choice to
/// IMA. IMA plays the ad's media file at or below it, or the closest one when
/// none is, so ads start at the same quality as the content (EYF-1003).
public func imaAdBitrateKbps(_ startBitrate: Double?) -> Int? {
    guard let bitrate = validStartBitrate(startBitrate) else { return nil }
    return max(1, Int((Double(bitrate) / 1000).rounded()))
}

/// Where AVPlayer starts a stream for a `startBitrate` (EYF-1003).
///
/// AVPlayer has no starting bitrate: with `startsOnFirstEligibleVariant` it
/// starts on the first variant of the master playlist, and EYZFlow's master
/// playlists list the lowest quality first. So the player moves the variant
/// to start on to the top: the highest one at or below `startBitrate`, or the
/// lowest when all are above it. Quality still adapts after the start.
public struct HLSStartVariant: Sendable, Hashable {
    /// The `BANDWIDTH` of the variant playback starts on.
    public let bandwidth: Int
    /// The master playlist with that variant first and every URI absolute
    /// (it is served from another URL); nil when it already comes first, so
    /// the original playlist plays as it is.
    public let playlist: String?
}

/// `keepStartQuality`'s floor: qualities below half of the start one are
/// left out of the start playlist.
public let startQualityFloor = 0.5

/// How long a floored start may wait for data before the full playlist
/// takes over.
public let startFloorPatience: Duration = .seconds(3)

/// The start variant for `startBitrate` in `master`, loaded from `url`; nil
/// when the playlist has no variants. With `maxHeight`, variants taller than
/// it (by `RESOLUTION`) are left out of the choice, unless none is that low.
///
/// With `floor` (a fraction of the start variant's `BANDWIDTH`, e.g. 0.5),
/// variants below it are left out of the playlist: AVPlayer drops from the
/// first variant after its first, latency-bound reading, and without them
/// it cannot start lower. It cannot go lower for the rest of playback either.
public func hlsStartVariant(
    master: String,
    url: URL,
    startBitrate: Int,
    maxHeight: Int? = nil,
    floor: Double? = nil
) -> HLSStartVariant? {
    var lines = master.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }

    // Each variant: its #EXT-X-STREAM-INF line up to and with its URI line.
    var variants: [(range: ClosedRange<Int>, bandwidth: Int, height: Int?)] = []
    var index = 0
    while index < lines.count {
        let line = lines[index]
        guard line.hasPrefix("#EXT-X-STREAM-INF:") else {
            index += 1
            continue
        }
        var uriIndex = index + 1
        while uriIndex < lines.count, lines[uriIndex].isEmpty || lines[uriIndex].hasPrefix("#") {
            uriIndex += 1
        }
        guard uriIndex < lines.count,
              let bandwidth = hlsAttribute("BANDWIDTH", in: line).flatMap({ Int($0) }) else {
            index = uriIndex + 1
            continue
        }
        let height = hlsAttribute("RESOLUTION", in: line)
            .flatMap { $0.split(separator: "x").last }
            .flatMap { Int($0) }
        variants.append((index...uriIndex, bandwidth, height))
        index = uriIndex + 1
    }
    guard !variants.isEmpty else { return nil }

    func fits(_ i: Int) -> Bool {
        guard let maxHeight, let height = variants[i].height else { return true }
        return height <= maxHeight
    }
    let candidates = variants.indices.contains(where: fits) ? variants.indices.filter(fits) : Array(variants.indices)
    let atOrBelow = candidates.filter { variants[$0].bandwidth <= startBitrate }
    let chosen = atOrBelow.max { variants[$0].bandwidth < variants[$1].bandwidth }
        ?? candidates.min { variants[$0].bandwidth < variants[$1].bandwidth }!
    let bandwidth = variants[chosen].bandwidth
    let dropped = floor.map { fraction in
        variants.indices.filter { Double(variants[$0].bandwidth) < Double(bandwidth) * fraction }
    } ?? []
    guard chosen != 0 || !dropped.isEmpty else { return HLSStartVariant(bandwidth: bandwidth, playlist: nil) }

    // Absolute URIs: the playlist is served from another URL than `url`.
    for i in lines.indices {
        let line = lines[i]
        if line.isEmpty { continue }
        if line.hasPrefix("#") {
            lines[i] = absolutizingURIAttribute(line, base: url)
        } else {
            lines[i] = URL(string: line, relativeTo: url)?.absoluteString ?? line
        }
    }

    let moved = Array(lines[variants[chosen].range])
    // Later ranges first, so the earlier ones keep their place.
    for i in ([chosen] + dropped).sorted(by: { variants[$0].range.lowerBound > variants[$1].range.lowerBound }) {
        lines.removeSubrange(variants[i].range)
    }
    lines.insert(contentsOf: moved, at: variants[0].range.lowerBound)
    return HLSStartVariant(bandwidth: bandwidth, playlist: lines.joined(separator: "\n"))
}

/// An attribute's value in an HLS tag line (quotes removed), e.g.
/// `BANDWIDTH` in `#EXT-X-STREAM-INF:BANDWIDTH=800000,…`. Commas inside quotes
/// don't split, and `AVERAGE-BANDWIDTH` is not `BANDWIDTH`.
func hlsAttribute(_ name: String, in line: String) -> String? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    var attributes: [Substring] = []
    var start = line.index(after: colon)
    var quoted = false
    var i = start
    while i < line.endIndex {
        let c = line[i]
        if c == "\"" { quoted.toggle() }
        if c == ",", !quoted {
            attributes.append(line[start..<i])
            start = line.index(after: i)
        }
        i = line.index(after: i)
    }
    attributes.append(line[start..<line.endIndex])
    for attribute in attributes {
        guard let eq = attribute.firstIndex(of: "=") else { continue }
        guard attribute[attribute.startIndex..<eq].trimmingCharacters(in: .whitespaces) == name else { continue }
        var value = attribute[attribute.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = String(value.dropFirst().dropLast()) }
        return value
    }
    return nil
}

/// `line` with its `URI="…"` attribute made absolute against `base`.
private func absolutizingURIAttribute(_ line: String, base: URL) -> String {
    guard let start = line.range(of: "URI=\"") else { return line }
    let valueStart = start.upperBound
    guard let end = line[valueStart...].firstIndex(of: "\"") else { return line }
    let value = String(line[valueStart..<end])
    guard let absolute = URL(string: value, relativeTo: base)?.absoluteString, absolute != value else { return line }
    return line.replacingCharacters(in: valueStart..<end, with: absolute)
}

/// Loads the master playlist at `master` and works out its start variant for
/// `startBitrate`; nil when it can't be loaded in time or has no variants,
/// and then playback starts as AVPlayer would.
public func loadHLSStartVariant(
    http: any HTTPClient = URLSessionHTTPClient(),
    master: URL,
    startBitrate: Int,
    maxHeight: Int? = nil,
    floor: Double? = nil,
    timeout: Duration = .seconds(3)
) async -> HLSStartVariant? {
    var request = URLRequest(url: master)
    request.httpMethod = "GET"
    request.timeoutInterval = timeout.inSecondsDouble
    guard let (data, response) = try? await http.send(request), response.statusCode == 200 else { return nil }
    return hlsStartVariant(
        master: String(decoding: data, as: UTF8.self),
        url: master,
        startBitrate: startBitrate,
        maxHeight: maxHeight,
        floor: floor
    )
}
