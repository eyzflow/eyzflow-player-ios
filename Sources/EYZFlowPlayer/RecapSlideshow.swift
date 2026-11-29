#if os(iOS) || os(tvOS)
import EYZFlowPlayerCore
import SwiftUI
import UIKit

/// The recap as a photo stack, as in the web player: each photo lands from
/// the side the slideshow travels, tilted, then drifts slowly; earlier photos
/// move back in the stack (tilted the other way, darker) and fade. A blurred
/// glow of the current picture tints the background, the title and text sit
/// bottom left. No slide numbers: it reads as a story, not a list. Each slide
/// moves on by itself after its cue's length.
@MainActor
final class RecapSlideshowModel: ObservableObject {
    let recap: Recap
    let slides: [RecapSlide]
    let labels: RecapLabels
    let accent: Color
    /// The film's moments on the front photo; nil shows stills.
    let video: RecapVideoSurface?
    let reduceMotion: Bool

    @Published private(set) var state = RecapSlideState()
    @Published private(set) var paused = false
    @Published private(set) var images: [URL: UIImage] = [:]

    /// Back to the film.
    var onClose: (() -> Void)?

    /// The current slide's clock, without the time spent paused.
    private var elapsedBefore: Double = 0
    private var resumedAt = Date()
    private var advance: Task<Void, Never>?
    private var loading: Set<URL> = []
    /// Where an earlier photo's drift stopped when the next one landed.
    private(set) var frozenDrift: [Int: Double] = [:]

    init(recap: Recap, slides: [RecapSlide], theme: PlayerTheme, video: RecapVideoSurface?, reduceMotion: Bool) {
        self.recap = recap
        self.slides = slides
        // In the recap's own language, so a German recap never says "Next".
        labels = RecapLabels.for(recap.language)
        accent = Color(UIColor(css: theme.accentColor) ?? UIColor(css: PlayerTheme().accentColor) ?? .systemPurple)
        self.video = video
        self.reduceMotion = reduceMotion
    }

    var count: Int { slides.count }
    var slide: RecapSlide { slides[state.index] }
    var isLast: Bool { state.index == count - 1 }

    /// Seconds the current slide has shown, pauses left out.
    func elapsed(at now: Date = Date()) -> Double {
        paused || state.done ? elapsedBefore : elapsedBefore + now.timeIntervalSince(resumedAt)
    }

    /// The current photo's drift, 0 to 1, over its slide's length and a
    /// second more, after the landing.
    func drift(at now: Date = Date()) -> Double {
        let t = elapsed(at: now) - RecapVideoSurface.landSeconds
        return RecapMotion.easeInOut(max(0, min(1, t / (slide.seconds + 1))))
    }

    func start() {
        startSlide()
        load(slides.first?.imageURL)
        if slides.count > 1 { load(slides[1].imageURL) }
    }

    func go(to index: Int) {
        guard index != state.index || state.done else { return }
        frozenDrift[state.run] = drift()
        let step = { self.state.go(to: index, count: self.count) }
        if reduceMotion { step() } else { withAnimation(RecapMotion.stackMove) { step() } }
        paused = false
        startSlide()
    }

    func forward() {
        if isLast {
            finish()
        } else {
            go(to: state.index + 1)
        }
    }

    func back() {
        go(to: state.index - 1)
    }

    /// Play/pause; after the last slide it starts over.
    func togglePause() {
        if state.done {
            go(to: 0)
            return
        }
        if paused {
            resumedAt = Date()
            paused = false
            schedule()
        } else {
            elapsedBefore = elapsed()
            paused = true
            advance?.cancel()
        }
        video?.setPaused(paused)
    }

    func close() {
        advance?.cancel()
        onClose?()
    }

    private func finish() {
        elapsedBefore = slide.seconds
        advance?.cancel()
        state.finish()
        video?.setPaused(true)
    }

    private func startSlide() {
        elapsedBefore = 0
        resumedAt = Date()
        schedule()
        load(slide.imageURL)
        if state.index + 1 < count { load(slides[state.index + 1].imageURL) }
        video?.setPaused(false)
        video?.show(slide, seconds: slide.seconds)
        if UIAccessibility.isVoiceOverRunning {
            let text = [slide.title, slide.body].filter { !$0.isEmpty }.joined(separator: ". ")
            if !text.isEmpty { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }

    private func schedule() {
        advance?.cancel()
        let remaining = max(0, slide.seconds - elapsed())
        let run = state.run
        advance = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, let self, self.state.run == run, !self.paused, !self.state.done else { return }
            self.forward()
        }
    }

    /// Loads an image once; the next one loads while this slide shows.
    private func load(_ url: URL?) {
        guard let url, images[url] == nil, !loading.contains(url) else { return }
        loading.insert(url)
        Task { [weak self] in
            let image = try? await URLSession.shared.data(from: url).0
            guard let self else { return }
            self.loading.remove(url)
            if let image, let decoded = UIImage(data: image) { self.images[url] = decoded }
        }
    }
}

enum RecapMotion {
    /// The photos moving back in the stack.
    static let stackMove = Animation.timingCurve(0.2, 0.75, 0.25, 1, duration: 0.8)

