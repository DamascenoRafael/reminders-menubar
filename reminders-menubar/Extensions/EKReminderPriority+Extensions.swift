import SwiftUI
import EventKit

extension EKReminderPriority {
    var rmbSymbol: RmbSymbol? {
        switch self {
        case .high:
            return .priorityHigh
        case .medium:
            return .priorityMedium
        case .low:
            return .priorityLow
        default:
            return nil
        }
    }

    var badgeLabel: String? {
        switch self {
        case .high:
            return "P0"
        case .medium:
            return "P1"
        case .low:
            return "P2"
        default:
            return nil
        }
    }

    var badgeColor: Color? {
        switch self {
        case .high:
            return .rmbColor(.priorityHigh)
        case .medium:
            return .rmbColor(.priorityMedium)
        case .low:
            return .rmbColor(.priorityLow)
        default:
            return nil
        }
    }

    var title: String {
        switch self {
        case .high:
            rmbLocalized(.editReminderPriorityHighOption)
        case .medium:
            rmbLocalized(.editReminderPriorityMediumOption)
        case .low:
            rmbLocalized(.editReminderPriorityLowOption)
        default:
            rmbLocalized(.editReminderPriorityNoneOption)
        }
    }
}
