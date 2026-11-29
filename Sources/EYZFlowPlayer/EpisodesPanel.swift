#if os(iOS) || os(tvOS)
import EYZFlowPlayerCore
import SwiftUI
import UIKit

/// The Episodes panel (EYF-557): over the right of the player while the film
/// plays on, with the series' seasons as tabs and each episode's picture,
/// number, title, length, the viewer's progress and a line of its story. The
/// episode playing is marked.
///
/// iPhone and iPad: a tap picks, the close button or a tap beside it closes.
/// Apple TV: the focus starts on the episode playing, up and down move
/// through the episodes, up from the first reaches the season tabs, Select
/// picks and Menu closes.
struct EpisodesPanelView: View {
    let episodes: [EYZFlowEpisode]
    let currentID: String?
    let seriesTitle: String?
    let labels: EpisodeLabels
    let accent: Color
    let onSelect: (EYZFlowEpisode) -> Void
    let onClose: () -> Void

    @State private var season: Int?
    @State private var seasonPicked = false
    @FocusState private var focus: EpisodesFocus?

    private var seasons: [EpisodeSeason] { Episodes.bySeason(episodes) }
    private var shown: EpisodeSeason? {
        let all = seasons
        if seasonPicked { return all.first { $0.season == season } ?? all.first }
        let current = episodes.first { $0.catalogueID == currentID }
        return all.first { $0.season == current?.season } ?? all.first
    }

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                // Beside the panel: a tap closes it (iPhone, iPad).
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .accessibilityHidden(true)
                panel
                    .frame(width: min(Metrics.width, geometry.size.width * Metrics.maxShare))
            }
        }
        .ignoresSafeArea()
        #if os(tvOS)
        .onExitCommand(perform: onClose)
        #endif
        .onAppear {
            // The episode playing has the focus (Apple TV) and is scrolled to.
            focus = .episode(currentID ?? shown?.episodes.first?.catalogueID ?? "")
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            header
            if seasons.count > 1 { seasonTabs }
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Metrics.rowGap) {
                        ForEach(shown?.episodes ?? []) { episode in
                            row(episode).id(episode.catalogueID)
                        }
                    }
                    .padding(.vertical, Metrics.focusRoom)
                    .padding(.horizontal, Metrics.focusRoom)
                }
                .onAppear {
                    if let currentID { scroller.scrollTo(currentID, anchor: .center) }
                }
                .onChange(of: shown?.season) { _ in
                    if let first = shown?.episodes.first { scroller.scrollTo(first.catalogueID, anchor: .top) }
                }
            }
        }
        .padding(.top, Metrics.top)
        .padding(.horizontal, Metrics.side - Metrics.focusRoom)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.08).opacity(0.96))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(labels.episodes)
        .accessibilityAddTraits(.isModal)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                if let seriesTitle, !seriesTitle.isEmpty {
                    Text(seriesTitle)
                        .font(Metrics.seriesFont)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Text(labels.episodes)
                    .font(Metrics.titleFont)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            #if os(iOS)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.white.opacity(0.14)))
            }
            .accessibilityLabel(labels.close)
            #endif
        }
        .padding(.horizontal, Metrics.focusRoom)
    }

    private var seasonTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.tabGap) {
                ForEach(seasons, id: \.season) { group in
                    let selected = group.season == shown?.season
                    Button {
                        season = group.season
                        seasonPicked = true
                    } label: {
                        Text(group.season.map(labels.season) ?? labels.episodes)
                            .font(Metrics.tabFont)
                            .padding(.horizontal, Metrics.tabPadding)
                            .padding(.vertical, Metrics.tabPadding / 2)
                            .foregroundStyle(selected ? .black : .white)
                            .background(Capsule().fill(selected ? Color.white : Color.white.opacity(0.12)))
                    }
                    .buttonStyle(TabButtonStyle())
                    .focused($focus, equals: .season(group.season ?? -1))
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            .padding(Metrics.focusRoom)
        }
    }

    private func row(_ episode: EYZFlowEpisode) -> some View {
        let isCurrent = episode.catalogueID == currentID
        let title = episode.displayTitle(labels)
        return Button {
            if isCurrent { onClose() } else { onSelect(episode) }
        } label: {
            HStack(alignment: .top, spacing: Metrics.gap) {
                picture(episode, isCurrent: isCurrent)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if !episode.badge.isEmpty {
                            Text(episode.badge).fontWeight(.semibold)
                        }
                        if let duration = episode.duration {
                            Text(labels.minutes(Int((duration / 60).rounded())))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        if isCurrent {
                            Text(labels.nowPlaying)
                                .fontWeight(.semibold)
                                .foregroundStyle(accent)
                        }
                    }
                    .font(Metrics.metaFont)
                    if !title.isEmpty {
                        Text(title)
                            .font(Metrics.nameFont)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                    }
                    if let description = episode.description {
                        Text(description)
                            .font(Metrics.descriptionFont)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(Metrics.descriptionLines)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
            }
            .padding(Metrics.rowPadding)
            .background(
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .fill(isCurrent ? Color.white.opacity(0.1) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .focused($focus, equals: .episode(episode.catalogueID))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
    }

    private func picture(_ episode: EYZFlowEpisode, isCurrent: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.white.opacity(0.08)
            if let image = episode.image {
                AsyncImage(url: image) { phase in
                    if let picture = phase.image { picture.resizable().aspectRatio(contentMode: .fill) }
                }
            }
            if !isCurrent {
                Image(systemName: "play.fill")
                    .font(.system(size: Metrics.playIcon, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(Metrics.playIcon * 0.6)
                    .background(Circle().fill(.black.opacity(0.45)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if episode.progress > 0 {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.3))
                        Rectangle().fill(accent).frame(width: bar.size.width * episode.progress)
                    }
                }
                .frame(height: Metrics.progressHeight)
            }
        }
        .frame(width: Metrics.pictureWidth, height: Metrics.pictureWidth * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radius * 0.7, style: .continuous))
        .accessibilityHidden(true)
    }
}

enum EpisodesFocus: Hashable {
    case season(Int)
    case episode(String)
}

/// A row: lifted and lit on Apple TV when focused, dimmed while pressed.
private struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusLift(pressed: configuration.isPressed) { configuration.label }
    }
}

