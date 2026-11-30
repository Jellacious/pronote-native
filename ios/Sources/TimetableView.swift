import SwiftUI

struct TimetableView: View {
    @ObservedObject var viewModel: AppViewModel
    @EnvironmentObject private var settings: AppSettings

    @State private var selectedDayIndex: Int = 0
    @State private var selectedCourse: CourseItem?
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeOpacity: Double = 1.0
    @State private var isAnimatingWeek: Bool = false
    @GestureState private var isDraggingGesture: Bool = false
    @State private var isScrolling: Bool = false
    @State private var lastDragTimestamp: Date = .distantPast

    private var hourHeight: CGFloat { settings.hourHeight }
    private let timeColumnWidth: CGFloat = 50

    private var startHour: Int {
        let cal = Calendar(identifier: .iso8601)
        let earliest = viewModel.courses.map { cal.component(.hour, from: $0.startDate) }.min() ?? 8
        return max(6, min(8, earliest))
    }

    private var endHour: Int {
        let cal = Calendar(identifier: .iso8601)
        let latest = viewModel.courses.map { course -> Int in
            let h = cal.component(.hour, from: course.endDate)
            let m = cal.component(.minute, from: course.endDate)
            return m > 0 ? h + 1 : h
        }.max() ?? 18
        return min(22, max(18, latest))
    }

