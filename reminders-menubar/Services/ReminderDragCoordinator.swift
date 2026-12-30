import EventKit
import Foundation

struct ReminderDisplayRow: Identifiable, Equatable {
    let reminderItem: ReminderItem
    let calendarId: String?
    let parentId: String?

    var id: String {
        reminderItem.id
    }

    static func flatten(reminders: [ReminderItem], calendarId: String?) -> [ReminderDisplayRow] {
        var rows: [ReminderDisplayRow] = []
        for item in reminders {
            rows.append(ReminderDisplayRow(reminderItem: item, calendarId: calendarId, parentId: nil))
            for child in item.childReminders {
                rows.append(ReminderDisplayRow(reminderItem: child, calendarId: calendarId, parentId: item.id))
            }
        }
        return rows
    }

    func allowsManualReorder(dueDateOnTop: Bool) -> Bool {
        !(dueDateOnTop && reminderItem.reminder.hasDueDate)
    }
}

struct ReminderMoveResolution: Equatable {
    let sourceId: String
    let targetId: String
    let parentId: String?
    let insertAfter: Bool
}

enum ReminderReorderResolver {
    static func resolveMove(
        in rows: [ReminderDisplayRow],
        fromOffsets: IndexSet,
        toOffset: Int,
        dueDateOnTop: Bool
    ) -> ReminderMoveResolution? {
        guard let sourceIndex = fromOffsets.first,
              rows.indices.contains(sourceIndex) else {
            return nil
        }

        let sourceRow = rows[sourceIndex]
        guard sourceRow.allowsManualReorder(dueDateOnTop: dueDateOnTop) else {
            return nil
        }

        let siblingIndices = rows.indices.filter { index in
            let row = rows[index]
            return row.parentId == sourceRow.parentId
                && row.allowsManualReorder(dueDateOnTop: dueDateOnTop)
        }

        guard siblingIndices.count > 1,
              let sourceSiblingPos = siblingIndices.firstIndex(of: sourceIndex) else {
            return nil
        }

        let otherSiblingIndices = siblingIndices.filter { $0 != sourceIndex }
        let clampedOffset = max(0, min(toOffset, rows.count))

        // Count how many other siblings precede the drop position in the flattened list.
        let targetSiblingPos = otherSiblingIndices.filter { $0 < clampedOffset }.count
        guard targetSiblingPos != sourceSiblingPos else {
            return nil
        }

        if targetSiblingPos < otherSiblingIndices.count {
            let targetRow = rows[otherSiblingIndices[targetSiblingPos]]
            return ReminderMoveResolution(
                sourceId: sourceRow.id,
                targetId: targetRow.id,
                parentId: sourceRow.parentId,
                insertAfter: false
            )
        } else if let lastSiblingIndex = otherSiblingIndices.last {
            let targetRow = rows[lastSiblingIndex]
            return ReminderMoveResolution(
                sourceId: sourceRow.id,
                targetId: targetRow.id,
                parentId: sourceRow.parentId,
                insertAfter: true
            )
        }

        return nil
    }
}
