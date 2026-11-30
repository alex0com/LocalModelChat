import GueeeCore
import GueeeMarkdown
import GueeeTranscript
import SwiftUI
import UIKit

enum TranscriptMetrics {
    static let sidePadding: CGFloat = 16
    static let bubblePaddingX: CGFloat = 14
    static let bubblePaddingY: CGFloat = 9
    static let quoteIndent: CGFloat = 14
    static let codeCollapsedLines = 20
    static let attachmentTile: CGFloat = 76
}

/// A non-editable text view that sizes to its content and opens links on tap.
final class TranscriptTextView: UITextView {
    init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = false
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        adjustsFontForContentSizeCategory = false
        setContentCompressionResistancePriority(.required, for: .vertical)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        let index = layoutManager.characterIndex(for: point, in: textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
        guard index < textStorage.length,
              let link = textStorage.attribute(.link, at: index, effectiveRange: nil) else { return }
        let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
        if let url { UIApplication.shared.open(url) }
    }
}

/// A row whose content is mostly text: a user message, a prose segment of a reply, or thinking.
final class TextBlockCell: UICollectionViewListCell {
    private let container = UIView()
    private let stack = UIStackView()
    private let header = UIButton(type: .system)
    private let headerRow = UIStackView()
    private let attachments = UIStackView()
    private let attachmentsScroll = UIScrollView()
    private let bubble = UIView()
    private let textView = TranscriptTextView()
    private let bar = UIView()
    private var widthConstraint: NSLayoutConstraint?
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var bubbleLeading: NSLayoutConstraint?
    private var bubbleTrailingAligned: NSLayoutConstraint?
    private var bubbleWidthMax: NSLayoutConstraint?
    private var barWidth: NSLayoutConstraint?
    private var textLeadingToBar: NSLayoutConstraint?
    private var onHeaderTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        container.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(container)

        stack.axis = .vertical
        stack.spacing = 6
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        var headerConfig = UIButton.Configuration.plain()
        headerConfig.contentInsets = .zero
        headerConfig.imagePadding = 6
        headerConfig.baseForegroundColor = .secondaryLabel
        header.configuration = headerConfig
        header.contentHorizontalAlignment = .leading
        header.addAction(UIAction { [weak self] _ in self?.onHeaderTap?() }, for: .primaryActionTriggered)
        headerRow.axis = .horizontal
        headerRow.spacing = 8
        headerRow.alignment = .center
        headerRow.addArrangedSubview(header)
        headerRow.addArrangedSubview(UIView())
        stack.addArrangedSubview(headerRow)