    private var daysToShow: [Date] {
        let cal = Calendar(identifier: .iso8601)
        let hasSaturday = settings.alwaysShowSaturday || viewModel.courses.contains {
            cal.component(.weekday, from: $0.startDate) == 7
        }
        let count = hasSaturday ? 6 : 5
        return (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: viewModel.currentWeekStart) }
    }

    private var activeDay: Date {
        let days = daysToShow
        guard !days.isEmpty else { return viewModel.currentWeekStart }
        let idx = min(max(0, selectedDayIndex), days.count - 1)
        return days[idx]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error = viewModel.errorMessage {
                    SectionErrorBanner(message: error, viewModel: viewModel) {
                        await viewModel.loadTimetable(forceRefresh: true)
                    }
                }

                weekControlsBar
                dayStripSelector
                Divider()

                ZStack {
                    dayTimelineView(for: activeDay)

                    if viewModel.isLoading && viewModel.courses.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("Chargement de l'emploi du temps…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .offset(x: swipeOffset)
                .opacity(swipeOpacity)
                .clipped()
                .simultaneousGesture(weekDragGesture)
            }
            .background(AmbientBackground())
            .navigationTitle(monthYearTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Aujourd'hui") {
                        Task {
                            await viewModel.goToToday()
                            selectTodayIfInCurrentWeek()
                        }
                    }
                    .disabled(viewModel.isLoading || isAnimatingWeek)
                }
            }
            .onAppear {
                selectTodayIfInCurrentWeek()
            }
            .onChange(of: viewModel.currentWeekStart) { _, _ in
                selectTodayIfInCurrentWeek()
            }
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(
                    course: course,
                    resources: matchingResources(for: course),
                    assignments: matchingAssignments(for: course),
                    onToggleAssignment: { hw in
                        Task { await viewModel.toggleAssignmentDone(hw) }
                    }
                )
            }
        }
    }

    private var weekControlsBar: some View {
        HStack(spacing: 12) {
            Button {
                animateWeekTransition(direction: -1) {
                    await viewModel.goToPreviousWeek()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isLoading || isAnimatingWeek)

            Spacer()

            VStack(spacing: 1) {
                Text(weekRangeSubtitle)
                    .font(.caption.weight(.semibold))
                if let label = viewModel.currentWeekLabel, !label.isEmpty {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                animateWeekTransition(direction: 1) {
                    await viewModel.goToNextWeek()
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isLoading || isAnimatingWeek)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var dayStripSelector: some View {
        HStack(spacing: 6) {
            ForEach(Array(daysToShow.enumerated()), id: \.element) { idx, day in
                let isSelected = idx == min(max(0, selectedDayIndex), max(0, daysToShow.count - 1))
                let isToday = Calendar.current.isDateInToday(day)
                let hasCourses = !courses(for: day).isEmpty

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedDayIndex = idx
                    }
                    Haptics.play(.selection)
                } label: {
                    VStack(spacing: 4) {
                        Text(weekdayShort(day))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.secondary))

                        Text(dayNumber(day))
                            .font(.system(size: 15, weight: isSelected || isToday ? .bold : .semibold))
                            .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))

                        Circle()
                            .fill(isSelected ? Color.white.opacity(0.85) : (hasCourses ? Color.accentColor.opacity(0.6) : Color.clear))
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? Color.accentColor : (isToday ? Color.accentColor.opacity(0.12) : Color.clear))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func dayTimelineView(for day: Date) -> some View {
        let dayCourses = courses(for: day)
        let laidOut = layoutCourses(dayCourses)
        let totalHeight = CGFloat(endHour - startHour) * hourHeight
        let isToday = Calendar.current.isDateInToday(day)

        return ScrollViewReader { proxy in
            ScrollView {
                if !viewModel.isLoading && dayCourses.isEmpty && viewModel.errorMessage == nil {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("Aucun cours ce jour")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(startHour..<endHour, id: \.self) { hour in
                                Text(String(format: "%02d:00", hour))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.trailing, 8)
                                    .offset(y: -7)
                                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                                    .frame(height: hourHeight, alignment: .top)
                                    .id(hour)
                            }
                        }
                        .frame(width: timeColumnWidth, height: totalHeight, alignment: .top)

                        GeometryReader { geo in
                            ZStack(alignment: .topLeading) {
                                VStack(spacing: 0) {
                                    ForEach(startHour..<endHour, id: \.self) { _ in
                                        VStack(spacing: 0) {
                                            Rectangle()
                                                .fill(Color.primary.opacity(0.08))
                                                .frame(height: 1)
                                            Spacer()
                                            Rectangle()
                                                .fill(Color.primary.opacity(0.035))
                                                .frame(height: 1)
                                            Spacer()
                                        }
                                        .frame(height: hourHeight)
                                    }
                                }

                                ForEach(laidOut, id: \.course.id) { item in
                                    let colWidth = geo.size.width / CGFloat(item.totalColumns)
                                    let xOffset = colWidth * CGFloat(item.column)
                                    let metrics = courseVerticalMetrics(item.course)

                                    CourseCardView(
                                        course: item.course,
                                        blockHeight: metrics.height,
                                        resourcePreview: resourcePreviewText(for: item.course)
                                    ) {
                                        guard !isDraggingGesture,
                                              !isScrolling,
                                              !isAnimatingWeek,
                                              abs(swipeOffset) < 2,
                                              Date().timeIntervalSince(lastDragTimestamp) > 0.3 else {
                                            return
                                        }
                                        selectedCourse = item.course
                                    }
                                    .frame(width: max(0, colWidth - 8), height: metrics.height)
                                    .padding(.leading, xOffset + 4)
                                    .padding(.top, metrics.topOffset)
                                }

                                if isToday, let timeOffset = currentTimeOffset() {
                                    HStack(spacing: 0) {
                                        CurrentTimeDot()
                                            .offset(x: -3.5)
                                        Rectangle()
                                            .fill(Color.red)
                                            .frame(height: 1.5)
                                    }
                                    .offset(y: timeOffset - 3.5)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: totalHeight)
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                    .padding(.trailing, 10)
                }
            }
            .refreshable {
                await viewModel.loadTimetable(forceRefresh: true)
            }
            .modifier(ScrollPhaseObserverModifier(isScrolling: $isScrolling, lastScrollTimestamp: $lastDragTimestamp))
            .onAppear {
                let currentHour = Calendar(identifier: .iso8601).component(.hour, from: Date())
                let targetHour = (startHour..<endHour).contains(currentHour) ? currentHour : startHour
                proxy.scrollTo(targetHour, anchor: .top)
            }
        }
    }

    private var weekDragGesture: some Gesture {
        DragGesture(minimumDistance: 30, coordinateSpace: .local)
            .updating($isDraggingGesture) { _, state, _ in
                state = true
            }
            .onChanged { value in
                lastDragTimestamp = Date()
                guard !isAnimatingWeek, !isScrolling else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.5 else {
                    if swipeOffset != 0 {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            swipeOffset = 0
                        }
                    }
                    return
                }
                swipeOffset = max(-140, min(140, dx * 0.65))
            }
            .onEnded { value in
                lastDragTimestamp = Date()
                guard !isAnimatingWeek else {
                    swipeOffset = 0
                    return
                }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.5 else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        swipeOffset = 0
                    }
                    return
                }

                if dx <= -75 {
                    animateWeekTransition(direction: 1) {
                        await viewModel.goToNextWeek()
                    }
                } else if dx >= 75 {
                    animateWeekTransition(direction: -1) {
                        await viewModel.goToPreviousWeek()
                    }
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        swipeOffset = 0
                    }
                }
            }
    }

    private func selectTodayIfInCurrentWeek() {
        let cal = Calendar(identifier: .iso8601)
        if let todayIdx = daysToShow.firstIndex(where: { cal.isDateInToday($0) }) {
            selectedDayIndex = todayIdx
        } else if selectedDayIndex >= daysToShow.count {
            selectedDayIndex = 0
        }
    }

    private func animateWeekTransition(direction: Int, action: @escaping @MainActor () async -> Void) {
        guard !isAnimatingWeek else { return }
        isAnimatingWeek = true
        Haptics.play(.light)
        let exitX: CGFloat = direction > 0 ? -160 : 160
        let enterX: CGFloat = direction > 0 ? 60 : -60

        withAnimation(.easeIn(duration: 0.14)) {
            swipeOffset = exitX
            swipeOpacity = 0
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            await action()
            swipeOffset = enterX
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                swipeOffset = 0
                swipeOpacity = 1
            }
            isAnimatingWeek = false
        }
    }

    private func matchingResources(for course: CourseItem) -> [LessonResourceItem] {
        let cal = Calendar.current
        return viewModel.resources.filter { res in
            let sameDay = cal.isDate(res.startDate, inSameDayAs: course.startDate)
            let sameTime = abs(res.startDate.timeIntervalSince(course.startDate)) < 900
            let sameSubject = res.subject.caseInsensitiveCompare(course.subject) == .orderedSame
            return sameDay && (sameTime || sameSubject) && !res.contents.isEmpty
        }
    }

    private func matchingAssignments(for course: CourseItem) -> [AssignmentItem] {
        let cal = Calendar.current
        return viewModel.assignments.filter { hw in
            cal.isDate(hw.deadline, inSameDayAs: course.startDate) &&
            hw.subject.caseInsensitiveCompare(course.subject) == .orderedSame
        }
    }

    private func resourcePreviewText(for course: CourseItem) -> String? {
        let matched = matchingResources(for: course)
        for res in matched {
            for content in res.contents {
                if let title = content.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    return title
                }
                let desc = content.description.trimmingCharacters(in: .whitespacesAndNewlines)
                if !desc.isEmpty {
                    return desc
                }
            }
        }
        return nil
    }

    private func courseVerticalMetrics(_ course: CourseItem) -> (topOffset: CGFloat, height: CGFloat) {
        let cal = Calendar(identifier: .iso8601)
        let startComps = cal.dateComponents([.hour, .minute], from: course.startDate)
        let endComps = cal.dateComponents([.hour, .minute], from: course.endDate)

        let startMinutes = Double((startComps.hour ?? startHour) * 60 + (startComps.minute ?? 0))
        let endMinutes = Double((endComps.hour ?? startHour) * 60 + (endComps.minute ?? 0))
        let baseMinutes = Double(startHour * 60)

        let topOffset = CGFloat(max(0, (startMinutes - baseMinutes) / 60.0)) * hourHeight + 1
        let height = max(32, CGFloat((endMinutes - startMinutes) / 60.0) * hourHeight - 3)
        return (topOffset, height)
    }

    private func currentTimeOffset() -> CGFloat? {
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let currentMinutes = Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
        let minMinutes = Double(startHour * 60)
        let maxMinutes = Double(endHour * 60)
        guard currentMinutes >= minMinutes && currentMinutes <= maxMinutes else { return nil }
        return CGFloat((currentMinutes - minMinutes) / 60.0) * hourHeight
    }

    private struct LaidOutCourse {
        let course: CourseItem
        let column: Int
        let totalColumns: Int
    }

    private func layoutCourses(_ dayCourses: [CourseItem]) -> [LaidOutCourse] {
        let sorted = dayCourses.sorted {
            if $0.startDate == $1.startDate {
                return $0.endDate < $1.endDate
            }
            return $0.startDate < $1.startDate
        }
        guard !sorted.isEmpty else { return [] }

        var clusters: [[CourseItem]] = []
        var currentCluster: [CourseItem] = []
        var clusterEnd: Date = .distantPast

        for course in sorted {
            if currentCluster.isEmpty || course.startDate < clusterEnd {
                currentCluster.append(course)
                if course.endDate > clusterEnd {
                    clusterEnd = course.endDate
                }
            } else {
                clusters.append(currentCluster)
                currentCluster = [course]
                clusterEnd = course.endDate
            }
        }
        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        var result: [LaidOutCourse] = []
        for cluster in clusters {
            var columnEnds: [Date] = []
            var assigned: [(course: CourseItem, col: Int)] = []

            for course in cluster {
                if let reuseIdx = columnEnds.firstIndex(where: { $0 <= course.startDate }) {
                    columnEnds[reuseIdx] = course.endDate
                    assigned.append((course, reuseIdx))
                } else {
                    columnEnds.append(course.endDate)
                    assigned.append((course, columnEnds.count - 1))
                }
            }

            let totalCols = max(1, columnEnds.count)
            for item in assigned {
                result.append(LaidOutCourse(course: item.course, column: item.col, totalColumns: totalCols))
            }
        }

        return result
    }

    private func courses(for day: Date) -> [CourseItem] {
        let cal = Calendar(identifier: .iso8601)
        return viewModel.courses.filter { cal.isDate($0.startDate, inSameDayAs: day) }
    }

    private func weekdayShort(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "EEE"
        return df.string(from: date).replacingOccurrences(of: ".", with: "").uppercased()
    }

    private func dayNumber(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "d"
        return df.string(from: date)
    }

    private var monthYearTitle: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "MMMM yyyy"
        return df.string(from: viewModel.currentWeekStart).capitalized
    }

    private var weekRangeSubtitle: String {
        let cal = Calendar(identifier: .iso8601)
        let end = cal.date(byAdding: .day, value: max(0, daysToShow.count - 1), to: viewModel.currentWeekStart) ?? viewModel.currentWeekStart
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "d MMM"
        return "Semaine du \(df.string(from: viewModel.currentWeekStart)) – \(df.string(from: end))"
    }
}

