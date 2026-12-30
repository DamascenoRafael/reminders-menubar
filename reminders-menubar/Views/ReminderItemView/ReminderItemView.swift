import SwiftUI
import EventKit
import Combine

@MainActor
struct ReminderItemView: View {
    @EnvironmentObject private var copyCoordinator: CopyShortcutCoordinator
    @Environment(\.appHasPopoverOpen) private var appHasPopoverOpen
    @ObservedObject private var userPreferences = UserPreferences.shared

    var reminderItem: ReminderItem
    var showCalendarTitle = false
    var renderChildrenInline = true

    @State private var reminderItemIsHovered = false
    @State private var showingEditPopover = false
    @State private var showingRemoveAlert = false
    @State private var showingCopiedToast = false
    @State private var isPendingCompletion = false
    @State private var dateInvalidation = Date()
    @State private var dueDateExpirationCancellable: AnyCancellable?
    @State private var copiedToastDismissWork: DispatchWorkItem?

    var body: some View {
        if reminderItem.reminder.calendar == nil {
            // On macOS 12 the calendar may be nil during delete operation.
            // Returning Empty to avoid issues since calendar is a force unwrap.
            EmptyView()
        } else {
            // .id(dateInvalidation) forces subtree recreation to keep the item view up to date,
            // mainly for relative date descriptions and to reset stale completion state on recurring
            // reminders, where EventKit advances the same object to the next occurrence causing view reuse.
            mainReminderItemView()
                .id(dateInvalidation)
        }
    }

    @ViewBuilder
    private func mainReminderItemView() -> some View {
        rowContentView()

        if renderChildrenInline {
            ForEach(reminderItem.childReminders) { childReminderItem in
                ReminderItemView(reminderItem: childReminderItem)
            }
        }
    }

    @ViewBuilder
    private func rowContentView() -> some View {
        HStack(alignment: .top) {
            ReminderCompleteButton(reminderItem: reminderItem, isPendingCompletion: $isPendingCompletion)

            VStack(spacing: 4) {
                VStack(spacing: 2) {
                    reminderTitleRow()
                    reminderNotesText()
                }

                if !reminderItem.reminder.ekTags.isEmpty {
                    ReminderTagsView(tagNames: reminderItem.reminder.ekTags.map(\.name))
                }

                if let dateDescription = reminderItem.reminder.relativeDateDescription {
                    let isUrgent: Bool = {
                        if #available(macOS 26, *) {
                            return reminderItem.reminder.isUrgent
                        }
                        return false
                    }()

                    HStack(alignment: .bottom) {
                        ReminderDateDescriptionView(
                            dateDescription: dateDescription,
                            isExpired: reminderItem.reminder.isExpired,
                            isUrgent: isUrgent,
                            hasRecurrenceRules: reminderItem.reminder.hasRecurrenceRules,
                            recurrenceRules: reminderItem.reminder.recurrenceRules
                        )

                        if showCalendarTitle {
                            calendarTitleText()
                        }
                    }
                    .padding(.trailing, 8)
                }

                if userPreferences.showExternalLinksInReminderItem {
                    let externalLinks = ReminderExternalLinks(reminder: reminderItem.reminder)
                    if !externalLinks.isEmpty {
                        ReminderExternalLinksView(
                            externalLinks: externalLinks,
                            isCompact: true
                        )
                        .padding(.trailing, 8)
                    }
                }

                let hasDueDate = reminderItem.reminder.relativeDateDescription != nil
                if showCalendarTitle && !hasDueDate {
                    HStack {
                        Spacer()

                        calendarTitleText()
                    }
                    .padding(.trailing, 8)
                }

                Divider()
                    .padding(.top, 2)
                    .opacity(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(isPendingCompletion || reminderItem.reminder.isCompleted ? 0.6 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: isPendingCompletion)
            .allowsHitTesting(!isPendingCompletion && !appHasPopoverOpen.wrappedValue)
            .onTapGesture {
                showingEditPopover = true
            }
        }
        .onHover { isHovered in
            reminderItemIsHovered = isHovered
            if isHovered {
                copyCoordinator.setHovered(reminderId: reminderItem.id) {
                    copyReminderToClipboard()
                }
            } else {
                copyCoordinator.clearIfCurrent(reminderId: reminderItem.id)
            }
        }
        .onDisappear {
            copiedToastDismissWork?.cancel()
            showingCopiedToast = false
            copyCoordinator.clearIfCurrent(reminderId: reminderItem.id)
        }
        .padding(.bottom, 2)
        .padding(.leading, reminderItem.isChild ? 22 : 0)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            dateInvalidation = Date()
        }
        .onAppear {
            subscribeToDueDateExpiration()
        }
        .onChange(of: reminderItem) { _ in
            dateInvalidation = Date()
            subscribeToDueDateExpiration()
        }
        .onChange(of: showingEditPopover) { isOpen in
            appHasPopoverOpen.wrappedValue = isOpen
        }
    }