    static func easeInOut(_ t: Double) -> Double {
        t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    /// `cubic-bezier(0.18, 0.8, 0.22, 1)`, the landing's curve.
    static func land(_ x: Double) -> Double {
        bezier(x, 0.18, 0.8, 0.22, 1)
    }

    /// A CSS cubic-bezier timing function at `x`.
    static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func coordinate(_ t: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        var low = 0.0, high = 1.0, t = x
        for _ in 0..<30 {
            t = (low + high) / 2
            if coordinate(t, x1, x2) < x { low = t } else { high = t }
        }
        return coordinate(t, y1, y2)
    }
}

/// Where a photo is in the stack.
enum RecapCardPlace: Hashable {
    case front, behind, further, gone
}

/// What has the Siri Remote's focus on Apple TV: the slides themselves
/// (left and right step, Select pauses), or a button of the row below.
enum RecapFocus: Hashable {
    case stage, back, play, next, sound, continueWatching
}

/// Sizes for a phone or a TV across the room (1920x1080, inside the TV-safe
/// area the system leaves).
enum RecapMetrics {
    #if os(tvOS)
    static let isTV = true
    static let roundButton: CGFloat = 76
    static let iconSize: CGFloat = 30
    static let wideTitle = Font.system(size: 76, weight: .bold)
    static let wideBody = Font.system(size: 36)
    static let progressHeight: CGFloat = 6
    #else
    static let isTV = false
    static let roundButton: CGFloat = 44
    static let iconSize: CGFloat = 18
    static let wideTitle = Font.system(size: 44, weight: .bold)
    static let wideBody = Font.title3
    static let progressHeight: CGFloat = 3
    #endif
}

struct RecapSlideshowView: View {
    @ObservedObject var model: RecapSlideshowModel
    @ObservedObject private var video: RecapVideoDriverObserver
    #if os(tvOS)
    @FocusState private var focus: RecapFocus?
    #endif