        attachments.axis = .horizontal
        attachments.spacing = 8
        attachments.translatesAutoresizingMaskIntoConstraints = false
        attachmentsScroll.showsHorizontalScrollIndicator = false
        attachmentsScroll.addSubview(attachments)
        NSLayoutConstraint.activate([
            attachments.leadingAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.leadingAnchor),
            attachments.trailingAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.trailingAnchor),
            attachments.topAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.topAnchor),
            attachments.bottomAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.bottomAnchor),
            attachmentsScroll.heightAnchor.constraint(equalToConstant: TranscriptMetrics.attachmentTile),
        ])
        stack.addArrangedSubview(attachmentsScroll)

        let bubbleRow = UIView()
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.cornerRadius = 18
        bubble.layer.cornerCurve = .continuous
        bubbleRow.addSubview(bubble)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.backgroundColor = TranscriptColors.thinkingBar
        bar.layer.cornerRadius = 1
        bubble.addSubview(bar)
        textView.translatesAutoresizingMaskIntoConstraints = false
        bubble.addSubview(textView)
        stack.addArrangedSubview(bubbleRow)

        widthConstraint = container.widthAnchor.constraint(lessThanOrEqualToConstant: 820)
        leadingConstraint = container.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: TranscriptMetrics.sidePadding)
        trailingConstraint = container.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -TranscriptMetrics.sidePadding)
        let fill = container.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -2 * TranscriptMetrics.sidePadding)
        fill.priority = .defaultHigh
        bubbleLeading = bubble.leadingAnchor.constraint(equalTo: bubbleRow.leadingAnchor)
        bubbleTrailingAligned = bubble.leadingAnchor.constraint(greaterThanOrEqualTo: bubbleRow.leadingAnchor, constant: 48)
        bubbleWidthMax = bubble.widthAnchor.constraint(lessThanOrEqualTo: bubbleRow.widthAnchor)
        barWidth = bar.widthAnchor.constraint(equalToConstant: 0)
        textLeadingToBar = textView.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 0)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            container.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            container.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            widthConstraint!, leadingConstraint!, trailingConstraint!, fill,
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bubble.topAnchor.constraint(equalTo: bubbleRow.topAnchor),
            bubble.bottomAnchor.constraint(equalTo: bubbleRow.bottomAnchor),
            bubble.trailingAnchor.constraint(equalTo: bubbleRow.trailingAnchor),
            bubbleWidthMax!,
            bar.leadingAnchor.constraint(equalTo: bubble.leadingAnchor),
            bar.topAnchor.constraint(equalTo: bubble.topAnchor),
            bar.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
            barWidth!,
            textLeadingToBar!,
            textView.trailingAnchor.constraint(equalTo: bubble.trailingAnchor),
            textView.topAnchor.constraint(equalTo: bubble.topAnchor),
            textView.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private enum Style { case user, prose, thinking }

    private func apply(style: Style, maxWidth: CGFloat) {
        widthConstraint?.constant = maxWidth
        let padX = TranscriptMetrics.bubblePaddingX, padY = TranscriptMetrics.bubblePaddingY
        switch style {
        case .user:
            bubble.backgroundColor = TranscriptColors.userBubble
            textView.textContainerInset = UIEdgeInsets(top: padY, left: 0, bottom: padY, right: padX)
            textLeadingToBar?.constant = padX
            barWidth?.constant = 0
            bubbleLeading?.isActive = false
            bubbleTrailingAligned?.isActive = true
        case .prose:
            bubble.backgroundColor = .clear
            textView.textContainerInset = .zero
            textLeadingToBar?.constant = 0
            barWidth?.constant = 0
            bubbleTrailingAligned?.isActive = false
            bubbleLeading?.isActive = true
        case .thinking:
            bubble.backgroundColor = .clear
            textView.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
            textLeadingToBar?.constant = 10
            barWidth?.constant = 2
            bubbleTrailingAligned?.isActive = false
            bubbleLeading?.isActive = true
        }
    }

    func configureUser(_ content: UserContent, message: Message?, host: TranscriptViewController) {
        apply(style: .user, maxWidth: host.theme.maxContentWidth)
        headerRow.isHidden = true
        let style = MarkdownStyle(font: host.theme.userFont, color: TranscriptColors.text, lineHeightMultiple: host.theme.lineHeightMultiple, paragraphSpacing: host.theme.paragraphSpacing)
        if let blocks = content.blocks {
            textView.attributedText = host.renderer.renderBlocks(blocks, style: style)
        } else {
            textView.attributedText = host.renderer.plain(content.text, style: style)
        }
        bubble.superview?.isHidden = content.text.isEmpty
        configureAttachments(content.attachments, message: message, host: host)
        accessibilityLabel = "You: " + content.text
    }

    func configureProse(_ content: MarkdownContent, rowID: String, raw: String?, host: TranscriptViewController) {
        apply(style: .prose, maxWidth: host.theme.maxContentWidth)
        headerRow.isHidden = true
        attachmentsScroll.isHidden = true
        bubble.superview?.isHidden = false
        let style = MarkdownStyle(font: host.theme.bodyFont, color: TranscriptColors.text, lineHeightMultiple: host.theme.lineHeightMultiple, paragraphSpacing: host.theme.paragraphSpacing)
        if let raw {
            textView.attributedText = host.renderer.plain(raw, style: style)
        } else if content.row.kind == .prose {
            textView.attributedText = host.renderer.renderProse(content.row, rowID: rowID, style: style)
        } else {
            textView.attributedText = host.renderer.renderBlocks(content.row.items.map(\.block), style: style)
        }
        accessibilityLabel = content.row.plainText
    }

    func configureThinking(_ content: ThinkingContent, rowID: String, host: TranscriptViewController) {
        apply(style: .thinking, maxWidth: host.theme.maxContentWidth)
        attachmentsScroll.isHidden = true
        headerRow.isHidden = false
        let expanded = host.isThinkingExpanded(rowID, content: content)
        var config = header.configuration ?? .plain()
        let title: String
        if content.isStreaming {
            title = "Thinking…"
        } else if let duration = content.duration {
            title = "Thought for \(MetricsFormatter.duration(ms: duration * 1000))"
        } else {
            title = "Thought"
        }
        var attributed = AttributeContainer()
        attributed.uiKit.font = UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.medium)
        config.attributedTitle = AttributedString(title, attributes: attributed)
        config.image = UIImage(systemName: expanded ? "chevron.down" : "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        header.configuration = config
        header.accessibilityHint = expanded ? "Hides the thinking" : "Shows the thinking"
        onHeaderTap = { [weak host] in host?.toggleThinking(rowID, content: content) }
        bubble.superview?.isHidden = !expanded
        if expanded {
            let style = MarkdownStyle(font: host.theme.thinkingFont, color: TranscriptColors.secondaryText, lineHeightMultiple: host.theme.lineHeightMultiple, paragraphSpacing: host.theme.paragraphSpacing * 0.8)
            if content.isStreaming || !host.settingsStore.settings.renderThinkingAsMarkdown {
                // While thinking streams, only the tail is shown, as plain text.
                let text = content.text.count > 6000 ? "…" + content.text.suffix(6000) : content.text
                textView.attributedText = host.renderer.plain(String(text), style: style)
            } else {
                let blocks = IncrementalMarkdown.render(content.text, options: .init(math: host.settingsStore.settings.renderMath)).flatMap { $0.items.map(\.block) }
                textView.attributedText = host.renderer.renderBlocks(blocks, style: style)
            }
        } else {
            textView.attributedText = nil
        }
        accessibilityLabel = title
    }

    private func configureAttachments(_ summaries: [AttachmentSummary], message: Message?, host: TranscriptViewController) {
        attachments.arrangedSubviews.forEach { $0.removeFromSuperview() }
        attachmentsScroll.isHidden = summaries.isEmpty
        guard !summaries.isEmpty else { return }
        attachments.addArrangedSubview(UIView()) // pushes tiles to the trailing side
        for summary in summaries {
            let attachment = message?.attachments.first { $0.id == summary.id }
            let tile = AttachmentTile(summary: summary, thumbnail: attachment.flatMap { AttachmentLoader.thumbnail(for: $0) })
            if let messageID = message?.id {
                tile.onTap = { [weak host] in host?.openAttachment(messageID: messageID, attachmentID: summary.id) }
                tile.menu = { [weak host] in host?.attachmentMenu(messageID: messageID, attachmentID: summary.id) ?? [] }
            }
            attachments.addArrangedSubview(tile)
        }
    }
}

