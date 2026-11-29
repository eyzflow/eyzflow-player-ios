#if os(iOS) || os(tvOS)
import AVFoundation
import EYZFlowPlayerCore

@MainActor
extension AVPlayerItem {
    private func language(of option: AVMediaSelectionOption) -> String? {
        option.extendedLanguageTag ?? option.locale?.identifier
    }

    func castTracks(audioGroup: AVMediaSelectionGroup?, subtitleGroup: AVMediaSelectionGroup?) -> CastTrackSelection {
        let selection = currentMediaSelection
        var tracks = CastTrackSelection()
        if let audioGroup, let audio = selection.selectedMediaOption(in: audioGroup) {
            tracks.audioLanguage = language(of: audio)
        }
        if let subtitleGroup {
            if let text = selection.selectedMediaOption(in: subtitleGroup) {
                if let tag = language(of: text) { tracks.subtitles = .language(tag) }
            } else {
                tracks.subtitles = .off
            }
        }
        return tracks
    }

    /// The app's audio and subtitle languages (`EYZFlowPlayerOptions`), each
    /// when the stream has it; otherwise AVPlayer's own pick stays.
    /// Subtitles take a full track over a forced-only one.
    func selectPreferredLanguages(audio: String?, subtitles: String?,
                                  audioGroup: AVMediaSelectionGroup?, subtitleGroup: AVMediaSelectionGroup?) {
        if let audio, let audioGroup { selectAudio(audio, in: audioGroup) }
        if let subtitles, let subtitleGroup {
            let matching = subtitleGroup.options.filter { CastTrackSelection.matches(subtitles, language(of: $0)) }
            let full = matching.first { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
            if let option = full ?? matching.first { select(option, in: subtitleGroup) }
        }
    }

    /// Selects the audio option in `language`, if the stream has one and it
    /// is not already playing. Returns whether the selection changed.
    @discardableResult
    func selectAudio(_ language: String, in group: AVMediaSelectionGroup) -> Bool {
        if let current = currentMediaSelection.selectedMediaOption(in: group),
           CastTrackSelection.matches(language, self.language(of: current)) { return false }
        guard let option = group.options.first(where: { CastTrackSelection.matches(language, self.language(of: $0)) })
        else { return false }
        select(option, in: group)
        return true
    }

    func restoreCastTracks(_ tracks: CastTrackSelection, audioGroup: AVMediaSelectionGroup?, subtitleGroup: AVMediaSelectionGroup?) {
        func select(_ tag: String?, in group: AVMediaSelectionGroup?) {
            guard let tag, let group else { return }
            if let current = currentMediaSelection.selectedMediaOption(in: group),
               CastTrackSelection.matches(tag, language(of: current)) { return }
            if let option = group.options.first(where: { CastTrackSelection.matches(tag, language(of: $0)) }) {
                self.select(option, in: group)
            }
        }
        select(tracks.audioLanguage, in: audioGroup)
        switch tracks.subtitles {
        case .unspecified: break
        case .off:
            if let subtitleGroup { self.select(nil, in: subtitleGroup) }
        case .language(let tag): select(tag, in: subtitleGroup)
        }
    }
}
#endif
