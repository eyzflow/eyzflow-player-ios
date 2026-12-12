import Foundation
import Testing
@testable import EYZFlowPlayerCore

private let masterURL = URL(string: "https://stream.eyzflow.com/abc/master.m3u8")!

/// Lowest first, as EYZFlow's packager writes it.
private let master = """
#EXTM3U
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-MEDIA:TYPE=AUDIO,URI="audio/de/index.m3u8",GROUP-ID="audio",LANGUAGE="de",NAME="Deutsch",DEFAULT=YES,AUTOSELECT=YES,CHANNELS="2"
#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="skd://key-id",KEYFORMAT="com.apple.streamingkeydelivery"

#EXT-X-STREAM-INF:BANDWIDTH=900000,AVERAGE-BANDWIDTH=25000000,CODECS="avc1.64001e,mp4a.40.2",RESOLUTION=640x360,AUDIO="audio"
video/360p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,AVERAGE-BANDWIDTH=2000000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720,AUDIO="audio"
video/720p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=6000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="audio"
video/1080p/index.m3u8

#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=200000,URI="video/360p/iframe.m3u8"
"""

/// The variant URIs in playlist order.
private func variantURIs(_ playlist: String) -> [String] {
    let lines = playlist.components(separatedBy: "\n")
    return lines.indices.compactMap { i in
        lines[i].hasPrefix("#EXT-X-STREAM-INF:") && i + 1 < lines.count ? lines[i + 1] : nil
    }
}

@Suite("Start variant (startBitrate)")
struct HLSStartVariantTests {
    @Test("a high startBitrate starts on the top quality, moved first")
    func topQuality() throws {
        let start = try #require(hlsStartVariant(master: master, url: masterURL, startBitrate: 20_000_000))
        #expect(start.bandwidth == 6_000_000)
        let playlist = try #require(start.playlist)
        #expect(variantURIs(playlist) == [
            "https://stream.eyzflow.com/abc/video/1080p/index.m3u8",
            "https://stream.eyzflow.com/abc/video/360p/index.m3u8",
            "https://stream.eyzflow.com/abc/video/720p/index.m3u8",
        ])
        // The variant's tag line moves with its URI.
        #expect(playlist.contains("RESOLUTION=1920x1080,AUDIO=\"audio\"\nhttps://stream.eyzflow.com/abc/video/1080p/index.m3u8"))
        #expect(playlist.hasPrefix("#EXTM3U\n#EXT-X-INDEPENDENT-SEGMENTS\n"))
    }

    @Test("starts on the highest quality at or below startBitrate; AVERAGE-BANDWIDTH is not BANDWIDTH")
    func atOrBelow() throws {
        #expect(hlsStartVariant(master: master, url: masterURL, startBitrate: 3_000_000)?.bandwidth == 2_800_000)
        #expect(hlsStartVariant(master: master, url: masterURL, startBitrate: 2_800_000)?.bandwidth == 2_800_000)
        #expect(hlsStartVariant(master: master, url: masterURL, startBitrate: 6_000_000)?.bandwidth == 6_000_000)
    }

    @Test("below every quality: the lowest, which already comes first, so the playlist stays")
    func lowest() throws {
        let start = try #require(hlsStartVariant(master: master, url: masterURL, startBitrate: 100_000))
        #expect(start.bandwidth == 900_000)
        #expect(start.playlist == nil)
    }

    @Test("every URI becomes absolute, keys stay as they are")
    func absoluteURIs() throws {
        let playlist = try #require(hlsStartVariant(master: master, url: masterURL, startBitrate: 20_000_000)?.playlist)
        #expect(playlist.contains("URI=\"https://stream.eyzflow.com/abc/audio/de/index.m3u8\""))
        #expect(playlist.contains("URI=\"https://stream.eyzflow.com/abc/video/360p/iframe.m3u8\""))
        #expect(playlist.contains("URI=\"skd://key-id\""))
        #expect(!playlist.contains("\nvideo/"))
    }

    @Test("Windows line endings and absolute URIs")
    func crlf() throws {
        let crlf = "#EXTM3U\r\n#EXT-X-STREAM-INF:BANDWIDTH=1000\r\nhttps://cdn.example/low.m3u8\r\n#EXT-X-STREAM-INF:BANDWIDTH=5000\r\nhttps://cdn.example/high.m3u8\r\n"
        let playlist = try #require(hlsStartVariant(master: crlf, url: masterURL, startBitrate: 9000)?.playlist)
        #expect(variantURIs(playlist) == ["https://cdn.example/high.m3u8", "https://cdn.example/low.m3u8"])
    }

    @Test("no variants: nothing to do")
    func noVariants() {
        #expect(hlsStartVariant(master: "#EXTM3U\n#EXTINF:6,\nseg1.m4s\n", url: masterURL, startBitrate: 1) == nil)
        #expect(hlsStartVariant(master: "", url: masterURL, startBitrate: 1) == nil)
    }

    @Test("startBitrate: positive and finite, rounded")
    func valid() {
        #expect(validStartBitrate(20_000_000) == 20_000_000)
        #expect(validStartBitrate(2_500_000.6) == 2_500_001)
        #expect(validStartBitrate(nil) == nil)
        #expect(validStartBitrate(0) == nil)
        #expect(validStartBitrate(-5) == nil)
        #expect(validStartBitrate(.nan) == nil)
        #expect(validStartBitrate(.infinity) == nil)
    }

    @Test("loads the master; a failed load leaves AVPlayer's own start")
    func load() async {
        let http = FakeHTTPClient { request in
            request.url.path == "/abc/master.m3u8" ? FakeResponse(200, master) : FakeResponse(404)
        }
        let start = await loadHLSStartVariant(http: http, master: masterURL, startBitrate: 20_000_000)
        #expect(start?.bandwidth == 6_000_000)
        let missing = await loadHLSStartVariant(
            http: http, master: URL(string: "https://stream.eyzflow.com/nope/master.m3u8")!, startBitrate: 20_000_000
        )
        #expect(missing == nil)
        let offline = FakeHTTPClient { _ in throw Offline() }
        #expect(await loadHLSStartVariant(http: offline, master: masterURL, startBitrate: 20_000_000) == nil)
    }
}