private struct CourseCardView: View {
    let course: CourseItem
    let blockHeight: CGFloat
    let resourcePreview: String?
    let onTap: () -> Void

    private var accentColor: Color {
        course.isCancelled ? .red : course.displayColor
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top, spacing: 4) {
                    Text(course.subject)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(course.isCancelled ? Color.secondary : Color.primary)
                        .strikethrough(course.isCancelled)
                        .lineLimit(blockHeight > 70 ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)

                    if course.isCancelled {
                        statusPill("Annulé", color: .red)
                    } else if course.isModified {
                        statusPill("Modifié", color: .orange)
                    }
                }

                if blockHeight > 42 {
                    Text(course.timeRangeString)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if blockHeight > 58 {
                    HStack(spacing: 6) {
                        if let room = course.room, !room.isEmpty {
                            Text(room)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                                .lineLimit(1)
                        }
                        if let teacher = course.teacher, !teacher.isEmpty, blockHeight > 72 {
                            Text(teacher)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.top, 1)
                }

                if blockHeight >= 105, let preview = resourcePreview, !preview.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1.5)
                        Text(preview)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(blockHeight >= 140 ? 3 : 2)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accentColor.opacity(0.16))
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(accentColor)
                    .frame(width: 4)
                    .padding(.vertical, 5)
                    .padding(.leading, 4)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.9), in: Capsule())
            .foregroundStyle(.white)
    }
}

