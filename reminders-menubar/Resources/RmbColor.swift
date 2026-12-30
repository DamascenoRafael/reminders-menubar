import SwiftUI

enum RmbColor {
    // Transparency-adaptive
    case backgroundTheme(isTransparent: Bool)
    case textFieldBackground(isTransparent: Bool)
    // Fixed
    case buttonHover
    case borderContrast
    case tagHighlight
    case dateHighlight
    case priorityHighlight
    case priorityHigh
    case priorityMedium
    case priorityLow
    case urgentHighlight
    case flaggedHighlight
    case prioritySelectedBackground
    case urgentActive
    case flaggedActive
    case confirmButtonBackground
    case upcomingSectionTitle
    case recentSectionTitle
    case expiredDate
    case destructiveAction
    case successIndicator

    var color: Color {
        switch self {
        case .backgroundTheme(let isTransparent):
            return adaptiveColor(
                "backgroundTheme",
                isTransparent: isTransparent
            )
        case .textFieldBackground(let isTransparent):
            return adaptiveColor(
                "textFieldBackground",
                isTransparent: isTransparent,
                transparentVariant: "textFieldBackgroundTransparent"
            )
        case .buttonHover:
            return Color("buttonHover")
        case .borderContrast:
            return Color("borderContrast")
        case .tagHighlight:
            return .purple
        case .dateHighlight:
            return .blue
        case .priorityHighlight:
            return .red
        case .priorityHigh:
            return .red
        case .priorityMedium:
            return .orange
        case .priorityLow:
            return .blue
        case .urgentHighlight:
            return .purple
        case .flaggedHighlight:
            return .orange
        case .prioritySelectedBackground:
            return .accentColor.opacity(0.4)
        case .urgentActive:
            return .purple
        case .flaggedActive:
            return .orange
        case .confirmButtonBackground:
            return .accentColor
        case .upcomingSectionTitle:
            return .red
        case .recentSectionTitle:
            return .red
        case .expiredDate:
            return .red
        case .destructiveAction:
            return .red
        case .successIndicator:
            return .green
        }
    }

    var nsColor: NSColor {
        NSColor(color)
    }

    private func adaptiveColor(
        _ name: String,
        isTransparent: Bool,
        transparentVariant: String? = nil
    ) -> Color {
        guard isTransparent else {
            return Color(name)
        }

        if let transparentVariant {
            return Color(transparentVariant)
        }

        return Color(name).opacity(0.3)
    }
}
