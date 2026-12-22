import SwiftUI

/// Board color schemes (the app's "Board Colors" setting). Each palette is
/// a light-square / dark-square pair plus the coordinate-label tint for each.
enum BoardPalette: String, CaseIterable, Identifiable {
    case classic
    case blue
    case slate

    var id: String { rawValue }

    var label: String {
        switch self {
        case .classic: return "Classic"
        case .blue: return "Tournament Blue"
        case .slate: return "Slate"
        }
    }

    var light: Color {
        switch self {
        case .classic: return Color(red: 0.93, green: 0.87, blue: 0.75)
        case .blue: return Color(red: 0.87, green: 0.90, blue: 0.95)
        case .slate: return Color(red: 0.84, green: 0.85, blue: 0.86)
        }
    }

    var dark: Color {
        switch self {
        case .classic: return Color(red: 0.70, green: 0.55, blue: 0.40)
        case .blue: return Color(red: 0.42, green: 0.55, blue: 0.72)
        case .slate: return Color(red: 0.42, green: 0.45, blue: 0.48)
        }
    }

    /// Coordinate labels: opposite the square color for contrast.
    var lightCoord: Color {
        switch self {
        case .classic: return Color(red: 0.44, green: 0.32, blue: 0.20)
        case .blue: return Color(red: 0.25, green: 0.33, blue: 0.45)
        case .slate: return Color(red: 0.25, green: 0.27, blue: 0.29)
        }
    }

    var darkCoord: Color {
        switch self {
        case .classic: return Color(red: 0.94, green: 0.89, blue: 0.77)
        case .blue: return Color(red: 0.88, green: 0.91, blue: 0.96)
        case .slate: return Color(red: 0.86, green: 0.87, blue: 0.88)
        }
    }
}