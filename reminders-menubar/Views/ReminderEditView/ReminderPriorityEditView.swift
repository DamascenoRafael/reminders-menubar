import SwiftUI
import EventKit

struct ReminderPriorityEditView: View {
    @Binding var priority: EKReminderPriority

    var body: some View {
        HStack(spacing: 6) {
            Image(rmbSymbol: .priority)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(width: 20)

            priorityButton(for: .none)
            priorityButton(for: .low)
            priorityButton(for: .medium)
            priorityButton(for: .high)
        }
    }

    @ViewBuilder
    private func priorityButton(for priority: EKReminderPriority) -> some View {
        let isSelected = self.priority == priority

        Button {
            self.priority = priority
        } label: {
            HStack(spacing: 4) {
                if let badgeColor = priority.badgeColor {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 7, height: 7)
                }
                Text(priority.title)
            }
            .font(.system(size: 11))
            .frame(height: 20)
            .padding(.horizontal, 8)
        }
        .buttonStyle(.borderless)
        .background(
            isSelected
                ? (priority.badgeColor?.opacity(0.22) ?? Color.rmbColor(.prioritySelectedBackground))
                : Color.secondary.opacity(0.1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

#Preview {
    ReminderPriorityEditView(priority: .constant(.medium))
}
