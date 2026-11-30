import GueeeCore
import GueeeMarkdown
import UIKit

/// Fonts and metrics for the transcript, built from the app settings and Dynamic Type.
///
/// Colors live in `TranscriptColors` and are dynamic, so cached attributed strings stay correct
/// when the appearance changes. Only rendered math depends on `isDark`.
@MainActor
struct TranscriptTheme {
    var bodyFont: UIFont
    var userFont: UIFont
    var thinkingFont: UIFont
    var codeFont: UIFont
    var metricsFont: UIFont
    var lineHeightMultiple: CGFloat
    var maxContentWidth: CGFloat
    var isDark: Bool
    /// Changes whenever fonts, settings or the appearance change.
    var generation: Int

    init(store: SettingsStore, isDark: Bool, generation: Int) {
        let settings = store.settings
        bodyFont = store.uiFont(for: .assistantMessage)
        userFont = store.uiFont(for: .userMessage)
        thinkingFont = store.uiFont(for: .thinking)
        codeFont = store.uiFont(for: .code)
        metricsFont = store.uiFont(for: .metrics)
        lineHeightMultiple = CGFloat(max(1, min(2.5, settings.lineSpacing)))
        maxContentWidth = CGFloat(max(360, settings.maxMessageWidth))
        self.isDark = isDark
        self.generation = generation
    }

    var paragraphSpacing: CGFloat { (bodyFont.pointSize * 0.6).rounded() }

    /// Inline code: the code font family at the size of the surrounding text.
    func inlineCodeFont(for base: UIFont) -> UIFont {
        FontVariants.resized(codeFont, to: ((base.pointSize * 0.92) * 10).rounded() / 10)
    }

    func headingFont(level: Int, base: UIFont) -> UIFont {
        let scale: CGFloat
        switch level {
        case 1: scale = 1.45
        case 2: scale = 1.25
        case 3: scale = 1.12
        default: scale = 1.0
        }
        return FontVariants.font(FontVariants.resized(base, to: (base.pointSize * scale).rounded()), bold: true, italic: false)
    }

    var codeStyle: CodeHighlighter.Style {
        CodeHighlighter.Style(font: codeFont, textColor: TranscriptColors.text, colors: TranscriptColors.tokenColors, generation: generation)
    }
}

/// Dynamic colors used by the transcript.
@MainActor
enum TranscriptColors {
    static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
    }

    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    static let text = UIColor.label
    static let secondaryText = UIColor.secondaryLabel
    static let tertiaryText = UIColor.tertiaryLabel
    static let link = UIColor.link
    static let separator = UIColor.separator
    static let userBubble = dynamic(light: UIColor(white: 0, alpha: 0.06), dark: UIColor(white: 1, alpha: 0.1))
    static let codeBackground = dynamic(light: hex(0xF6F7F9), dark: hex(0x1B1D22))
    static let codeHeader = dynamic(light: hex(0xECEEF2), dark: hex(0x24272E))
    static let inlineCodeBackground = dynamic(light: UIColor(white: 0, alpha: 0.06), dark: UIColor(white: 1, alpha: 0.1))
    static let quoteBar = dynamic(light: UIColor(white: 0, alpha: 0.18), dark: UIColor(white: 1, alpha: 0.22))
    static let thinkingBar = dynamic(light: UIColor(white: 0, alpha: 0.12), dark: UIColor(white: 1, alpha: 0.14))

    static let tokenColors: [SyntaxTokenKind: UIColor] = Dictionary(uniqueKeysWithValues: SyntaxTokenKind.allCases.map { ($0, makeToken($0)) })

    /// Xcode-like colors in light mode, Atom One Dark-like colors in dark mode.
    private static func makeToken(_ kind: SyntaxTokenKind) -> UIColor {
        switch kind {
        case .keyword: dynamic(light: hex(0xAD3DA4), dark: hex(0xC678DD))
        case .string: dynamic(light: hex(0xC41A16), dark: hex(0x98C379))
        case .comment: dynamic(light: hex(0x707F8C), dark: hex(0x7F848E))
        case .number: dynamic(light: hex(0x1C00CF), dark: hex(0xD19A66))
        case .type: dynamic(light: hex(0x0B4F79), dark: hex(0xE5C07B))
        case .function: dynamic(light: hex(0x326D74), dark: hex(0x61AFEF))
        case .attribute: dynamic(light: hex(0x643820), dark: hex(0xD19A66))
        case .variable: dynamic(light: hex(0x0F68A0), dark: hex(0xE06C75))
        case .property: dynamic(light: hex(0x326D74), dark: hex(0xE06C75))
        case .tag: dynamic(light: hex(0xAD3DA4), dark: hex(0xE06C75))
        case .literal: dynamic(light: hex(0xAD3DA4), dark: hex(0x56B6C2))
        case .meta: dynamic(light: hex(0x643820), dark: hex(0xC678DD))
        case .inserted: dynamic(light: hex(0x1A7F37), dark: hex(0x98C379))
        case .deleted: dynamic(light: hex(0xCF222E), dark: hex(0xE06C75))
        }
    }
}

/// Bold/italic/resized variants of fonts, cached.
@MainActor
enum FontVariants {
    private static var cache: [String: UIFont] = [:]

    static func font(_ base: UIFont, bold: Bool, italic: Bool) -> UIFont {
        guard bold || italic else { return base }
        let key = "\(base.fontName)|\(base.pointSize)|\(bold)|\(italic)"
        if let cached = cache[key] { return cached }
        var traits = base.fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        let descriptor = base.fontDescriptor.withSymbolicTraits(traits) ?? base.fontDescriptor
        let font = UIFont(descriptor: descriptor, size: base.pointSize)
        cache[key] = font
        return font
    }

    static func resized(_ base: UIFont, to size: CGFloat) -> UIFont {
        guard abs(base.pointSize - size) > 0.01 else { return base }
        let key = "\(base.fontName)|\(base.pointSize)|size\(size)"
        if let cached = cache[key] { return cached }
        let font = base.withSize(size)
        cache[key] = font
        return font
    }

    static func clear() {
        cache.removeAll()
    }
}

/// A small least-recently-used cache.
struct LRUCache<Key: Hashable, Value> {
    private var storage: [Key: (value: Value, tick: UInt64)] = [:]
    private var tick: UInt64 = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = max(4, capacity)
    }

    var count: Int { storage.count }

    mutating func value(for key: Key) -> Value? {
        guard let entry = storage[key] else { return nil }
        tick += 1
        storage[key] = (entry.value, tick)
        return entry.value
    }

    mutating func set(_ value: Value, for key: Key) {
        tick += 1
        storage[key] = (value, tick)
        if storage.count > capacity { evict() }
    }

    mutating func removeAll() {
        storage.removeAll()
    }

    private mutating func evict() {
        let drop = storage.count - capacity * 3 / 4
        guard drop > 0 else { return }
        let oldest = storage.sorted { $0.value.tick < $1.value.tick }.prefix(drop).map(\.key)
        for key in oldest { storage[key] = nil }
    }
}

extension NSAttributedString.Key {
    /// Marks a thematic break (drawn as a rule).
    static let transcriptRule = NSAttributedString.Key("GUeeeChat.rule")
    /// Block quote depth (drawn as bars on the leading side).
    static let transcriptQuoteDepth = NSAttributedString.Key("GUeeeChat.quoteDepth")
}