/// A season tab: the same, smaller.
private struct TabButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusLift(pressed: configuration.isPressed, scale: 1.08) { configuration.label }
    }
}

private struct FocusLift<Label: View>: View {
    let pressed: Bool
    var scale: CGFloat = 1.03
    @ViewBuilder let label: () -> Label
    @Environment(\.isFocused) private var focused

    var body: some View {
        label()
            #if os(tvOS)
            .background(
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .fill(Color.white.opacity(focused ? 0.18 : 0))
            )
            .scaleEffect(focused ? scale : 1)
            .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 16, y: 8)
            .animation(.easeOut(duration: 0.15), value: focused)
            #endif
            .opacity(pressed ? 0.7 : 1)
    }
}

/// Sizes for a phone or tablet, and for a TV seen from the sofa.
private enum Metrics {
    #if os(tvOS)
    static let width: CGFloat = 860
    static let maxShare: CGFloat = 0.5
    static let top: CGFloat = 70
    static let side: CGFloat = 60
    static let gap: CGFloat = 28
    static let rowGap: CGFloat = 18
    static let rowPadding: CGFloat = 14
    static let focusRoom: CGFloat = 24
    static let pictureWidth: CGFloat = 300
    static let radius: CGFloat = 16
    static let playIcon: CGFloat = 22
    static let progressHeight: CGFloat = 6
    static let tabGap: CGFloat = 16
    static let tabPadding: CGFloat = 24
    static let descriptionLines = 3
    static let seriesFont = Font.system(size: 26, weight: .medium)
    static let titleFont = Font.system(size: 48, weight: .bold)
    static let tabFont = Font.system(size: 26, weight: .semibold)
    static let metaFont = Font.system(size: 22)
    static let nameFont = Font.system(size: 30, weight: .semibold)
    static let descriptionFont = Font.system(size: 22)
    #else
    static let width: CGFloat = 440
    static let maxShare: CGFloat = 0.92
    static let top: CGFloat = 54
    static let side: CGFloat = 16
    static let gap: CGFloat = 12
    static let rowGap: CGFloat = 6
    static let rowPadding: CGFloat = 8
    static let focusRoom: CGFloat = 4
    static let pictureWidth: CGFloat = 132
    static let radius: CGFloat = 10
    static let playIcon: CGFloat = 12
    static let progressHeight: CGFloat = 3
    static let tabGap: CGFloat = 8
    static let tabPadding: CGFloat = 14
    static let descriptionLines = 2
    static let seriesFont = Font.footnote.weight(.medium)
    static let titleFont = Font.title2.weight(.bold)
    static let tabFont = Font.subheadline.weight(.semibold)
    static let metaFont = Font.caption
    static let nameFont = Font.subheadline.weight(.semibold)
    static let descriptionFont = Font.caption
    #endif
}

/// The panel over AVKit's player, presented like the recap.
final class EpisodesHostingController: UIHostingController<EpisodesPanelView> {
    init(panel: EpisodesPanelView) {
        super.init(rootView: panel)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        view.backgroundColor = .clear
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    #if os(iOS)
    override func accessibilityPerformEscape() -> Bool {
        rootView.onClose()
        return true
    }
    #endif
}

#if os(iOS)
/// The next episode's card, shown when the Next episode button is pressed
/// and held (the web player shows it when pointing at the button).
struct NextEpisodeCard: View {
    let episode: EYZFlowEpisode
    let labels: EpisodeLabels

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(labels.nextEpisode.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.7))
            ZStack {
                Color.white.opacity(0.08)
                if let image = episode.image {
                    AsyncImage(url: image) { phase in
                        if let picture = phase.image { picture.resizable().aspectRatio(contentMode: .fill) }
                    }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack(spacing: 6) {
                if !episode.badge.isEmpty { Text(episode.badge).fontWeight(.bold) }
                Text(episode.displayTitle(labels))
            }
            .font(.subheadline)
            .foregroundStyle(.white)
            if let description = episode.description {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(3)
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(Color(white: 0.1))
        .environment(\.colorScheme, .dark)
    }
}
#endif
#endif
