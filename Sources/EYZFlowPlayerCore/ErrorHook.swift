/// Receives an error the player handled on its own, with what it was doing
/// (`what`, e.g. `licence check failed`). See ``onEYZFlowPlayerError``.
public typealias EYZFlowPlayerErrorHandler = @MainActor (_ what: String, _ error: any Error) -> Void

/// Set by the host app to send the player's handled errors to its crash
/// reporter. `error` is raw: it can hold stream or licence URLs with tokens
/// in their queries, so redact it before it leaves the device. Called on the
/// main actor.
@MainActor public var onEYZFlowPlayerError: EYZFlowPlayerErrorHandler?

/// A native playback failure that AVFoundation gave only as text.
public struct EYZFlowPlaybackFailure: Error, CustomStringConvertible {
    public let message: String
    public init(message: String) { self.message = message }
    public var description: String { message }
}

@MainActor func reportPlayerError(_ what: String, _ error: any Error) {
    onEYZFlowPlayerError?(what, error)
}