    init(model: RecapSlideshowModel) {
        self.model = model
        video = RecapVideoDriverObserver(model.video)
    }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 640 || geo.size.height > geo.size.width
            ZStack(alignment: .topLeading) {
                // Edge to edge: the glow and its shade.
                ZStack {
                    Color.black
                    GeometryReader { full in glow(full.size) }
                    vignette
                }
                .ignoresSafeArea()
                // Inside the safe area: the photos, the text and the buttons.
                stack(in: geo.size, narrow: narrow)
                copy(in: geo.size, narrow: narrow)
                chrome(narrow: narrow)
                    .padding(.horizontal, narrow ? 14 : 8)
                    .padding(.vertical, narrow ? 6 : 10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        #if os(tvOS)
        // Play/Pause on the remote pauses and resumes; Menu goes back from
        // the button row to the slides, and from the slides closes the recap.
        .onPlayPauseCommand { model.togglePause() }
        .onExitCommand {
            if let focus, focus != .stage {
                self.focus = .stage
            } else {
                model.close()
            }
        }
        // Nothing in the row has the focus on open: the first left or right
        // steps straight away.
        .onAppear { DispatchQueue.main.async { focus = .stage } }
        #else
        .accessibilityAction(.escape) { model.close() }
        #endif
    }

    /// The view with the Siri Remote's focus bound to `value` (Apple TV).
    @ViewBuilder
    private func remoteFocus(_ view: some View, _ value: RecapFocus) -> some View {
        #if os(tvOS)
        view.focused($focus, equals: value)
        #else
        view
        #endif
    }

    #if os(tvOS)
    /// The slides as one focusable area: left and right (a press or a swipe
    /// on the touch surface) step, Select pauses and resumes, down moves to
    /// the button row.
    private var stage: some View {
        Button { model.togglePause() } label: {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(RecapStageButtonStyle())
        .focused($focus, equals: .stage)
        .onMoveCommand { direction in
            switch direction {
            case .left: model.back()
            case .right: model.forward()
            case .down: focus = .play
            default: break
            }
        }
        .accessibilityLabel([model.slide.title, model.slide.body].filter { !$0.isEmpty }.joined(separator: ". "))
        .accessibilityHint(model.paused ? model.labels.play : model.labels.pause)
    }
    #endif

    // MARK: Background

    @ViewBuilder
    private func glow(_ size: CGSize) -> some View {
        ZStack {
            if let url = model.slide.imageURL, let image = model.images[url] {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width * 1.2, height: size.height * 1.2)
                    .blur(radius: 48)
                    .brightness(-0.3)
                    .saturation(1.25)
                    .opacity(0.8)
                    .id(model.state.run)
                    .transition(.opacity.animation(model.reduceMotion ? nil : .easeInOut(duration: 1.5)))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    private var vignette: some View {
        ZStack {
            RadialGradient(
                colors: [.clear, .black.opacity(0.7)],
                center: UnitPoint(x: 0.65, y: 0.4),
                startRadius: 80,
                endRadius: 700
            )
            LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.55))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Photo stack

    private func cardFrame(in size: CGSize, narrow: Bool) -> CGRect {
        if narrow {
            let width = size.width * 0.88
            // Portrait: a little above the middle, clear of the header.
            let top = size.height > size.width ? max(84, size.height * 0.2) : 70
            return CGRect(x: size.width * 0.06, y: top, width: width, height: width * 9 / 16)
        }
        let width = size.width * 0.64
        return CGRect(x: size.width * 0.23, y: size.height * 0.14, width: width, height: width * 9 / 16)
    }

    private func stack(in size: CGSize, narrow: Bool) -> some View {
        let frame = cardFrame(in: size, narrow: narrow)
        let trail = model.state.trail
        let cards: [(run: Int, index: Int, place: RecapCardPlace)] =
            trail.enumerated().reversed().map { position, shown in
                (shown.run, shown.index, position == 0 ? .behind : position == 1 ? .further : .gone)
            } + [(model.state.run, model.state.index, .front)]
        return ZStack(alignment: .topLeading) {
            ForEach(cards, id: \.run) { card in
                RecapPhotoCard(
                    model: model,
                    video: video,
                    slide: model.slides[card.index],
                    run: card.run,
                    place: card.place,
                    size: frame.size
                )
                .offset(x: frame.minX, y: frame.minY)
                .zIndex(card.place == .front ? 4 : card.place == .behind ? 3 : card.place == .further ? 2 : 1)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Text

    private func copy(in size: CGSize, narrow: Bool) -> some View {
        let slide = model.slide
        let direction = Double(model.state.direction)
        return VStack(alignment: .leading, spacing: narrow ? 6 : 12) {
            if !slide.title.isEmpty {
                Text(slide.title)
                    .font(narrow ? .title.weight(.bold) : RecapMetrics.wideTitle)
                    .tracking(narrow ? -0.4 : -1.2)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
            }
            if !slide.body.isEmpty {
                Text(slide.body)
                    .font(narrow ? .body : RecapMetrics.wideBody)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(3)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: narrow ? .infinity : size.width * 0.76 * 0.8, alignment: .leading)
            }
        }
        .shadow(color: .black.opacity(0.85), radius: 6, y: 3)
        .frame(width: narrow ? size.width - 32 : size.width * 0.76, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.leading, narrow ? 16 : size.width * 0.07)
        .padding(.bottom, narrow ? 72 : max(size.height * 0.18, RecapMetrics.roundButton + 28))
        .id(model.state.run)
        .transition(
            model.reduceMotion
                ? .opacity.animation(.easeOut(duration: 0.2))
                : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: 35 * direction)).animation(.easeOut(duration: 0.7)),
                    removal: .opacity.animation(.easeOut(duration: 0.2))
                )
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: Progress, header and buttons

    private func chrome(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: narrow ? 8 : 12) {
            progress
            header
            #if os(tvOS)
            stage
            #else
            Spacer(minLength: 0)
            #endif
            nav(narrow: narrow)
        }
    }

    private var progress: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: model.paused || model.state.done)) { context in
            HStack(spacing: 4) {
                ForEach(0..<model.count, id: \.self) { index in
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.28))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white).frame(width: geo.size.width * fill(index, at: context.date))
                            }
                    }
                    .frame(height: RecapMetrics.progressHeight)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(_ index: Int, at date: Date) -> Double {
        let state = model.state
        if index < state.index || (index == state.index && state.done) { return 1 }
        guard index == state.index else { return 0 }
        // No moving bar with Reduce Motion: the current slide shows half full.
        if model.reduceMotion { return 0.5 }
        return min(1, model.elapsed(at: date) / model.slide.seconds)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.labels.recap.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.75))
                if let title = model.recap.title, !title.isEmpty {
                    Text(title).font(.headline).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            // Apple TV: the speaker sits in the button row, and Menu closes.
            if !RecapMetrics.isTV {
                if model.video != nil { soundButton }
                RecapRoundButton(systemName: "xmark", label: model.labels.close) { model.close() }
            }
        }
    }

