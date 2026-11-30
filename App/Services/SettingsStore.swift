import GueeeCore
import Observation
import SwiftUI
import UIKit

/// App settings, persisted as JSON in user defaults. Changes apply live in every window.
@MainActor
@Observable
final class SettingsStore {
    private static let key = "GUeeeChat.appSettings"

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
            revision += 1
        }
    }

    /// Bumped on every change (and on Dynamic Type changes); the transcript re-renders when it changes.
    private(set) var revision = 0

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
        NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                FontVariants.clear()
                self?.revision += 1
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func resetToDefaults() {
        settings = AppSettings()
    }

    // MARK: Text size (⌘+ / ⌘− / ⌘0 with a hardware keyboard)

    func increaseTextSize() { settings.textScale = min(2.0, ((settings.textScale + 0.1) * 10).rounded() / 10) }
    func decreaseTextSize() { settings.textScale = max(0.7, ((settings.textScale - 0.1) * 10).rounded() / 10) }
    func resetTextSize() { settings.textScale = 1 }

    // MARK: Fonts

    /// The font for a text role: the role's size from Settings (at the default Dynamic Type size),
    /// scaled by the user's Dynamic Type setting.
    func uiFont(for role: TextRole, weight: UIFont.Weight = .regular) -> UIFont {
        Self.uiFont(settings.font(for: role), monospaced: role == .code, weight: weight, textStyle: Self.textStyle(for: role))
    }

    func font(for role: TextRole) -> Font {
        Font(uiFont(for: role))
    }

    static func textStyle(for role: TextRole) -> UIFont.TextStyle {
        switch role {
        case .input, .userMessage, .assistantMessage: .body
        case .thinking: .callout
        case .code: .callout
        case .metrics: .caption1
        }
    }

    static func uiFont(_ spec: FontSpec, monospaced: Bool = false, weight: UIFont.Weight = .regular, textStyle: UIFont.TextStyle = .body) -> UIFont {
        let size = CGFloat(spec.size)
        let base: UIFont
        switch spec.family {
        case "SF Mono", "System Monospaced":
            base = .monospacedSystemFont(ofSize: size, weight: weight)
        case "New York", "System Serif":
            let descriptor = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.serif)
            base = descriptor.map { UIFont(descriptor: $0, size: size) } ?? .systemFont(ofSize: size, weight: weight)
        case "SF Pro Rounded", "System Rounded":
            let descriptor = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.rounded)
            base = descriptor.map { UIFont(descriptor: $0, size: size) } ?? .systemFont(ofSize: size, weight: weight)
        case let family? where !family.isEmpty:
            base = UIFont(name: family, size: size) ?? (monospaced ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight))
        default:
            base = monospaced ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        }
        return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: base)
    }

    /// Font families offered in Settings → Text.
    static let familyChoices: [(label: String, value: String?)] = [
        ("System", nil),
        ("System Rounded", "System Rounded"),
        ("System Serif", "System Serif"),
        ("System Monospaced", "System Monospaced"),
    ]

    var colorScheme: ColorScheme? {
        switch settings.colorScheme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