/// An image thumbnail or a file chip in a user message. Tapping opens it; a long press shows a menu.
private final class AttachmentTile: UIView, UIContextMenuInteractionDelegate {
    var onTap: (() -> Void)?
    var menu: (() -> [UIMenuElement])?

    init(summary: AttachmentSummary, thumbnail: UIImage?) {
        super.init(frame: .zero)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
        accessibilityTraits = .button
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        clipsToBounds = true
        let size = TranscriptMetrics.attachmentTile
        if let thumbnail {
            let image = UIImageView(image: thumbnail)
            image.contentMode = .scaleAspectFill
            image.translatesAutoresizingMaskIntoConstraints = false
            addSubview(image)
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: leadingAnchor),
                image.trailingAnchor.constraint(equalTo: trailingAnchor),
                image.topAnchor.constraint(equalTo: topAnchor),
                image.bottomAnchor.constraint(equalTo: bottomAnchor),
                widthAnchor.constraint(equalToConstant: size),
                heightAnchor.constraint(equalToConstant: size),
            ])
        } else {
            backgroundColor = TranscriptColors.userBubble
            let icon = UIImageView(image: UIImage(systemName: AttachmentLoader.icon(for: summary.kind)))
            icon.tintColor = .secondaryLabel
            let label = UILabel()
            label.text = summary.name
            label.font = .preferredFont(forTextStyle: .caption1)
            label.numberOfLines = 2
            label.lineBreakMode = .byTruncatingMiddle
            let column = UIStackView(arrangedSubviews: [icon, label])
            column.axis = .vertical
            column.spacing = 4
            column.alignment = .leading
            column.translatesAutoresizingMaskIntoConstraints = false
            addSubview(column)
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                column.centerYAnchor.constraint(equalTo: centerYAnchor),
                widthAnchor.constraint(equalToConstant: size * 1.8),
                heightAnchor.constraint(equalToConstant: size),
            ])
        }
        isAccessibilityElement = true
        accessibilityLabel = summary.name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { onTap?() }

    override func accessibilityActivate() -> Bool {
        onTap?()
        return onTap != nil
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let items = menu?(), !items.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: items) }
    }
}

/// A code block: language, Copy / Save / Preview, horizontally scrolling code.
final class CodeBlockCell: UICollectionViewListCell {
    private let container = UIView()
    private let headerLabel = UILabel()
    private let copyButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let previewButton = UIButton(type: .system)
    private let scroll = UIScrollView()
    private let codeLabel = UILabel()
    private let expandButton = UIButton(type: .system)
    private var widthConstraint: NSLayoutConstraint?
    private var onCopy: (() -> Void)?
    private var onSave: (() -> Void)?
    private var onPreview: (() -> Void)?
    private var onExpand: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = TranscriptColors.codeBackground
        container.layer.cornerRadius = 12
        container.layer.cornerCurve = .continuous
        container.clipsToBounds = true
        contentView.addSubview(container)

