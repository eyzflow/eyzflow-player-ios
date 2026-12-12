import AVFoundation
import EYZFlowPlayerCore

/// Serves AVPlayer the master playlist with the start variant first
/// (`HLSStartVariant`, EYF-1003), under the stream's URL with a scheme of its
/// own. Only the master playlist comes from here: its URIs are absolute, so
/// media playlists, segments and FairPlay keys load as they always do.
final class StartPlaylistLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "eyzflow-start"
    static let queue = DispatchQueue(label: "com.eyzflow.player.start-playlist")

    /// The URL the asset opens.
    let url: URL
    private let playlist: Data

    init?(master: URL, playlist: String) {
        guard var components = URLComponents(url: master, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = Self.scheme
        guard let url = components.url else { return nil }
        self.url = url
        self.playlist = Data(playlist.utf8)
    }

    /// An asset that plays the reordered playlist. The asset holds its
    /// resource loader delegate weakly: keep this loader while it plays.
    func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: Self.queue)
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard loadingRequest.request.url == url else { return false }
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(playlist.count)
            info.isByteRangeAccessSupported = false
        }
        if let dataRequest = loadingRequest.dataRequest {
            let start = min(max(Int(dataRequest.requestedOffset), 0), playlist.count)
            let end = dataRequest.requestsAllDataToEndOfResource
                ? playlist.count
                : min(start + dataRequest.requestedLength, playlist.count)
            dataRequest.respond(with: playlist.subdata(in: start..<end))
        }
        loadingRequest.finishLoading()
        return true
    }
}