    private var soundButton: some View {
        RecapRoundButton(
            systemName: video.sound ? "speaker.wave.2.fill" : "speaker.slash.fill",
            label: video.sound ? model.labels.soundOff : model.labels.soundOn
        ) {
            model.video?.setSound(!video.sound)
        }
        .accessibilityAddTraits(video.sound ? .isSelected : [])
    }

    private func nav(narrow: Bool) -> some View {
        HStack(spacing: RecapMetrics.isTV ? 20 : 6) {
            remoteFocus(
                RecapRoundButton(systemName: "chevron.left", label: model.labels.previous) { model.back() }
                    .disabled(model.state.index == 0),
                .back
            )
            remoteFocus(
                RecapRoundButton(
                    systemName: model.paused || model.state.done ? "play.fill" : "pause.fill",
                    label: model.paused || model.state.done ? model.labels.play : model.labels.pause
                ) { model.togglePause() },
                .play
            )
            remoteFocus(
                RecapRoundButton(systemName: "chevron.right", label: model.labels.next) { model.forward() }
                    .disabled(model.isLast && model.state.done),
                .next
            )
            if RecapMetrics.isTV, model.video != nil {
                remoteFocus(soundButton, .sound)
            }
            Spacer(minLength: 8)
            remoteFocus(
                Button { model.close() } label: {
                    HStack(spacing: RecapMetrics.isTV ? 14 : 8) {
                        Image(systemName: "play.fill").imageScale(.small)
                        Text(model.labels.continueWatching)
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.vertical, RecapMetrics.isTV ? 16 : 10)
                    .padding(.leading, RecapMetrics.isTV ? 24 : 14)
                    .padding(.trailing, RecapMetrics.isTV ? 30 : 18)
                    .frame(minHeight: RecapMetrics.roundButton)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RecapContinueButtonStyle(accent: model.accent, done: model.state.done))
                .accessibilityLabel(model.labels.continueWatching),
                .continueWatching
            )
        }
    }
}

