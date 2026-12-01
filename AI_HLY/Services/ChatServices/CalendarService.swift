//
//  CalendarService.swift
//  AI_Hanlin
//
//  Created by 哆啦好多梦 on 16/4/25.
//

import Foundation
import EventKit
import HLTools


struct CalendarSearchResult {
    var items: [EventItem] = []
    var calendarUnavailable = false
    var remindersUnavailable = false
}

func searchSystemEvents(keyword: String?, range: CalendarSearchRange, location: String?, eventType: String?) async -> CalendarSearchResult {
    var result = CalendarSearchResult()
    // 至少需要提供一个搜索条件
    let trimmedKeyword = keyword?.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedLocation = location?.trimmingCharacters(in: .whitespacesAndNewlines)
    if (trimmedKeyword == nil || trimmedKeyword!.isEmpty)
        && range.start == nil && range.endExclusive == nil
        && (trimmedLocation == nil || trimmedLocation!.isEmpty) {
        return result
    }
    
    // 根据 eventType 决定查询内容：如果不指定则都查询
    let typeLower = eventType?.lowercased() ?? ""
    // 如果 eventType 为 "calendar" 或 "reminder"，仅查询指定类型；否则查询全部
    let searchCalendar = typeLower.isEmpty || typeLower == "calendar" || typeLower == "both"
    let searchReminder = typeLower.isEmpty || typeLower == "reminder" || typeLower == "both"
    
    let store = EKEventStore()
    if searchCalendar {
        result.calendarUnavailable = (try? await store.requestFullAccessToEvents()) != true
    }
    if searchReminder {
        result.remindersUnavailable = (try? await store.requestFullAccessToReminders()) != true
    }
    if searchCalendar && !result.calendarUnavailable {
        let span: TimeInterval = 5 * 365 * 24 * 3600
        let queryStart = range.start ?? min(Date.now, range.endExclusive ?? .now).addingTimeInterval(-span)
        let queryEnd = range.endExclusive ?? max(Date.now, queryStart).addingTimeInterval(span)
        // EventKit caps a single event predicate at four years.
        var cursor = queryStart
        var occurrences: [String: Set<Date>] = [:]
        while cursor < queryEnd {
            if Task.isCancelled { return result }
            let next = min(queryEnd, cursor.addingTimeInterval(3 * 365 * 24 * 3600))
            let predicate = store.predicateForEvents(withStart: cursor, end: next, calendars: nil)
            cursor = next
            for e in store.events(matching: predicate) {
                guard let start = e.startDate, let end = e.endDate, range.overlaps(start: start, end: end),
                      occurrences[e.calendarItemIdentifier, default: []].insert(start).inserted else { continue }
                // 关键词匹配：若设置关键词，则要求标题或备注中包含（不区分大小写）
                var keywordMatch = true
                if let kw = trimmedKeyword, !kw.isEmpty {
                    let titleLower = e.title.lowercased()
                    let notesLower = e.notes?.lowercased() ?? ""
                    keywordMatch = titleLower.contains(kw.lowercased()) || notesLower.contains(kw.lowercased())
                }

                // 地点匹配：若提供地点，则要求事件的 location 包含该关键字
                var locationMatch = true
                if let loc = trimmedLocation, !loc.isEmpty {
                    let eventLocation = e.location?.lowercased() ?? ""
                    locationMatch = eventLocation.contains(loc.lowercased())
                }

                if keywordMatch && locationMatch {
                    result.items.append(EventItem(
                        type: "calendar",
                        title: e.title,
                        startDate: e.startDate,
                        endDate: e.endDate,
                        dueDate: nil,
                        location: e.location,
                        notes: e.notes,
                        priority: nil,
                        completed: nil,
                        calendarIdentifier: e.calendarItemIdentifier
                    ))
                }
            }
        }
    }

    // 查询系统提醒事项
    if searchReminder && !result.remindersUnavailable {
        let predicate = store.predicateForReminders(in: nil)
        let reminders = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { result in
                continuation.resume(returning: result)
            }
        }
        
        guard let reminders else {
            result.remindersUnavailable = true
            return result
        }
        for r in reminders {
            // 关键词匹配
            var keywordMatch = true
            if let kw = trimmedKeyword, !kw.isEmpty {
                let titleLower = r.title.lowercased()
                let notesLower = r.notes?.lowercased() ?? ""
                keywordMatch = titleLower.contains(kw.lowercased()) || notesLower.contains(kw.lowercased())
            }
            
            // 日期匹配：使用提醒的 dueDateComponents.date
            let rDate = r.dueDateComponents.flatMap { components in
                var calendar = components.calendar ?? Calendar.current
                if let zone = components.timeZone { calendar.timeZone = zone }
                return calendar.date(from: components)
            }
            let dateMatch = range.contains(rDate)

            // 地点匹配：提醒事项没有专门地点字段，则在标题和备注中匹配
            var locationMatch = true
            if let loc = trimmedLocation, !loc.isEmpty {
                let titleLower = r.title.lowercased()
                let notesLower = r.notes?.lowercased() ?? ""
                locationMatch = titleLower.contains(loc.lowercased()) || notesLower.contains(loc.lowercased())
            }
            
            if keywordMatch && dateMatch && locationMatch {
                result.items.append(EventItem(
                    type: "reminder",
                    title: r.title,
                    startDate: nil,
                    endDate: nil,
                    dueDate: rDate,
                    location: nil,
                    notes: r.notes,
                    priority: r.priority == 0 ? nil : r.priority,
                    completed: r.isCompleted,
                    calendarIdentifier: r.calendarItemIdentifier
                ))
            }
        }
    }
    
    return result
}


