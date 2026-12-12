import SwiftUI
import OtokuraCore

/// Design tokens for the Otokura dark theme.
public enum OtokuraTheme {
    /// Primary accent color (adaptive album accent overrides this).
    public static let accent = Color(red: 0.95, green: 0.45, blue: 0.25)

    /// Surface colors for the dark theme.
    public static let background = Color(red: 0.07, green: 0.07, blue: 0.09)
    public static let surface = Color(red: 0.12, green: 0.12, blue: 0.15)
    public static let surfaceElevated = Color(red: 0.17, green: 0.17, blue: 0.20)
    public static let separator = Color.white.opacity(0.12)

    /// Corner radii.
    public static let cornerSmall: CGFloat = 8
    public static let cornerMedium: CGFloat = 12
    public static let cornerLarge: CGFloat = 20

    /// Horizontal content padding.
    public static let contentPadding: CGFloat = 16

    /// Standard text styles used across the app.
    public static let titleFont = Font.title2.weight(.semibold)
    public static let sectionFont = Font.title3.weight(.bold)
    public static let bodyFont = Font.body
    public static let captionFont = Font.caption

    /// Applies the dark theme environment to a subtree.
    public struct DarkSchemeModifier: ViewModifier {
        public func body(content: Content) -> some View {
            content
                .preferredColorScheme(.dark)
                .background(OtokuraTheme.background)
        }
    }
}

public extension View {
    /// Applies the Otokura dark theme.
    func otokuraTheme() -> some View {
        modifier(OtokuraTheme.DarkSchemeModifier())
    }

    /// Standard card surface styling.
    func cardSurface(accent: Color? = nil) -> some View {
        background(
            RoundedRectangle(cornerRadius: OtokuraTheme.cornerMedium)
                .fill(OtokuraTheme.surface)
        )
    }
}

public extension BuiltInPreset {
    /// Localized Chinese display name for built-in EQ presets.
    var displayTitle: String {
        switch self {
        case .flat: "平坦"
        case .bassBoost: "重低音"
        case .trebleBoost: "高音增强"
        case .vocalBoost: "人声"
        case .pop: "流行"
        case .rock: "摇滚"
        case .jazz: "爵士"
        case .classical: "古典"
        case .electronic: "电子"
        case .hipHop: "嘻哈"
        }
    }
}
