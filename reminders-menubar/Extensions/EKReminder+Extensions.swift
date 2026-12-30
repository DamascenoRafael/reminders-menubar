import EventKit

extension EKReminder {
    // MARK: - Computed properties

    private var maxDueDate: Date? {
        guard let date = dueDateComponents?.date else {
            return nil
        }
        
        if hasTime {
            // if the reminder has a time then it expires after its own date.
            return date
        }

        // if the reminder doesn’t have a time then it expires the next day.
        return Calendar.current.date(byAdding: .day, value: 1, to: date)
    }
    
    var hasDueDate: Bool {
        return dueDateComponents != nil
    }
    
    var hasTime: Bool {
        return dueDateComponents?.hour != nil
    }
    
    var ekPriority: EKReminderPriority {
        get {
            return EKReminderPriority(rawValue: UInt(self.priority)) ?? .none
        }
        set {
            self.priority = Int(newValue.rawValue)
        }
    }
    
    var isExpired: Bool {
        maxDueDate?.isPast ?? false
    }
    
    var relativeDateDescription: String? {
        guard let date = dueDateComponents?.date else {
            return nil
        }
        
        return date.relativeDateDescription(withTime: hasTime)
    }

    // MARK: - Date and recurrence helpers

    func removeDueDateAndAlarms() {
        dueDateComponents = nil
        alarms?.forEach { alarm in
            removeAlarm(alarm)
        }
    }

    func removeAllRecurrenceRules() {
        recurrenceRules?.forEach { rule in
            removeRecurrenceRule(rule)
        }
    }

    func addDueDateAndAlarm(for date: Date, withTime hasTime: Bool) {
        let dateComponents = date.dateComponents(withTime: hasTime)
        dueDateComponents = dateComponents

        // NOTE: In Apple Reminders only reminders with time have an alarm.
        if hasTime {
            let ekAlarm = EKAlarm(absoluteDate: dateComponents.date!)
            addAlarm(ekAlarm)
        }
    }
    
    // MARK: - Private API access

    // NOTE: This is a workaround to access the URL saved in a reminder.
    // This property is not accessible through the conventional API.
    var attachedUrl: URL? {
        guard let backingObject = reminderBackingObject,
              let attachments = performPrivateSelector("attachments", on: backingObject) as? [AnyObject] else {
            return nil
        }
        
        for item in attachments {
            // NOTE: Attachments can be of type REMURLAttachment or REMImageAttachment.
            let attachmentType = type(of: item).description()
            guard attachmentType == "REMURLAttachment" else {
                continue
            }

            if let url = performPrivateSelector("url", on: item) as? URL {
                return url
            }
        }
        
        return nil
    }
    
    // NOTE: This is a workaround to access the mail linked to a reminder.
    // This property is not accessible through the conventional API.
    var mailUrl: URL? {
        guard let backingObject = reminderBackingObject,
              let userActivity = performPrivateSelector("userActivity", on: backingObject),
              let userActivityStorageData = performPrivateSelector("storage", on: userActivity) as? Data else {
            return nil
        }
        
        // NOTE: UserActivity type is UniversalLink, so in theory it could be targeting apps other than Mail.
        // If it starts with "message:" then it is related to Mail.
        guard let userActivityStorageString = String(bytes: userActivityStorageData, encoding: .utf8),
              userActivityStorageString.starts(with: "message:") else {
            return nil
        }
        
        return URL(string: userActivityStorageString)
    }
    
    // NOTE: This is a workaround to access the parent reminder id of a reminder.
    // This property is not accessible through the conventional API.
    var parentId: String? {
        guard let backingObject = reminderBackingObject,
              let parentReminder = performPrivateSelector("parentReminderID", on: backingObject),
              let parentReminderId = performPrivateSelector("uuid", on: parentReminder) as? UUID else {
            return nil
        }
        
        return parentReminderId.uuidString
    }

    // NOTE: This is a workaround to access the tags (hashtags) saved in a reminder.
    // This property is not accessible through the conventional API.
    var ekTags: [Tag] {
        guard let backingObject = reminderBackingObject,
              let hashtags = performPrivateSelector("hashtags", on: backingObject) as? NSSet else {
            return []
        }

        return hashtags.allObjects.compactMap {
            performPrivateSelector("name", on: $0 as AnyObject) as? String
        }
        .map { Tag($0) }
        .sorted()
    }