@Suite("PlayerConfig startBitrate")
struct PlayerConfigStartBitrateTests {
    @Test("read from the remote config, invalid values ignored")
    func remote() {
        #expect(PlayerConfig.defaults.startBitrate == nil)
        #expect(PlayerConfig(json: ["startBitrate": 20_000_000]).startBitrate == 20_000_000)
        #expect(PlayerConfig(json: ["startBitrate": .double(2_500_000.4)]).startBitrate == 2_500_000)
        #expect(PlayerConfig(json: ["startBitrate": 0]).startBitrate == nil)
        #expect(PlayerConfig(json: ["startBitrate": "fast"]).startBitrate == nil)
    }

    @Test("written back to JSON, and the inline config wins")
    func jsonAndMerge() {
        let remote = PlayerConfig(json: ["startBitrate": 8_000_000])
        #expect(remote.json.objectValue?["startBitrate"] == .int(8_000_000))
        #expect(PlayerConfig.defaults.json.objectValue?["startBitrate"] == nil)
        #expect(remote.merged(with: PlayerConfigOverride(startBitrate: 20_000_000)).startBitrate == 20_000_000)
        #expect(remote.merged(with: PlayerConfigOverride()).startBitrate == 8_000_000)
    }

    @Test("IMA's ad bitrate is startBitrate in kbit/s")
    func imaAdBitrateIsStartBitrateInKbps() {
        #expect(imaAdBitrateKbps(20_000_000) == 20_000)
        #expect(imaAdBitrateKbps(2_500_400) == 2_500)
        #expect(imaAdBitrateKbps(400) == 1)
    }

    @Test("without a valid startBitrate, IMA picks the ad file itself")
    func imaAdBitrateIsLeftToIMAWithoutAValidValue() {
        for value in [nil, 0, -1, Double.nan] as [Double?] {
            #expect(imaAdBitrateKbps(value) == nil)
        }
    }

    @Test("with maxHeight (the recap's 720p), a high startBitrate starts on the tallest variant within it")
    func maxHeightCapsTheStart() throws {
        let start = try #require(hlsStartVariant(master: master, url: masterURL, startBitrate: 20_000_000, maxHeight: 720))
        #expect(start.bandwidth == 2_800_000)
        #expect(variantURIs(try #require(start.playlist)).first == "https://stream.eyzflow.com/abc/video/720p/index.m3u8")
        // Below the limit, startBitrate still decides.
        #expect(hlsStartVariant(master: master, url: masterURL, startBitrate: 1_000_000, maxHeight: 720)?.bandwidth == 900_000)
    }

