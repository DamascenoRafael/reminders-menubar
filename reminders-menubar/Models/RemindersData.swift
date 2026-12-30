import SwiftUI
import Combine
import EventKit

@MainActor
class RemindersData: ObservableObject {
    private var cancellationTokens: [AnyCancellable] = []
    private let previewService = MenuBarPreviewService()
    private var isSuppressingSortingPreferenceUpdate = false

    init() {
        addObservers()
        Task {
            await update()
        }
    }

    private func addObservers() {
        addDataObservers()
        addUpcomingObservers()
        addTagObservers()
        addMenuBarObservers()
        addSearchObservers()
    }

    private func addDataObservers() {
        Publishers.MergeMany(
            NotificationCenter.default.publisher(for: .EKEventStoreChanged),
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged),
            NotificationCenter.default.publisher(for: .remindersDataShouldUpdate)
        )
        .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            Task {
                await self?.update()
            }
        }
        .store(in: &cancellationTokens)

        Publishers.MergeMany(
            UserPreferences.shared.$showRemindersWithDueDateOnTop.map { _ in }.eraseToAnyPublisher(),
            UserPreferences.shared.$sortRemindersByFlagAndPriority.map { _ in }.eraseToAnyPublisher(),
            UserPreferences.shared.$reminderSortingOrder.map { _ in }.eraseToAnyPublisher(),
            $calendarIdentifiersFilter.removeDuplicates().map { _ in }.eraseToAnyPublisher()
        )
        .dropFirst()
        .sink { [weak self] _ in
            guard let self, !self.isSuppressingSortingPreferenceUpdate else { return }
            Task {
                await self.update()
            }
        }
        .store(in: &cancellationTokens)
    }

    private func addUpcomingObservers() {
        Publishers.MergeMany(
            UserPreferences.shared.$upcomingRemindersInterval.map { _ in }.eraseToAnyPublisher(),
            UserPreferences.shared.$filterUpcomingRemindersByCalendar.map { _ in }.eraseToAnyPublisher()
        )
        .dropFirst()
        .sink { [weak self] _ in
            Task {
                guard let self else { return }
                self.upcomingReminders = await self.getUpcomingReminders()
            }
        }
        .store(in: &cancellationTokens)
    }

    private func addTagObservers() {
        Publishers.MergeMany(
            $tagsFilter.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            UserPreferences.shared.$filterTagRemindersByCalendar.map { _ in }.eraseToAnyPublisher()
        )
        .dropFirst()
        .sink { [weak self] _ in
            Task {
                guard let self else { return }
                self.filteredTagReminderLists = await self.getTagReminders()
            }
        }
        .store(in: &cancellationTokens)
    }

    private func addMenuBarObservers() {
        UserPreferences.shared.$menuBarCounterType
            .dropFirst()
            .sink { [weak self] _ in
                Task {
                    guard let self else { return }
                    self.updateMenuBarCount(to: await self.getMenuBarCount())
                }
            }
            .store(in: &cancellationTokens)

        UserPreferences.shared.$filterMenuBarContentByCalendar
            .dropFirst()
            .sink { [weak self] _ in
                Task {
                    guard let self else { return }
                    self.updateMenuBarCount(to: await self.getMenuBarCount())
                    await self.refreshPreview()
                }
            }
            .store(in: &cancellationTokens)

        UserPreferences.shared.$menuBarReminderPreviewEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task {
                    guard let self else { return }
                    await self.refreshPreview()
                }
            }
            .store(in: &cancellationTokens)

        Publishers.MergeMany(
            UserPreferences.shared.$reminderMenuBarIcon.map { _ in }.eraseToAnyPublisher(),
            UserPreferences.shared.$hideMenuBarIconWhenContentIsShown.map { _ in }.eraseToAnyPublisher()
        )
        .dropFirst()
        .sink { _ in
            AppDelegate.shared.loadMenuBarIcon()
        }
        .store(in: &cancellationTokens)
    }

    private func addSearchObservers() {
        $searchText
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .combineLatest($searchableReminders)
            .sink { [weak self] query, cached in
                guard let self else { return }
                guard showingSearch, !query.isEmpty, let cached else {
                    searchResults = nil
                    return
                }
                searchResults = RemindersService.shared.searchReminders(
                    matching: query,
                    in: cached
                )
            }
            .store(in: &cancellationTokens)
    }

    @Published var availableCalendars: [EKCalendar] = []

    @Published var availableTags: [Tag] = []

    @Published var upcomingReminders: [ReminderItem] = []

    @Published private var filteredCalendarReminderLists: [CalendarReminderList] = []

    @Published private var filteredTagReminderLists: [TagReminderList] = []

    var orderedFilteredSections: [ReminderListSection] {
        let reminderIdsToExclude = upcomingReminderIdsToExcludeFromLists
        let calendarSections = filteredCalendarReminderLists.map {
            let exclusionResult = ReminderItemTree.excluding(
                reminderIds: reminderIdsToExclude,
                from: $0.reminders
            )
            return ReminderListSection.calendar(
                CalendarReminderList(
                    for: $0.calendar,
                    with: exclusionResult.reminders,
                    preserveOrder: true
                ),
                hiddenUpcomingReminderCount: exclusionResult.excludedCount
            )
        }
        let tagSections = filteredTagReminderLists.map {
            let exclusionResult = ReminderItemTree.excluding(
                reminderIds: reminderIdsToExclude,
                from: $0.reminders
            )
            return ReminderListSection.tag(
                TagReminderList(
                    for: $0.tag,
                    with: exclusionResult.reminders
                ),
                hiddenUpcomingReminderCount: exclusionResult.excludedCount
            )
        }

        if UserPreferences.shared.showTagsBeforeCalendars {
            return tagSections + calendarSections
        }
        return calendarSections + tagSections
    }

    private var upcomingReminderIdsToExcludeFromLists: Set<String> {
        guard UserPreferences.shared.showUpcomingReminders,
              UserPreferences.shared.hideUpcomingRemindersFromLists else {
            return []
        }
        return Set(upcomingReminders.map(\.id))
    }

    @Published var recentReminders: [ReminderItem]?

    @Published var showingRecentReminders: Bool = false {
        didSet {
            if showingRecentReminders {
                showingSearch = false
                Task {
                    self.recentReminders = await fetchRecentReminders()
                }
            } else {
                recentReminders = nil
            }
        }
    }

    @Published var showingSearch: Bool = false {
        didSet {
            if showingSearch {
                showingRecentReminders = false
                Task {
                    self.searchableReminders = await RemindersService.shared.fetchAllReminders()
                }
            } else {
                searchText = ""
                searchResults = nil
                searchableReminders = nil
            }
        }
    }

    @Published var searchText: String = ""

    @Published var searchResults: [ReminderItem]?

    @Published private var searchableReminders: [EKReminder]?

    @Published var calendarIdentifiersFilter: [String] = {
        guard let identifiers = UserPreferences.shared.preferredCalendarIdentifiersFilter else {
            // NOTE: On first use it will load all reminder lists.
            let allCalendars = RemindersService.shared.getCalendars()
            return allCalendars.map({ $0.calendarIdentifier })
        }

        return identifiers
    }() {
        didSet {
            UserPreferences.shared.preferredCalendarIdentifiersFilter = calendarIdentifiersFilter
        }
    }

    @Published var tagsFilter: [Tag] = {
        return (UserPreferences.shared.preferredTagsFilter ?? []).map { Tag($0) }
    }() {
        didSet {
            UserPreferences.shared.preferredTagsFilter = tagsFilter.map(\.name)
        }
    }

    @Published var calendarForSaving: EKCalendar? = {
        guard RemindersService.shared.isAuthorized else {
            return nil
        }

        guard let identifier = UserPreferences.shared.preferredCalendarIdentifierForSaving,
              let calendar = RemindersService.shared.getCalendar(withIdentifier: identifier) else {
            return RemindersService.shared.getDefaultCalendar()
        }

        return calendar
    }() {
        didSet {
            let identifier = calendarForSaving?.calendarIdentifier
            UserPreferences.shared.preferredCalendarIdentifierForSaving = identifier
        }
    }

    func update() async {
        // Validate filter — remove stale calendars that no longer exist
        let calendars = RemindersService.shared.getCalendars()
        let calendarsSet = Set(calendars.map({ $0.calendarIdentifier }))
        self.availableCalendars = calendars
        self.calendarIdentifiersFilter = self.calendarIdentifiersFilter.filter({ calendarsSet.contains($0) })
        CalendarParser.updateShared(with: calendars)

        // Validate filter — remove stale tags that no longer exist
        let tags = await RemindersService.shared.getAllTags()
        self.availableTags = tags
        self.tagsFilter = self.tagsFilter.filter({ tags.contains($0) })
        TagParser.updateShared(with: tags)

        // Fetch reminder data with validated filters
        self.filteredCalendarReminderLists =
            await RemindersService.shared.getReminders(of: self.calendarIdentifiersFilter)
        self.upcomingReminders = await getUpcomingReminders()
        self.filteredTagReminderLists = await getTagReminders()

        // Update menu bar
        self.updateMenuBarCount(to: await getMenuBarCount())
        await self.refreshPreview()

        // Update search data
        if showingRecentReminders {
            self.recentReminders = await fetchRecentReminders()
        }
    }
    
    private func getUpcomingReminders() async -> [ReminderItem] {
        let calendarFilter = UserPreferences.shared.filterUpcomingRemindersByCalendar
            ? self.calendarIdentifiersFilter
            : nil

        return await RemindersService.shared.getUpcomingReminders(
            UserPreferences.shared.upcomingRemindersInterval,
            for: calendarFilter
        )
    }

    private func getTagReminders() async -> [TagReminderList] {
        guard !tagsFilter.isEmpty else { return [] }

        let calendarFilter = UserPreferences.shared.filterTagRemindersByCalendar
            ? self.calendarIdentifiersFilter
            : nil

        return await RemindersService.shared.getReminders(
            byTags: self.tagsFilter,
            calendarIdentifiers: calendarFilter
        )
    }

    private func fetchRecentReminders() async -> [ReminderItem] {
        return await RemindersService.shared.getRecentReminders()
    }

    private func getMenuBarCount() async -> Int {
        let calendarFilter = UserPreferences.shared.filterMenuBarContentByCalendar
            ? self.calendarIdentifiersFilter
            : nil

        switch UserPreferences.shared.menuBarCounterType {
        case .due:
            return await RemindersService.shared.getUpcomingReminders(.due, for: calendarFilter).count
        case .today:
            return await RemindersService.shared.getUpcomingReminders(.today, for: calendarFilter).count
        case .allReminders:
            // getUpcomingReminders only returns dated reminders.
            // `.allReminders` must include reminders with no due date.
            return await RemindersService.shared.getAllIncompleteRemindersCount(for: calendarFilter)
        case .disabled:
            return -1
        }
    }

    private func updateMenuBarCount(to count: Int) {
        AppDelegate.shared.updateMenuBarCount(to: count)
    }

    private func refreshPreview() async {
        let calendarFilter = UserPreferences.shared.filterMenuBarContentByCalendar
            ? calendarIdentifiersFilter
            : nil
        await previewService.refresh(calendarFilter: calendarFilter)
    }

    func optimisticallyRemove(reminderItem: ReminderItem) {
        let idsToRemove = Set([reminderItem.id] + reminderItem.childReminders.map(\.id))

        filteredCalendarReminderLists = filteredCalendarReminderLists.map { list in
            let filtered = list.reminders.filter { !idsToRemove.contains($0.id) }
            return CalendarReminderList(for: list.calendar, with: filtered)
        }

        filteredTagReminderLists = filteredTagReminderLists.map { list in
            let filtered = list.reminders.filter { !idsToRemove.contains($0.id) }
            return TagReminderList(for: list.tag, with: filtered)
        }

        upcomingReminders = upcomingReminders.filter { !idsToRemove.contains($0.id) }
    }

    func moveFlattenedReminders(
        in rows: [ReminderDisplayRow],
        calendarId: String,
        fromOffsets: IndexSet,
        toOffset: Int
    ) {
        guard UserPreferences.shared.reminderSortingOrder == .defaultOrder,
              let resolution = ReminderReorderResolver.resolveMove(
                  in: rows,
                  fromOffsets: fromOffsets,
                  toOffset: toOffset,
                  dueDateOnTop: UserPreferences.shared.showRemindersWithDueDateOnTop
              ) else {
            return
        }

        reorderReminder(
            calendarId: calendarId,
            parentId: resolution.parentId,
            sourceId: resolution.sourceId,
            targetId: resolution.targetId,
            insertAfter: resolution.insertAfter
        )
    }

    func reorderReminder(
        calendarId: String,
        parentId: String?,
        sourceId: String,
        targetId: String,
        insertAfter: Bool
    ) {
        guard sourceId != targetId,
              let listIndex = filteredCalendarReminderLists.firstIndex(where: { $0.id == calendarId }) else {
            return
        }

        let list = filteredCalendarReminderLists[listIndex]
        let sourceReminder: EKReminder
        let targetReminder: EKReminder
        let parentReminder: EKReminder?
        let reorderedSiblings: [ReminderItem]
        let updatedReminders: [ReminderItem]

        if let parentId {
            guard let parentIndex = list.reminders.firstIndex(where: { $0.id == parentId }) else {
                return
            }
            let parentItem = list.reminders[parentIndex]
            guard let reordered = Self.reorderedItems(
                in: parentItem.childReminders,
                sourceId: sourceId,
                targetId: targetId,
                insertAfter: insertAfter
            ) else {
                return
            }
            sourceReminder = reordered.source.reminder
            targetReminder = reordered.target.reminder
            parentReminder = parentItem.reminder
            reorderedSiblings = reordered.items

            var newTopLevel = list.reminders
            newTopLevel[parentIndex] = ReminderItem(
                for: parentItem.reminder,
                isChild: parentItem.isChild,
                withChildren: reordered.items,
                preserveChildrenOrder: true
            )
            updatedReminders = newTopLevel
        } else {
            guard let reordered = Self.reorderedItems(
                in: list.reminders,
                sourceId: sourceId,
                targetId: targetId,
                insertAfter: insertAfter
            ) else {
                return
            }
            sourceReminder = reordered.source.reminder
            targetReminder = reordered.target.reminder
            parentReminder = nil
            reorderedSiblings = reordered.items
            updatedReminders = reordered.items
        }

        let crossesFlagOrPriority = UserPreferences.shared.sortRemindersByFlagAndPriority
            && !Self.haveSameFlagAndPriorityGroup(sourceReminder, targetReminder)

        let saved: Bool
        if crossesFlagOrPriority {
            let dueDateOnTop = UserPreferences.shared.showRemindersWithDueDateOnTop
            let remindersToPersist = reorderedSiblings
                .filter { !(dueDateOnTop && $0.reminder.hasDueDate) }
                .map(\.reminder)
            saved = RemindersService.shared.reorder(
                reminders: remindersToPersist,
                in: list.calendar,
                parentReminder: parentReminder
            )
        } else {
            saved = RemindersService.shared.reorder(
                reminder: sourceReminder,
                relativeTo: targetReminder,
                insertAfter: insertAfter,
                parentReminder: parentReminder
            )
        }

        guard saved else {
            return
        }

        if crossesFlagOrPriority {
            isSuppressingSortingPreferenceUpdate = true
            UserPreferences.shared.sortRemindersByFlagAndPriority = false
            isSuppressingSortingPreferenceUpdate = false
        }

        var updatedLists = filteredCalendarReminderLists
        updatedLists[listIndex] = CalendarReminderList(
            for: list.calendar,
            with: updatedReminders,
            preserveOrder: true
        )
        filteredCalendarReminderLists = updatedLists
    }

    private static func haveSameFlagAndPriorityGroup(_ lhs: EKReminder, _ rhs: EKReminder) -> Bool {
        if lhs.isFlagged != rhs.isFlagged {
            return false
        }
        if lhs.isFlagged {
            return true
        }
        return lhs.ekPriority == rhs.ekPriority
    }

    private static func reorderedItems(
        in items: [ReminderItem],
        sourceId: String,
        targetId: String,
        insertAfter: Bool
    ) -> (items: [ReminderItem], source: ReminderItem, target: ReminderItem)? {
        guard let sourceIndex = items.firstIndex(where: { $0.id == sourceId }),
              let targetIndex = items.firstIndex(where: { $0.id == targetId }),
              sourceIndex != targetIndex else {
            return nil
        }

        let sourceItem = items[sourceIndex]
        let targetItem = items[targetIndex]

        var reordered = items
        reordered.remove(at: sourceIndex)
        guard let adjustedTargetIndex = reordered.firstIndex(where: { $0.id == targetId }) else {
            return nil
        }

        let insertionIndex = insertAfter ? adjustedTargetIndex + 1 : adjustedTargetIndex
        reordered.insert(sourceItem, at: insertionIndex)

        guard reordered.map(\.id) != items.map(\.id) else {
            return nil
        }

        return (reordered, sourceItem, targetItem)
    }
}