    // NOTE: This is a workaround to access the flagged state of a reminder.
    // This property is not accessible through the conventional API.
    var isFlagged: Bool {
        guard let backingObject = reminderBackingObject else { return false }
        return performPrivateBoolGetter("flagged", on: backingObject)
    }

    // NOTE: This is a workaround to access the urgent state of a reminder.
    // This property is not accessible through the conventional API.
    @available(macOS 26, *)
    var isUrgent: Bool {
        guard let backingObject = reminderBackingObject else { return false }
        return performPrivateBoolGetter("isUrgentStateEnabledForCurrentUser", on: backingObject)
    }

    var reminderBackingObject: AnyObject? {
        guard let backingObject = performPrivateSelector("backingObject", on: self) else {
            return nil
        }
        return performPrivateSelector("_reminder", on: backingObject)
    }

    private func performPrivateSelector(
        _ name: String,
        on object: AnyObject,
        with arg: AnyObject? = nil
    ) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        if let arg {
            return object.perform(selector, with: arg)?.takeUnretainedValue()
        }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private func performPrivateBoolGetter(
        _ name: String,
        on object: AnyObject
    ) -> Bool {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return false }
        return object.perform(selector) != nil
    }

    // MARK: - Update reminder methods

    func update(with rmbReminder: RmbReminder) {
        let trimmedTitle = rmbReminder.title.trimmingCharacters(in: .whitespaces)
        if !trimmedTitle.isEmpty {
            title = trimmedTitle
        }
        
        notes = rmbReminder.notes
        
        // NOTE: Preventing unnecessary dueDate/EKAlarm overwriting.
        if rmbReminder.hasDateChanges {
            removeDueDateAndAlarms()
            if rmbReminder.hasDueDate {
                addDueDateAndAlarm(for: rmbReminder.date, withTime: rmbReminder.hasTime)
            }
        }
        
        // NOTE: Preventing unnecessary recurrence overwriting.
        if rmbReminder.hasRecurrenceChanges {
            switch rmbReminder.recurrence {
            case .custom:
                // NOTE: Custom recurrence should not be modified; preserve original rules
                break
            case .none:
                removeAllRecurrenceRules()
            case .daily, .weekly, .monthly, .yearly:
                removeAllRecurrenceRules()
                if let rule = rmbReminder.recurrence.ekRecurrenceRule {
                    addRecurrenceRule(rule)
                }
            }
        }
        
        ekPriority = rmbReminder.priority
        calendar = rmbReminder.calendar
    }

    func updateTags(_ newTags: [Tag]) {
        guard Set(ekTags) != Set(newTags) else {
            return
        }

        guard let (saveRequest, hashtagContext) = createSaveRequest(context: "hashtagContext") else {
            return
        }

        // NOTE: Remove all existing hashtags
        _ = performPrivateSelector("removeAllHashtags", on: hashtagContext)

        // NOTE: Add new tags. Abort save if we can't add them to prevent partial state
        if !newTags.isEmpty {
            let addHashtagSel = NSSelectorFromString("addHashtagWithType:name:")
            guard hashtagContext.responds(to: addHashtagSel),
                  let hashtagContextClass = object_getClass(hashtagContext),
                  let addMethod = class_getInstanceMethod(hashtagContextClass, addHashtagSel),
                  method_getNumberOfArguments(addMethod) == 4 else {
                return
            }
            let imp = method_getImplementation(addMethod)
            typealias AddFunc = @convention(c) (AnyObject, Selector, Int, AnyObject) -> Void
            let addFunc = unsafeBitCast(imp, to: AddFunc.self)
            for tag in newTags {
                addFunc(hashtagContext, addHashtagSel, 0, tag.name as NSString)
            }
        }

        commitSaveRequest(saveRequest)
    }

    // NOTE: This is a workaround to set the flagged state of a reminder.
    // This property is not accessible through the conventional API.
    func updateFlagged(_ newValue: Bool) {
        guard isFlagged != newValue else { return }

        guard let (saveRequest, flaggedContext) = createSaveRequest(context: "flaggedContext") else {
            return
        }

        flaggedContext.setValue(NSNumber(value: newValue), forKey: "flagged")
        commitSaveRequest(saveRequest)
    }

    // NOTE: This is a workaround to set the urgent state of a reminder.
    // This property is not accessible through the conventional API.
    @available(macOS 26, *)
    func updateUrgent(_ newValue: Bool) {
        guard isUrgent != newValue else { return }

        guard let (saveRequest, urgentAlarmContext) = createSaveRequest(context: "urgentAlarmContext") else {
            return
        }

        urgentAlarmContext.setValue(NSNumber(value: newValue), forKey: "isUrgentStateEnabledForCurrentUser")
        commitSaveRequest(saveRequest)
    }

    // MARK: - Private API save helpers

    /// NOTE: Creates a REMSaveRequest, registers the reminder for update, and retrieves the named context.
    /// Returns the save request and context, or nil if any step fails.
    private func createSaveRequest(
        context contextName: String
    ) -> (saveRequest: AnyObject, context: AnyObject)? {
        guard let backingObject = reminderBackingObject,
              let store = performPrivateSelector("store", on: backingObject),
              let saveRequestClass: AnyObject = NSClassFromString("REMSaveRequest"),
              let allocedClass = performPrivateSelector("alloc", on: saveRequestClass),
              let saveRequest = performPrivateSelector("initWithStore:", on: allocedClass, with: store),
              let changeItem = performPrivateSelector("updateReminder:", on: saveRequest, with: backingObject),
              let context = performPrivateSelector(contextName, on: changeItem) else {
            return nil
        }
        return (saveRequest, context)
    }

    /// NOTE: Commits the save request synchronously.
    @discardableResult
    func commitSaveRequest(_ saveRequest: AnyObject) -> Bool {
        let saveSyncSel = NSSelectorFromString("saveSynchronouslyWithError:")
        guard saveRequest.responds(to: saveSyncSel),
              let saveRequestClass = object_getClass(saveRequest),
              let saveMethod = class_getInstanceMethod(saveRequestClass, saveSyncSel) else {
            return false
        }

        let imp = method_getImplementation(saveMethod)
        typealias SaveFunc = @convention(c) (
            AnyObject,
            Selector,
            AutoreleasingUnsafeMutablePointer<NSError?>?
        ) -> ObjCBool
        let saveFunc = unsafeBitCast(imp, to: SaveFunc.self)
        var error: NSError?
        let saved = saveFunc(saveRequest, saveSyncSel, &error).boolValue
        if let error {
            print("Error committing REMSaveRequest:", error.localizedDescription)
        }
        return saved
    }

    // NOTE: Reorders this reminder relative to a sibling reminder inside the same list (or same parent reminder
    // for subtasks) using ReminderKit private APIs so that the manual order syncs with Apple Reminders.
    @discardableResult
    func reorder(relativeTo sibling: EKReminder, insertAfter: Bool, parentReminder: EKReminder? = nil) -> Bool {
        guard let sourceBacking = reminderBackingObject,
              let targetBacking = sibling.reminderBackingObject,
              let calendar = calendar,
              let listBacking = calendar.listBackingObject,
              let store = performPrivateSelector("store", on: sourceBacking),
              let saveRequestClass: AnyObject = NSClassFromString("REMSaveRequest"),
              let allocedSaveRequest = performPrivateSelector("alloc", on: saveRequestClass),
              let saveRequest = performPrivateSelector("initWithStore:", on: allocedSaveRequest, with: store),
              let sourceChangeItem = performPrivateSelector("updateReminder:", on: saveRequest, with: sourceBacking),
              let targetChangeItem = performPrivateSelector(
                  "updateReminder:",
                  on: saveRequest,
                  with: targetBacking
              ) else {
            return false
        }

        let insertSelectorName = insertAfter
            ? "insertReminderChangeItem:afterReminderChangeItem:"
            : "insertReminderChangeItem:beforeReminderChangeItem:"
        let insertSelector = NSSelectorFromString(insertSelectorName)

        let container: AnyObject?
        if let parentBacking = parentReminder?.reminderBackingObject
            ?? resolveParentReminderBackingObject(for: sourceBacking, store: store) {
            if let parentChangeItem = performPrivateSelector("updateReminder:", on: saveRequest, with: parentBacking),
               let subtaskContext = performPrivateSelector("subtaskContext", on: parentChangeItem) {
                container = subtaskContext
            } else {
                container = nil
            }
        } else if parentId != nil {
            // Subtask whose parent REMReminder could not be resolved; avoid corrupting hierarchy
            return false
        } else {
            container = performPrivateSelector("updateList:", on: saveRequest, with: listBacking)
        }

        guard let container,
              container.responds(to: insertSelector),
              let containerClass = object_getClass(container),
              let insertMethod = class_getInstanceMethod(containerClass, insertSelector) else {
            return false
        }

        let imp = method_getImplementation(insertMethod)
        typealias InsertFunc = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Void
        let insertFunc = unsafeBitCast(imp, to: InsertFunc.self)
        insertFunc(container, insertSelector, sourceChangeItem, targetChangeItem)

        return commitSaveRequest(saveRequest)
    }

    // NOTE: Persists the full relative ordering of a sibling sequence inside a list (or under a parent reminder
    // for subtasks) in a single REMSaveRequest so that Apple Reminders matches the user's manual order.
    @discardableResult
    static func reorderSequence(
        _ reminders: [EKReminder],
        in calendar: EKCalendar,
        parentReminder: EKReminder? = nil
    ) -> Bool {
        guard reminders.count >= 2,
              let firstReminder = reminders.first,
              let firstBacking = firstReminder.reminderBackingObject,
              let listBacking = calendar.listBackingObject,
              let store = firstReminder.performPrivateSelector("store", on: firstBacking),
              let saveRequestClass: AnyObject = NSClassFromString("REMSaveRequest"),
              let allocedSaveRequest = firstReminder.performPrivateSelector("alloc", on: saveRequestClass),
              let saveRequest = firstReminder.performPrivateSelector(
                  "initWithStore:",
                  on: allocedSaveRequest,
                  with: store
              ) else {
            return false
        }

        let insertSelector = NSSelectorFromString("insertReminderChangeItem:afterReminderChangeItem:")

        let container: AnyObject?
        if let parentBacking = parentReminder?.reminderBackingObject
            ?? firstReminder.resolveParentReminderBackingObject(for: firstBacking, store: store) {
            if let parentChangeItem = firstReminder.performPrivateSelector(
                "updateReminder:",
                on: saveRequest,
                with: parentBacking
            ),
               let subtaskContext = firstReminder.performPrivateSelector("subtaskContext", on: parentChangeItem) {
                container = subtaskContext
            } else {
                container = nil
            }
        } else if firstReminder.parentId != nil {
            return false
        } else {
            container = firstReminder.performPrivateSelector("updateList:", on: saveRequest, with: listBacking)
        }

        guard let container,
              container.responds(to: insertSelector),
              let containerClass = object_getClass(container),
              let insertMethod = class_getInstanceMethod(containerClass, insertSelector) else {
            return false
        }

        var changeItems: [AnyObject] = []
        changeItems.reserveCapacity(reminders.count)
        for reminder in reminders {
            guard let backing = reminder.reminderBackingObject,
                  let changeItem = firstReminder.performPrivateSelector(
                      "updateReminder:",
                      on: saveRequest,
                      with: backing
                  ) else {
                return false
            }
            changeItems.append(changeItem)
        }

        let imp = method_getImplementation(insertMethod)
        typealias InsertFunc = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Void
        let insertFunc = unsafeBitCast(imp, to: InsertFunc.self)

        for index in 1..<changeItems.count {
            insertFunc(container, insertSelector, changeItems[index], changeItems[index - 1])
        }

        return firstReminder.commitSaveRequest(saveRequest)
    }

    private func resolveParentReminderBackingObject(
        for reminderBacking: AnyObject,
        store: AnyObject
    ) -> AnyObject? {
        if let parentBacking = performPrivateSelector("parentReminder", on: reminderBacking) {
            return parentBacking
        }

        guard let parentObjectId = performPrivateSelector("parentReminderID", on: reminderBacking) else {
            return nil
        }

        let fetchSel = NSSelectorFromString("fetchReminderWithObjectID:error:")
        guard store.responds(to: fetchSel),
              let storeClass = object_getClass(store),
              let fetchMethod = class_getInstanceMethod(storeClass, fetchSel) else {
            return nil
        }

        let imp = method_getImplementation(fetchMethod)
        typealias FetchFunc = @convention(c) (
            AnyObject,
            Selector,
            AnyObject,
            AutoreleasingUnsafeMutablePointer<NSError?>?
        ) -> AnyObject?
        let fetchFunc = unsafeBitCast(imp, to: FetchFunc.self)
        var error: NSError?
        return fetchFunc(store, fetchSel, parentObjectId, &error)
    }
}