    @Test("when every variant is taller than maxHeight, the limit is ignored")
    func maxHeightBelowEveryVariant() {
        #expect(hlsStartVariant(master: master, url: masterURL, startBitrate: 20_000_000, maxHeight: 240)?.bandwidth == 6_000_000)
    }

    @Test("with a floor (keepStartQuality), variants below that share of the start one are left out")
    func floorLeavesLowVariantsOut() throws {
        let start = try #require(hlsStartVariant(master: master, url: masterURL, startBitrate: 20_000_000, floor: startQualityFloor))
        #expect(start.bandwidth == 6_000_000)
        let playlist = try #require(start.playlist)
        // 2.8 and 0.9 Mbit/s are below half of 6: only the start variant stays.
        #expect(variantURIs(playlist) == ["https://stream.eyzflow.com/abc/video/1080p/index.m3u8"])
        // Audio, keys and I-frame playlists stay.
        #expect(playlist.contains("URI=\"https://stream.eyzflow.com/abc/audio/de/index.m3u8\""))
        #expect(playlist.contains("#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI=\"skd://key-id\""))
        #expect(playlist.contains("#EXT-X-I-FRAME-STREAM-INF"))
    }

    @Test("a floor keeps the variants at or above it, the start one first")
    func floorKeepsHigherVariants() throws {
        let start = try #require(hlsStartVariant(master: master, url: masterURL, startBitrate: 3_000_000, floor: 0.3))
        #expect(start.bandwidth == 2_800_000)
        #expect(variantURIs(try #require(start.playlist)) == [
            "https://stream.eyzflow.com/abc/video/720p/index.m3u8",
            "https://stream.eyzflow.com/abc/video/360p/index.m3u8",
            "https://stream.eyzflow.com/abc/video/1080p/index.m3u8",
        ])
    }

    @Test("a floor with nothing below the start variant changes nothing")
    func floorOnLowestStart() {
        // The lowest variant is first and nothing is below it: the original plays.
        #expect(hlsStartVariant(master: master, url: masterURL, startBitrate: 100_000, floor: startQualityFloor)?.playlist == nil)
    }

    @Test("a floor that leaves variants out serves a playlist even when the start variant is already first")
    func floorWithStartAlreadyFirst() throws {
        let topFirst = master
            .replacingOccurrences(of: "video/360p/index.m3u8", with: "TMP")
            .replacingOccurrences(of: "BANDWIDTH=900000,AVERAGE-BANDWIDTH=25000000", with: "BANDWIDTH=9000000")
        let start = try #require(hlsStartVariant(master: topFirst, url: masterURL, startBitrate: 20_000_000, floor: startQualityFloor))
        #expect(start.bandwidth == 9_000_000)
        #expect(variantURIs(try #require(start.playlist)) == [
            "https://stream.eyzflow.com/abc/TMP",
            "https://stream.eyzflow.com/abc/video/1080p/index.m3u8",
        ])
    }
}

@Suite("PlayerConfig keepStartQuality")
struct PlayerConfigKeepStartQualityTests {
    @Test("read from the backend's JSON; off when missing or mistyped")
    func readsJSON() {
        #expect(PlayerConfig.defaults.keepStartQuality == false)
        #expect(PlayerConfig(json: ["keepStartQuality": true]).keepStartQuality)
        #expect(PlayerConfig(json: ["keepStartQuality": "yes"]).keepStartQuality == false)
        #expect(PlayerConfig.defaults.json.objectValue?["keepStartQuality"] == nil)
        #expect(PlayerConfig(keepStartQuality: true).json.objectValue?["keepStartQuality"] == .bool(true))
    }

    @Test("the inline config wins over the remote one, either way")
    func inlineWins() {
        let remote = PlayerConfig(json: ["keepStartQuality": true])
        #expect(remote.merged(with: PlayerConfigOverride()).keepStartQuality)
        #expect(remote.merged(with: PlayerConfigOverride(keepStartQuality: false)).keepStartQuality == false)
        #expect(PlayerConfig.defaults.merged(with: PlayerConfigOverride(keepStartQuality: true)).keepStartQuality)
    }
}