private struct CourseDetailSheet: View {
    let course: CourseItem
    let resources: [LessonResourceItem]
    let assignments: [AssignmentItem]
    let onToggleAssignment: (AssignmentItem) -> Void

    @Environment(\.dismiss) private var dismiss

    private var accentColor: Color {
        course.isCancelled ? .red : course.displayColor
    }

    private var durationString: String {
        let minutes = max(0, Int(course.endDate.timeIntervalSince(course.startDate) / 60))
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 && m > 0 { return "\(h)h\(String(format: "%02d", m))" }
        if h > 0 { return "\(h)h00" }
        return "\(m) min"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(accentColor)
                                .frame(width: 4, height: 24)

                            Text(course.subject)
                                .font(.title3.bold())
                                .strikethrough(course.isCancelled)
                        }

                        if let status = course.status, !status.isEmpty {
                            Text(status)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((course.isCancelled ? Color.red : Color.orange).opacity(0.15), in: Capsule())
                                .foregroundStyle(course.isCancelled ? .red : .orange)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Label("\(course.timeRangeString)  ·  \(durationString)", systemImage: "clock")
                            .font(.subheadline.monospacedDigit())

                        if let room = course.room, !room.isEmpty {
                            Label("Salle \(room)", systemImage: "mappin.and.ellipse")
                                .font(.subheadline)
                        }

                        if let teacher = course.teacher, !teacher.isEmpty {
                            Label(teacher, systemImage: "person")
                                .font(.subheadline)
                        }

                        if !course.groups.isEmpty {
                            Label(course.groups.joined(separator: ", "), systemImage: "person.3")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let memo = course.memo, !memo.isEmpty {
                        Divider()
                        Text(memo)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !resources.isEmpty {
                        Divider()
                        Label("Contenu du cours", systemImage: "book.closed")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(resources) { res in
                                ForEach(res.contents) { content in
                                    VStack(alignment: .leading, spacing: 6) {
                                        if let title = content.title, !title.isEmpty {
                                            Text(title)
                                                .font(.subheadline.weight(.semibold))
                                        }
                                        if !content.description.isEmpty {
                                            Text(content.description)
                                                .font(.body)
                                                .foregroundStyle(.primary)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .textSelection(.enabled)
                                        }
                                        if !content.attachments.isEmpty {
                                            FlowAttachmentRow(attachments: content.attachments)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !assignments.isEmpty {
                        Divider()
                        Label("Devoirs pour ce cours", systemImage: "checklist")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(assignments) { hw in
                                HStack(alignment: .top, spacing: 10) {
                                    Button {
                                        onToggleAssignment(hw)
                                    } label: {
                                        Image(systemName: hw.done ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(hw.done ? .green : .secondary)
                                    }
                                    .buttonStyle(.plain)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(hw.description.isEmpty ? "Devoir" : hw.description)
                                            .font(.callout)
                                            .strikethrough(hw.done)
                                            .opacity(hw.done ? 0.55 : 1)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .textSelection(.enabled)

                                        if !hw.attachments.isEmpty {
                                            FlowAttachmentRow(attachments: hw.attachments)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Détail du cours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ScrollPhaseObserverModifier: ViewModifier {
    @Binding var isScrolling: Bool
    @Binding var lastScrollTimestamp: Date

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, newPhase in
                let active = (newPhase != .idle)
                isScrolling = active
                if active {
                    lastScrollTimestamp = Date()
                }
            }
        } else {
            content
        }
    }
}

private struct CurrentTimeDot: View {
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.red.opacity(isPulsing ? 0.0 : 0.55), lineWidth: 1.5)
                .frame(width: 7, height: 7)
                .scaleEffect(isPulsing ? 2.2 : 1.0)
            Circle()
                .fill(Color.red)
                .frame(width: 7, height: 7)
        }
        .frame(width: 7, height: 7)
        .onAppear {
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                isPulsing = true
            }
        }
    }
}