/// 写入系统日历或提醒事项事件
/// - Parameters:
///   - type: 事件类型，取值 "calendar" 或 "reminder"（区分大小写不敏感）
///   - title: 事件标题
///   - startDate: 日历事件使用的开始时间（提醒事项可忽略）
///   - endDate: 日历事件使用的结束时间（提醒事项可忽略）
///   - dueDate: 提醒事项使用的截止日期（日历事件可忽略）
///   - location: 日历事件使用的地点；提醒事项没有专门地点字段，可忽略或放在备注中
///   - notes: 事件备注
///   - priority: 提醒事项的优先级（1～9），0 或 nil 表示未设置；日历事件可忽略
///   - reminderMinutes: 提醒时间（分钟）。对于有截止日期的提醒事项，表示提前多少分钟提醒；对于无截止日期的提醒事项，表示多少分钟后提醒（默认为5分钟）
/// - Returns: (写入成功后的 EventItem 对象, Bool)，成功则返回更新后的 EventItem（包含系统生成的标识符），否则返回 nil 和 false
@MainActor
func writeSystemEvent(_ draft: CalendarWriteDraft, isEnabled: () -> Bool) async throws -> EventItem {
    try Task.checkCancellation()
    guard isEnabled() else { throw CocoaError(.userCancelled) }
    let store = EKEventStore()
    let identifier: String
    switch draft.kind {
    case .calendar:
        guard try await store.requestFullAccessToEvents() else { throw CocoaError(.fileWriteNoPermission) }
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.location = draft.location
        event.notes = draft.notes
        event.calendar = store.defaultCalendarForNewEvents
        try Task.checkCancellation()
        guard isEnabled() else { throw CocoaError(.userCancelled) }
        try store.save(event, span: .thisEvent)
        identifier = event.calendarItemIdentifier
    case .reminder:
        guard try await store.requestFullAccessToReminders() else { throw CocoaError(.fileWriteNoPermission) }
        let reminder = EKReminder(eventStore: store)
        reminder.title = draft.title
        reminder.notes = draft.notes
        reminder.calendar = store.defaultCalendarForNewReminders()
        reminder.priority = draft.priority ?? 0
        reminder.isCompleted = false
        if let due = draft.due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .timeZone], from: due)
        }
        if let minutes = draft.minutes, minutes > 0 {
            let seconds = TimeInterval(minutes) * 60
            reminder.addAlarm(draft.due == nil ? EKAlarm(absoluteDate: Date().addingTimeInterval(seconds)) : EKAlarm(relativeOffset: -seconds))
        }
        try Task.checkCancellation()
        guard isEnabled() else { throw CocoaError(.userCancelled) }
        try store.save(reminder, commit: true)
        identifier = reminder.calendarItemIdentifier
    }
    return EventItem(type: draft.kind.rawValue, title: draft.title, startDate: draft.start, endDate: draft.end,
                     dueDate: draft.due, location: draft.location, notes: draft.notes, priority: draft.priority,
                     completed: draft.kind == .reminder ? false : nil, calendarIdentifier: identifier)
}
