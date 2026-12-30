import EventKit

struct CalendarReminderList: Identifiable, Equatable {
    let id: String
    let calendar: EKCalendar
    let reminders: [ReminderItem]
    
    init(for calendar: EKCalendar, with reminderItems: [ReminderItem], preserveOrder: Bool = false) {
        self.id = calendar.calendarIdentifier
        self.calendar = calendar
        self.reminders = preserveOrder ? reminderItems : reminderItems.sortedReminders
    }
}