    private func reminderTitleText() -> Text {
        let titleText = Text(reminderItem.reminder.title.toDetectedLinkAttributedString())

        guard reminderItem.reminder.isFlagged else {
            return titleText
        }

        return Text(Image(rmbSymbol: .flagFill)).foregroundColor(.rmbColor(.flaggedActive))
            + Text(verbatim: " ")
            + titleText
    }

    @ViewBuilder
    private func reminderTitleRow() -> some View {
        ZStack(alignment: .topTrailing) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let badgeLabel = reminderItem.reminder.ekPriority.badgeLabel,
                   let badgeColor = reminderItem.reminder.ekPriority.badgeColor {
                    priorityBadge(label: badgeLabel, color: badgeColor)
                }

                reminderTitleText()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.trailing, 22)

            trailingIndicator()
        }
        .alert(isPresented: $showingRemoveAlert) {
            removeReminderAlert(for: reminderItem.reminder)
        }
    }

    @ViewBuilder
    private func priorityBadge(label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundColor(color)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1)
            .background(
                Capsule()
                    .fill(color.opacity(0.16))
            )
            .overlay(
                Capsule()
                    .strokeBorder(color.opacity(0.35), lineWidth: 0.5)
            )
            .fixedSize()
    }

    @ViewBuilder
    private func trailingIndicator() -> some View {
        if showingCopiedToast {
            HStack(spacing: 4) {
                Image(rmbSymbol: .checkmark)
                Text(rmbLocalized(.copiedToastMessage))
            }
            .font(.footnote.weight(.semibold))
            .foregroundColor(.rmbColor(.successIndicator))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.rmbColor(.buttonHover))
            )
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.3), value: showingCopiedToast)
            .allowsHitTesting(false)
        } else {
            ReminderEllipsisMenuView(
                showingEditPopover: $showingEditPopover,
                showingRemoveAlert: $showingRemoveAlert,
                onCopyReminder: { copyReminderToClipboard() },
                reminder: reminderItem.reminder,
                reminderHasChildren: reminderItem.hasChildren
            )
            .opacity(shouldShowEllipsisButton() ? 1 : 0)
            .popover(isPresented: $showingEditPopover, arrowEdge: .trailing) {
                ReminderEditView(
                    isPresented: $showingEditPopover,
                    reminder: reminderItem.reminder,
                    reminderHasChildren: reminderItem.hasChildren
                )
            }
        }
    }

    @ViewBuilder
    private func reminderNotesText() -> some View {
        if userPreferences.showNotesInReminderItem,
           let notes = reminderItem.reminder.notes,
           !notes.isEmpty {
            Text(notes.toDetectedLinkAttributedString())
                .font(.footnote)
                .foregroundColor(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 22)
        }
    }

    @ViewBuilder
    private func calendarTitleText() -> some View {
        Text(reminderItem.reminder.calendar.title)
            .font(.footnote)
            .foregroundColor(.secondary)
            .fixedSize()
    }

    private func subscribeToDueDateExpiration() {
        dueDateExpirationCancellable?.cancel()
        guard reminderItem.reminder.hasTime,
              let dueDate = reminderItem.reminder.dueDateComponents?.date,
              dueDate.timeIntervalSinceNow > 0 else {
            return
        }

        dueDateExpirationCancellable = Just(())
            .delay(for: .seconds(dueDate.timeIntervalSinceNow), scheduler: RunLoop.main)
            .sink { _ in
                dateInvalidation = Date()
            }
    }

    private func shouldShowEllipsisButton() -> Bool {
        guard !showingCopiedToast else { return false }
        let hoverWithNoPopoverOpen = reminderItemIsHovered && !appHasPopoverOpen.wrappedValue
        return !isPendingCompletion && (hoverWithNoPopoverOpen || showingEditPopover)
    }

    private func copyReminderToClipboard() {
        guard !isPendingCompletion, !showingEditPopover, !appHasPopoverOpen.wrappedValue else { return }
        ReminderCopyService.copyReminder(reminderItem.reminder)
        showingCopiedToast = true

        copiedToastDismissWork?.cancel()
        let work = DispatchWorkItem { showingCopiedToast = false }
        copiedToastDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}

#Preview {
    var reminder: EKReminder {
        let calendar = EKCalendar(for: .reminder, eventStore: .init())
        calendar.color = .systemTeal

        let reminder = EKReminder(eventStore: .init())
        reminder.title = "Look for awesome projects on GitHub"
        reminder.notes = "Review the repository documentation and recent changes."
        reminder.isCompleted = false
        reminder.calendar = calendar
        reminder.addDueDateAndAlarm(for: Date().addingTimeInterval(86_400), withTime: false)

        return reminder
    }
    let reminderItem = ReminderItem(for: reminder)

    ReminderItemView(reminderItem: reminderItem)
        .environmentObject(CopyShortcutCoordinator())
}