        let header = UIStackView()
        header.axis = .horizontal
        header.spacing = 14
        header.alignment = .center
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        header.backgroundColor = TranscriptColors.codeHeader
        headerLabel.font = .preferredFont(forTextStyle: .caption1)
        headerLabel.textColor = .secondaryLabel
        header.addArrangedSubview(headerLabel)
        header.addArrangedSubview(UIView())
        for (button, symbol, label, action) in [
            (previewButton, "eye", "Preview", #selector(previewTapped)),
            (saveButton, "square.and.arrow.down", "Save to Files", #selector(saveTapped)),
            (copyButton, "doc.on.doc", "Copy Code", #selector(copyTapped)),
        ] {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
            button.configuration = config
            button.accessibilityLabel = label
            button.addTarget(self, action: action, for: .primaryActionTriggered)
            button.pointerStyleProvider = { button, _, _ in UIPointerStyle(effect: .highlight(UITargetedPreview(view: button))) }
            header.addArrangedSubview(button)
        }

        codeLabel.numberOfLines = 0
        codeLabel.lineBreakMode = .byClipping
        codeLabel.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = true
        scroll.alwaysBounceHorizontal = false
        scroll.addSubview(codeLabel)

        var expandConfig = UIButton.Configuration.plain()
        expandConfig.buttonSize = .small
        expandButton.configuration = expandConfig
        expandButton.addTarget(self, action: #selector(expandTapped), for: .primaryActionTriggered)

        let column = UIStackView(arrangedSubviews: [header, scroll, expandButton])
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(column)

        widthConstraint = container.widthAnchor.constraint(lessThanOrEqualToConstant: 820)
        let fill = container.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -2 * TranscriptMetrics.sidePadding)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            container.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            container.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: TranscriptMetrics.sidePadding),
            widthConstraint!, fill,
            column.topAnchor.constraint(equalTo: container.topAnchor),
            column.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            codeLabel.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 12),
            codeLabel.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -12),
            codeLabel.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 10),
            codeLabel.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -10),
            scroll.frameLayoutGuide.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor),
            codeLabel.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func copyTapped() {
        onCopy?()
        var config = copyButton.configuration
        config?.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
        copyButton.configuration = config
        copyButton.tintColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            var config = self.copyButton.configuration
            config?.image = UIImage(systemName: "doc.on.doc", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
            self.copyButton.configuration = config
            self.copyButton.tintColor = nil
        }
    }

    @objc private func saveTapped() { onSave?() }
    @objc private func previewTapped() { onPreview?() }
    @objc private func expandTapped() { onExpand?() }

    func configure(_ content: MarkdownContent, rowID: String, messageID: UUID, host: TranscriptViewController) {
        widthConstraint?.constant = host.theme.maxContentWidth
        guard case .codeBlock(let language, let code, let isOpen) = content.row.items.first?.block else { return }
        let display = CodeHighlighter.displayCode(code)
        headerLabel.text = SyntaxHighlighter.displayName(language)
        previewButton.isHidden = !SyntaxHighlighter.isPreviewable(language) || isOpen

        let lines = display.split(separator: "\n", omittingEmptySubsequences: false)
        let expanded = host.isCodeExpanded(rowID)
        let collapsible = lines.count > TranscriptMetrics.codeCollapsedLines + 4 && !isOpen
        let shown = collapsible && !expanded ? lines.prefix(TranscriptMetrics.codeCollapsedLines).joined(separator: "\n") : display
        let style = host.theme.codeStyle
        let attributed: NSAttributedString
        if collapsible && !expanded {
            attributed = host.highlighter.attributedString(code: shown, language: language, style: style, rowID: rowID + "/head")
        } else if isOpen || content.isStreaming {
            attributed = host.highlighter.liveAttributedString(code: display, language: language, style: style, rowID: rowID)
        } else {
            attributed = host.highlighter.attributedString(code: display, language: language, style: style, rowID: rowID)
        }
        codeLabel.attributedText = attributed.length == 0 ? NSAttributedString(string: " ", attributes: [.font: style.font]) : attributed
        expandButton.isHidden = !collapsible
        var config = expandButton.configuration
        config?.title = expanded ? "Show Less" : "Show All \(lines.count) Lines"
        expandButton.configuration = config

        onCopy = {
            UIPasteboard.general.string = code
            Haptics.success()
        }
        onSave = { [weak host] in
            guard let host else { return }
            let preceding = host.blockText(messageID: messageID, blockIndex: content.blockIndex).flatMap { CodeFileName.precedingText(of: code, in: $0) }
            let name = CodeFileName.suggested(code: code, precedingText: preceding) ?? CodeFileName.defaultName(language: language)
            host.presentation.codeExport = ChatPresentation.CodeExport(code: code, fileName: name)
        }
        onPreview = { [weak host] in host?.presentation.htmlPreview = code }
        onExpand = { [weak host] in host?.toggleCodeExpansion(rowID) }
        isAccessibilityElement = true
        accessibilityLabel = "\(SyntaxHighlighter.displayName(language)) code"
        accessibilityValue = code
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Copy Code") { _ in
            UIPasteboard.general.string = code
            return true
        }]
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