/// A round 44 pt icon button in the recap.
private struct RecapRoundButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: RecapMetrics.iconSize, weight: .semibold))
                .frame(width: RecapMetrics.roundButton, height: RecapMetrics.roundButton)
                .contentShape(Circle())
        }
        .buttonStyle(RecapRoundButtonStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

/// No background at rest, a light one while pressed; on Apple TV the
/// focused button turns white, like the system's own.
private struct RecapRoundButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration)
    }

    private struct Look: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(Circle().fill(focused ? .white : .white.opacity(configuration.isPressed ? 0.18 : 0)))
                .scaleEffect(focused ? 1.12 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// "Continue watching": outlined, in the accent colour once the last slide
/// is done; on Apple TV white while focused.
private struct RecapContinueButtonStyle: ButtonStyle {
    let accent: Color
    let done: Bool

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, accent: accent, done: done)
    }

    private struct Look: View {
        let configuration: Configuration
        let accent: Color
        let done: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: RecapMetrics.isTV ? 14 : 8, style: .continuous)
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(shape.fill(focused ? .white : done ? accent : .clear))
                .overlay(shape.strokeBorder(focused ? .white : done ? accent : .white.opacity(0.45), lineWidth: 1))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .scaleEffect(focused ? 1.06 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

#if os(tvOS)
/// The slides' focus area draws nothing of its own.
private struct RecapStageButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
#endif

/// One photo of the stack. It lands from the side the slideshow travels,
/// tilted, then drifts gently for as long as its slide lasts. When the next
/// one lands on it, it moves back in the stack (tilted the other way,
/// darker), then further back, then fades out.
private struct RecapPhotoCard: View {
    @ObservedObject var model: RecapSlideshowModel
    @ObservedObject var video: RecapVideoDriverObserver
    let slide: RecapSlide
    let run: Int
    let place: RecapCardPlace
    let size: CGSize

    var body: some View {
        TimelineView(.animation(paused: place != .front || model.paused || model.state.done || model.reduceMotion)) { context in
            let inner = innerTransform(at: context.date)
            photo
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.6), radius: 19, y: 12)
                .scaleEffect(inner.scale)
                .rotationEffect(.degrees(inner.rotation))
                .offset(x: inner.x * size.width, y: inner.y * size.height)
                .opacity(inner.opacity)
        }
        // Where it sits in the stack moves smoothly when the next one lands.
        .rotationEffect(.degrees(outer.rotation))
        .offset(x: outer.x * size.width, y: outer.y * size.height)
        .brightness(outer.brightness)
        .opacity(outer.opacity)
        .animation(model.reduceMotion ? nil : RecapMotion.stackMove, value: place)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder
    private var photo: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let url = slide.imageURL, let image = model.images[url] {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            }
            if place == .front, let driver = model.video {
                RecapVideoLayer(view: driver.layerView, active: true)
                    .opacity(video.showing ? 1 : 0)
                    .animation(video.showing ? .easeInOut(duration: 0.9) : nil, value: video.showing)
            }
            // A light shade across the photo, darker at the bottom left.
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .bottomLeading, endPoint: UnitPoint(x: 0.75, y: 0.1))
        }
    }

    private var direction: Double { Double(model.state.direction) }

    /// The place in the stack (the web player's `eyz-recap__card--…`).
    private var outer: (x: Double, y: Double, rotation: Double, brightness: Double, opacity: Double) {
        switch place {
        case .front: (0, 0, 0, 0, 1)
        case .behind: (-0.05 * direction, 0.03, -5 * direction, -0.1, 1)
        case .further: (0.05 * direction, -0.03, 5 * direction, -0.25, 0.7)
        case .gone: (0.05 * direction, -0.03, 5 * direction, -0.35, 0)
        }
    }

    /// The landing and the drift (`eyz-recap-land`, `eyz-recap-float`).
    private func innerTransform(at date: Date) -> (x: Double, y: Double, rotation: Double, scale: Double, opacity: Double) {
        if model.reduceMotion { return (0, 0, 0, 1, 1) }
        let landing: Double
        let drift: Double
        if place == .front {
            let t = model.elapsed(at: date)
            landing = RecapMotion.land(t / RecapVideoSurface.landSeconds)
            drift = model.drift(at: date)
        } else {
            landing = 1
            drift = model.frozenDrift[run] ?? 1
        }
        // It lands from the side the slideshow travels (the direction it
        // was shown in), tilted and a little large, and settles slightly turned.
        let side = place == .front ? direction : 1
        let x = (1.05 + (0.01 - 1.05) * landing) * side - 0.026 * drift
        let y = -0.16 + (-0.01 + 0.16) * landing + 0.025 * drift
        let rotation = (11 + (2 - 11) * landing) * side - 2.5 * drift
        let scale = 1.12 + (1 - 1.12) * landing
        let opacity = place == .front ? min(1, model.elapsed(at: date) / (RecapVideoSurface.landSeconds * 0.2)) : 1
        return (x, y, rotation, scale, opacity)
    }
}

/// The driver's `showing` and `sound`, or nothing for a stills recap.
@MainActor
final class RecapVideoDriverObserver: ObservableObject {
    @Published private(set) var showing = false
    @Published private(set) var sound = false
    private var subscriptions: [Any] = []

    init(_ driver: RecapVideoSurface?) {
        guard let driver else { return }
        showing = driver.showing
        sound = driver.sound
        subscriptions = [
            driver.$showing.sink { [weak self] in self?.showing = $0 },
            driver.$sound.sink { [weak self] in self?.sound = $0 },
        ]
    }
}

/// Hosts the driver's player layer in the front photo. Only the front photo
/// holds it; a photo moving back lets it go.
private struct RecapVideoLayer: UIViewRepresentable {
    let view: PlayerLayerView
    let active: Bool

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        container.clipsToBounds = true
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if active, view.superview !== container {
            view.removeFromSuperview()
            view.frame = container.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(view)
        } else if !active, view.superview === container {
            view.removeFromSuperview()
        }
    }

    static func dismantleUIView(_ container: UIView, coordinator: ()) {
        container.subviews.forEach { $0.removeFromSuperview() }
    }
}

/// The recap over AVKit's player, presented like the end screen.
final class RecapHostingController: UIHostingController<RecapSlideshowView> {
    let model: RecapSlideshowModel

    init(model: RecapSlideshowModel) {
        self.model = model
        super.init(rootView: RecapSlideshowView(model: model))
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    #if os(iOS)
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    #endif

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}
#endif
