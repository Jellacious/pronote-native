import SwiftUI
import WidgetKit

// MARK: - Timeline

struct PronoteWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct PronoteTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> PronoteWidgetEntry {
        PronoteWidgetEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PronoteWidgetEntry) -> Void) {
        completion(PronoteWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.loadFromWidget()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PronoteWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshotStore.loadFromWidget()

        var dates: [Date] = [now]
        if let courses = snapshot?.courses {
            let cal = Calendar.current
            for course in courses where cal.isDateInToday(course.startDate) && course.endDate > now {
                if course.startDate > now {
                    dates.append(course.startDate)
                }
                var cursor = max(now, course.startDate).addingTimeInterval(15 * 60)
                while cursor < course.endDate {
                    dates.append(cursor)
                    cursor = cursor.addingTimeInterval(15 * 60)
                }
                dates.append(course.endDate)
            }
        }

        let uniqueDates = Array(Set(dates)).sorted().prefix(24)
        let entries = uniqueDates.map { PronoteWidgetEntry(date: $0, snapshot: snapshot) }
        let nextRefresh = now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }
}

// MARK: - Timetable Widget

struct PronoteTimetableWidget: Widget {
    let kind = "PronoteTimetableWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PronoteTimelineProvider()) { entry in
            TimetableWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Emploi du temps")
        .description("Affiche le cours en cours et les prochains cours.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct TimetableWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PronoteWidgetEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let schedule = computeSchedule(from: snapshot.courses, at: entry.date)
            if family == .systemSmall {
                smallView(schedule: schedule)
            } else {
                mediumView(schedule: schedule)
            }
        } else {
            emptyStateView
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 6) {
            Image(systemName: "calendar.badge.clock")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Ouvre Pronote Native")
                .font(.caption.weight(.semibold))
            Text("Pour synchroniser l'EDT")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func smallView(schedule: DaySchedule) -> some View {
        if let current = schedule.currentCourse {
            let total = max(1, current.endDate.timeIntervalSince(current.startDate))
            let elapsed = min(total, max(0, entry.date.timeIntervalSince(current.startDate)))
            let remMin = max(1, Int(ceil(current.endDate.timeIntervalSince(entry.date) / 60)))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("EN COURS")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(current.displayColor)
                    Spacer()
                    Text("\(remMin) min")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text(current.subject)
                    .font(.headline)
                    .lineLimit(2)

                Spacer(minLength: 0)

                if let room = current.room, !room.isEmpty {
                    Label(room, systemImage: "mappin.and.ellipse")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(current.timeRangeString)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                ProgressView(value: elapsed, total: total)
                    .tint(current.displayColor)
            }
        } else if let next = schedule.courses.first {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(schedule.isToday ? "PROCHAIN" : schedule.dayTitle.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(next.displayColor)
                    Spacer()
                }

                Text(next.subject)
                    .font(.headline)
                    .lineLimit(2)

                Spacer(minLength: 0)

                if let room = next.room, !room.isEmpty {
                    Label(room, systemImage: "mappin.and.ellipse")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(next.timeRangeString)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                Text("Aucun cours à venir")
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func mediumView(schedule: DaySchedule) -> some View {
        let upcoming = Array(schedule.courses.prefix(4))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(schedule.dayTitle, systemImage: "calendar")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let current = schedule.currentCourse {
                    let remMin = max(1, Int(ceil(current.endDate.timeIntervalSince(entry.date) / 60)))
                    Text("En cours · \(remMin) min")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(current.displayColor)
                }
            }

            if upcoming.isEmpty {
                Spacer()
                Text("Aucun cours à venir")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(upcoming) { course in
                        let isCurrent = course.id == schedule.currentCourse?.id
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(course.displayColor)
                                .frame(width: 3.5, height: 22)

                            Text(hhmm(course.startDate))
                                .font(.caption.monospacedDigit().weight(isCurrent ? .bold : .medium))
                                .foregroundStyle(isCurrent ? course.displayColor : .secondary)
                                .frame(width: 38, alignment: .leading)

                            Text(course.subject)
                                .font(.caption.weight(isCurrent ? .bold : .semibold))
                                .strikethrough(course.isCancelled)
                                .opacity(course.isCancelled ? 0.5 : 1)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if let room = course.room, !room.isEmpty {
                                Text(room)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Shared Helpers

private struct DaySchedule {
    let dayTitle: String
    let isToday: Bool
    let currentCourse: WidgetCourseItem?
    let courses: [WidgetCourseItem]
}

private func computeSchedule(from allCourses: [WidgetCourseItem], at now: Date) -> DaySchedule {
    let cal = Calendar.current
    let sorted = allCourses.sorted { $0.startDate < $1.startDate }

    let todayRemaining = sorted.filter { cal.isDateInToday($0.startDate) && $0.endDate > now }
    if !todayRemaining.isEmpty {
        let current = todayRemaining.first { !$0.isCancelled && $0.startDate <= now && $0.endDate > now }
        return DaySchedule(dayTitle: "Aujourd'hui", isToday: true, currentCourse: current, courses: todayRemaining)
    }

    if let nextFuture = sorted.first(where: { $0.startDate > now }) {
        let day = cal.startOfDay(for: nextFuture.startDate)
        let dayCourses = sorted.filter { cal.isDate($0.startDate, inSameDayAs: day) }
        let title: String
        if cal.isDateInTomorrow(day) {
            title = "Demain"
        } else {
            let df = DateFormatter()
            df.locale = Locale(identifier: "fr_FR")
            df.dateFormat = "EEEE d MMM"
            title = df.string(from: day).capitalized
        }
        return DaySchedule(dayTitle: title, isToday: false, currentCourse: nil, courses: dayCourses)
    }

    return DaySchedule(dayTitle: "Aujourd'hui", isToday: true, currentCourse: nil, courses: [])
}

private func hhmm(_ date: Date) -> String {
    let df = DateFormatter()
    df.dateFormat = "HH:mm"
    return df.string(from: date)
}

private func shortDay(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) { return "Auj." }
    if Calendar.current.isDateInTomorrow(date) { return "Dem." }
    let df = DateFormatter()
    df.locale = Locale(identifier: "fr_FR")
    df.dateFormat = "EEE d"
    return df.string(from: date)
}

// MARK: - Assignments Widget

struct PronoteAssignmentsWidget: Widget {
    let kind = "PronoteAssignmentsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PronoteTimelineProvider()) { entry in
            AssignmentsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Devoirs")
        .description("Affiche les prochains devoirs à faire.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct AssignmentsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PronoteWidgetEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let startOfToday = Calendar.current.startOfDay(for: entry.date)
            let pending = snapshot.assignments.filter { !$0.done && $0.deadline >= startOfToday }
            let limit = family == .systemSmall ? 3 : 4
            let displayed = Array(pending.prefix(limit))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Devoirs", systemImage: "book.closed")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !pending.isEmpty {
                        Text("\(pending.count)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }

                if displayed.isEmpty {
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Tout est fait !")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    Spacer()
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(displayed) { hw in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(hw.displayColor)
                                    .frame(width: 6, height: 6)

                                if family == .systemMedium {
                                    Text(hw.subject)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Text(hw.description.isEmpty ? "Devoir" : hw.description)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else {
                                    Text(hw.subject)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 4)

                                Text(shortDay(hw.deadline))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "book.closed")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Ouvre Pronote Native")
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Grades Widget

struct PronoteGradesWidget: Widget {
    let kind = "PronoteGradesWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PronoteTimelineProvider()) { entry in
            GradesWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Notes")
        .description("Affiche ta moyenne générale et tes dernières notes.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct GradesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PronoteWidgetEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            if snapshot.grades.isEmpty && snapshot.overallAverage == nil {
                VStack(spacing: 6) {
                    Image(systemName: "chart.bar")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Aucune note")
                        .font(.caption.weight(.semibold))
                    Text("Ouvre l'onglet Notes")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if family == .systemSmall {
                smallView(snapshot: snapshot)
            } else {
                mediumView(snapshot: snapshot)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "chart.bar.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Ouvre Pronote Native")
                    .font(.caption.weight(.semibold))
                Text("Pour synchroniser les notes")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func smallView(snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Notes", systemImage: "chart.bar.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(snapshot.overallAverage ?? "—")
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if snapshot.overallAverage != nil {
                    Text("/20")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if let classAvg = snapshot.classAverage, !classAvg.isEmpty {
                Text("Classe \(classAvg)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if let latest = snapshot.grades.first {
                HStack(spacing: 5) {
                    Circle()
                        .fill(latest.displayColor)
                        .frame(width: 6, height: 6)
                    Text(latest.subject)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(latest.valueDisplay)/\(latest.outOfDisplay)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                }
            }
        }
    }

    private func mediumView(snapshot: WidgetSnapshot) -> some View {
        let recent = Array(snapshot.grades.prefix(4))
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Moyenne", systemImage: "chart.bar.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(snapshot.overallAverage ?? "—")
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if snapshot.overallAverage != nil {
                        Text("/20")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                if let classAvg = snapshot.classAverage, !classAvg.isEmpty {
                    Text("Classe \(classAvg)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .frame(width: 105, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("Dernières notes")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)

                if recent.isEmpty {
                    Spacer()
                    Text("Aucune note")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ForEach(recent) { grade in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(grade.displayColor)
                                .frame(width: 3.5, height: 18)

                            Text(grade.subject)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Text("\(grade.valueDisplay)/\(grade.outOfDisplay)")
                                .font(.caption.weight(.bold).monospacedDigit())
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

// MARK: - Summary Widget

struct PronoteSummaryWidget: Widget {
    let kind = "PronoteSummaryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PronoteTimelineProvider()) { entry in
            SummaryWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Résumé")
        .description("Vue d'ensemble : prochain cours, devoirs et moyenne.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct SummaryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PronoteWidgetEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let schedule = computeSchedule(from: snapshot.courses, at: entry.date)
            let startOfToday = Calendar.current.startOfDay(for: entry.date)
            let pending = snapshot.assignments.filter { !$0.done && $0.deadline >= startOfToday }

            if family == .systemMedium {
                mediumView(snapshot: snapshot, schedule: schedule, pending: pending)
            } else {
                largeView(snapshot: snapshot, schedule: schedule, pending: pending)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "rectangle.grid.2x2.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Ouvre Pronote Native")
                    .font(.caption.weight(.semibold))
                Text("Pour afficher ton résumé")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func mediumView(
        snapshot: WidgetSnapshot,
        schedule: DaySchedule,
        pending: [WidgetAssignmentItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Résumé", systemImage: "rectangle.grid.2x2.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let avg = snapshot.overallAverage {
                    Text("Moy. \(avg)/20")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                // Colonne gauche : cours en cours ou prochain cours
                VStack(alignment: .leading, spacing: 4) {
                    if let current = schedule.currentCourse {
                        let total = max(1, current.endDate.timeIntervalSince(current.startDate))
                        let elapsed = min(total, max(0, entry.date.timeIntervalSince(current.startDate)))
                        let remMin = max(1, Int(ceil(current.endDate.timeIntervalSince(entry.date) / 60)))

                        HStack {
                            Text("EN COURS")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(current.displayColor)
                            Spacer()
                            Text("\(remMin) min")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(current.subject)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        if let room = current.room, !room.isEmpty {
                            Text(room)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        ProgressView(value: elapsed, total: total)
                            .tint(current.displayColor)
                    } else if let next = schedule.courses.first {
                        Text(schedule.isToday ? "PROCHAIN" : schedule.dayTitle.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(next.displayColor)
                        Text(next.subject)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        Text(next.timeRangeString)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                        if let room = next.room, !room.isEmpty {
                            Text(room)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text("COURS")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text("Aucun cours")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider()

                // Colonne droite : devoirs
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Devoirs")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !pending.isEmpty {
                            Text("\(pending.count)")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.2), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    if pending.isEmpty {
                        Spacer(minLength: 0)
                        Text("Tout est fait !")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    } else {
                        ForEach(Array(pending.prefix(3))) { hw in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(hw.displayColor)
                                    .frame(width: 5, height: 5)
                                Text(hw.subject)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(shortDay(hw.deadline))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func largeView(
        snapshot: WidgetSnapshot,
        schedule: DaySchedule,
        pending: [WidgetAssignmentItem]
    ) -> some View {
        let upcoming = Array(schedule.courses.prefix(3))
        let topAssignments = Array(pending.prefix(3))
        let latestGrades = Array(snapshot.grades.prefix(2))

        return VStack(alignment: .leading, spacing: 8) {
            // En-tête
            HStack {
                Label("Résumé · \(schedule.dayTitle)", systemImage: "rectangle.grid.2x2.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let avg = snapshot.overallAverage {
                    Text("Moy. \(avg)/20")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }

            // 1. Emploi du temps
            VStack(alignment: .leading, spacing: 4) {
                Text("Emploi du temps")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                if upcoming.isEmpty {
                    Text("Aucun cours à venir")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(upcoming) { course in
                        let isCurrent = course.id == schedule.currentCourse?.id
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(course.displayColor)
                                .frame(width: 3, height: 18)
                            Text(hhmm(course.startDate))
                                .font(.caption.monospacedDigit().weight(isCurrent ? .bold : .medium))
                                .foregroundStyle(isCurrent ? course.displayColor : .secondary)
                                .frame(width: 38, alignment: .leading)
                            Text(course.subject)
                                .font(.caption.weight(isCurrent ? .bold : .semibold))
                                .strikethrough(course.isCancelled)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let room = course.room, !room.isEmpty {
                                Text(room)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }

            Divider()

            // 2. Devoirs
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Devoirs")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !pending.isEmpty {
                        Text("\(pending.count)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                if topAssignments.isEmpty {
                    Text("Tout est fait !")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(topAssignments) { hw in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(hw.displayColor)
                                .frame(width: 6, height: 6)
                            Text(hw.subject)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if !hw.description.isEmpty {
                                Text(hw.description)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(shortDay(hw.deadline))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Divider()

            // 3. Dernières notes
            VStack(alignment: .leading, spacing: 4) {
                Text("Dernières notes")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                if latestGrades.isEmpty {
                    Text("Aucune note")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(latestGrades) { grade in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(grade.displayColor)
                                .frame(width: 3, height: 16)
                            Text(grade.subject)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(grade.valueDisplay)/\(grade.outOfDisplay)")
                                .font(.caption.weight(.bold).monospacedDigit())
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Bundle

@main
struct PronoteNativeWidgetBundle: WidgetBundle {
    var body: some Widget {
        PronoteTimetableWidget()
        PronoteAssignmentsWidget()
        PronoteGradesWidget()
        PronoteSummaryWidget()
    }
}
