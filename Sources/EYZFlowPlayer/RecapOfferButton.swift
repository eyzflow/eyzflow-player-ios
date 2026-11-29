#if os(iOS)
import EYZFlowPlayerCore
import UIKit

/// The Recap button over the video, shaped like the skip button and in its
/// place (the two never show together), with the clock-with-back-arrow icon. Right
/// after a resume, or at an episode's start with a season recap, for 20
/// seconds. Prominent: in the theme's accent colour, slightly larger.
final class RecapOfferButton: UIButton {
    private var theme = PlayerTheme()
    private var shown: (label: String, prominent: Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func apply(theme: PlayerTheme) {
        self.theme = theme
        if let shown { style(label: shown.label, prominent: shown.prominent) }
    }

    /// Shows the button with `label`, or hides it (nil).
    func show(label: String?, hint: String, prominent: Bool) {
        guard let label else {
            shown = nil
            isHidden = true
            return
        }
        let appearing = isHidden
        if shown?.label != label || shown?.prominent != prominent {
            shown = (label, prominent)
            style(label: label, prominent: prominent)
        }
        accessibilityLabel = label
        accessibilityHint = hint
        guard appearing else { return }
        isHidden = false
        if UIAccessibility.isReduceMotionEnabled {
            alpha = 1
            return
        }
        alpha = 0
        transform = CGAffineTransform(translationX: 0, y: 8)
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    private func style(label: String, prominent: Bool) {
        let fallback = PlayerTheme()
        let bar = UIColor(css: theme.controlsBarColor) ?? UIColor(css: fallback.controlsBarColor)!
        let text = UIColor(css: theme.textColor) ?? UIColor(css: fallback.textColor)!
        let accent = UIColor(css: theme.accentColor) ?? UIColor(css: fallback.accentColor) ?? .systemPurple
        var configuration = UIButton.Configuration.filled()
        configuration.title = label
        configuration.image = UIImage(
            systemName: "clock.arrow.circlepath",
            withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium)
        )
        configuration.imagePadding = 8
        configuration.baseBackgroundColor = prominent ? accent : bar
        configuration.baseForegroundColor = text
        let vertical: CGFloat = prominent ? 13 : 11
        configuration.contentInsets = NSDirectionalEdgeInsets(top: vertical, leading: 14, bottom: vertical, trailing: 18)
        configuration.background.cornerRadius = CGFloat(cssLength(theme.borderRadius) ?? 10)
        configuration.background.strokeColor = prominent ? accent : text.withAlphaComponent(0.55)
        configuration.background.strokeWidth = 1
        let size: CGFloat = prominent ? 16 : 15
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: size, weight: .semibold))
            return attributes
        }
        self.configuration = configuration
    }
}
#endif
