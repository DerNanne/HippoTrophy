import SwiftUI
import SwiftData

/// The activity graph on the whole screen: every calendar year since the first
/// workout, the newest on top. Lying down, a year fits across; upright, all
/// years scroll sideways together, so the same months stay under each other.
/// The categories are the ones the small graphs show, turned the same way.
/// A tapped day lists its workouts, each opening its page.
struct ActivityYearsView: View {
    let sessions: [WorkoutSession]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.resumeWorkout) private var resumeWorkout
    @Query private var definitions: [ExerciseDefinition]
    @AppStorage(SettingsKey.activityGraphs) private var graphsStored = ""
    @AppStorage(SettingsKey.showActivityLegend) private var showLegend = false
    @State private var shownID: String
    @State private var selectedDate: Date?
    @State private var isLandscape = false
    /// Resumed from its page. It opens on the start screen, so this screen
    /// has to be gone first.
    @State private var resumesOnceGone: WorkoutSession?

    init(sessions: [WorkoutSession], opensOn category: CategoryFilter.Option) {
        self.sessions = sessions
        _shownID = State(initialValue: category.graphID)
    }

    var body: some View {
        let options = CategoryFilter.options
        let categories = ActivityGraphs(stored: graphsStored, options: options).categories(options: options)
        let index = categories.firstIndex { $0.graphID == shownID } ?? 0
        let category = categories[index]
        let workouts = ActivityGrid.workouts(of: sessions, in: category, definitions: definitions)
        let years = ActivityYears(
            activity: workouts.map { (date: $0.session.date, count: $0.count) },
            since: sessions.map(\.date).min()
        )
        let tint = ActivityShading.tint(of: category)

        NavigationStack {
            VStack(spacing: 4) {
                ActivityYearsHeader(categories: categories, shown: index, isLandscape: isLandscape, onClose: { dismiss() }) {
                    shownID = categories[$0].graphID
                }
                ActivityYearsGrid(years: years, tint: tint, showLegend: showLegend, selectedDate: $selectedDate)
            }
            .background(Color(.systemBackground))
            .safeAreaInset(edge: .bottom) {
                if let day = selectedDate.flatMap(years.day(on:)) {
                    ActivityDayBar(
                        day: day,
                        workouts: workouts
                            .filter { Calendar.current.isDate($0.session.date, inSameDayAs: day.date) }
                            .sorted { $0.session.date < $1.session.date }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: selectedDate)
            // The header stands in for the bar, which takes too much of the
            // height lying down. A workout's page brings its own back.
            .toolbar(.hidden, for: .navigationBar)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscape = $0 }
        .environment(\.resumeWorkout) { session in
            resumesOnceGone = session
            dismiss()
        }
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            OrientationLock.deviceTurned()
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
            OrientationLock.release()
            if let resumesOnceGone { resumeWorkout(resumesOnceGone) }
        }
    }
}

/// Close, the category, and the button that turns the screen. The category's
/// name slides along with the finger; the years below stay where they are and
/// change colour.
private struct ActivityYearsHeader: View {
    let categories: [CategoryFilter.Option]
    let shown: Int
    let isLandscape: Bool
    let onClose: () -> Void
    let onTurn: (Int) -> Void

    @State private var width: CGFloat = 0
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var drag: PageDrag?

    var body: some View {
        let swipe = PageSwipe(index: shown, count: categories.count, pageWidth: width)

        HStack(spacing: 12) {
            button("Close", systemImage: "xmark") { onClose() }
            VStack(spacing: 0) {
                PageRow(position: CGFloat(shown), dragged: PageDrag.offset(of: drag, in: swipe)) {
                    ForEach(categories, id: \.graphID) { category in
                        title(of: category)
                            .accessibilityHidden(category.graphID != categories[shown].graphID)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .clipped()
                if categories.count > 1 {
                    PageDots(count: categories.count, shown: shown, onTurn: turn)
                }
            }
            .contentShape(Rectangle())
            .gesture(PageDrag.gesture($drag, in: swipe, onTurn: turn))
            .accessibilityElement(children: .contain)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: turn(to: shown + 1)
                case .decrement: turn(to: shown - 1)
                @unknown default: break
                }
            }
            button("Rotate", systemImage: isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate") {
                OrientationLock.turn(toLandscape: !isLandscape)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func turn(to index: Int) {
        guard categories.indices.contains(index) else { return }
        withAnimation(.snappy) { onTurn(index) }
    }

    private func title(of category: CategoryFilter.Option) -> some View {
        HStack(spacing: 6) {
            Image(systemName: CategoryFilter.symbolName(of: category))
                .foregroundStyle(ActivityShading.tint(of: category))
            Text(CategoryFilter.name(of: category))
                .fontWeight(.semibold)
            Text("by sets")
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    private func button(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(title)
    }
}

/// The years, one under the other. The weekday names and the years' own lines
/// stay put while the cells scroll sideways beneath them.
private struct ActivityYearsGrid: View {
    let years: ActivityYears
    let tint: Color
    let showLegend: Bool
    @Binding var selectedDate: Date?

    @AppStorage(SettingsKey.showActivityWeekdays) private var showWeekdays = true
    /// What the cells have beside the weekday names; nothing is drawn before
    /// it is known.
    @State private var gridWidth: CGFloat = 0
    @State private var scrollPosition = ScrollPosition()
    /// The widths the cells were last scrolled for, so that coming back from a
    /// workout leaves them where they were.
    @State private var placedFor: [CGFloat] = []
    @ScaledMetric(relativeTo: .subheadline) private var titleHeight: CGFloat = 24

    private static let monthHeight: CGFloat = 16

    var body: some View {
        GeometryReader { proxy in
            let layout = ActivityYearsLayout(size: proxy.size, gridWidth: gridWidth, columns: years.columnCount)
            let blockHeight = titleHeight + Self.monthHeight + layout.gridHeight

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 6) {
                        if showWeekdays {
                            weekdayColumn(layout)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: Self.yearSpacing) {
                                ForEach(years.years) { year in
                                    ActivityYearCells(
                                        year: year,
                                        layout: layout,
                                        maxCount: years.maxCount,
                                        tint: tint,
                                        monthHeight: Self.monthHeight,
                                        selectedDate: $selectedDate
                                    )
                                    .frame(width: layout.width(columns: years.columnCount), alignment: .leading)
                                    .padding(.top, titleHeight)
                                }
                            }
                            .opacity(gridWidth > 0 ? 1 : 0)
                        }
                        .scrollPosition($scrollPosition)
                        .scrollDisabled(!layout.scrollsSideways)
                        // Opened, and turned: on the current month. Told by the
                        // scroll view once the cells have their new size; asked
                        // any earlier, it stops where the old ones ended.
                        .onScrollGeometryChange(for: [CGFloat].self) {
                            [$0.contentSize.width, $0.containerSize.width]
                        } action: { _, widths in
                            guard widths != placedFor, widths[1] > 0,
                                  let week = years.years.first?.currentWeekIndex else { return }
                            placedFor = widths
                            scrollPosition.scrollTo(x: ActivityYearsLayout.offset(
                                showing: week, columns: years.columnCount, content: widths[0], viewport: widths[1]
                            ))
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                        // A scroll view of its own each way up: one that is
                        // being turned ignores where it is told to scroll.
                        .id(layout.scrollsSideways)
                    }
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: Self.yearSpacing) {
                            ForEach(years.years) { year in
                                title(of: year)
                                    .frame(height: blockHeight, alignment: .top)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    if showLegend {
                        ActivityLegend(tint: tint)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private static let yearSpacing: CGFloat = 14

    private func title(of year: ActivityYear) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(String(year.year))
                .font(.headline)
            Text(" · \(year.summary)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func weekdayColumn(_ layout: ActivityYearsLayout) -> some View {
        VStack(spacing: Self.yearSpacing) {
            ForEach(years.years) { _ in
                VStack(spacing: layout.gap) {
                    ForEach(ActivityShading.weekdayNames, id: \.self) { name in
                        Text(name)
                            .font(.system(size: min(11, layout.pitch * 0.72)))
                            .foregroundStyle(.secondary)
                            .frame(height: layout.cellSize)
                    }
                }
                .padding(.top, titleHeight + Self.monthHeight)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHidden(true)
    }
}

/// One year's months and cells, drawn in one go: ten years are close to four
/// thousand cells, too many to be views of their own.
private struct ActivityYearCells: View {
    let year: ActivityYear
    let layout: ActivityYearsLayout
    let maxCount: Int
    let tint: Color
    let monthHeight: CGFloat
    @Binding var selectedDate: Date?

    var body: some View {
        VStack(spacing: 0) {
            Canvas { context, _ in
                for (index, week) in year.weeks.enumerated() {
                    guard let label = week.monthLabel else { continue }
                    context.draw(
                        Text(label).font(.system(size: 11)).foregroundStyle(.secondary),
                        at: CGPoint(x: CGFloat(index) * layout.pitch, y: 0),
                        anchor: .topLeading
                    )
                }
            }
            .frame(height: monthHeight)
            .accessibilityHidden(true)

            Canvas { context, _ in
                for (week, weekday, day) in cells { draw(day, week: week, weekday: weekday, in: context) }
            }
            .frame(height: layout.gridHeight)
            .contentShape(Rectangle())
            .onTapGesture { point in select(layout.day(at: point, in: year)) }
            // The days trained, each where it is drawn.
            .accessibilityChildren {
                ZStack(alignment: .topLeading) {
                    ForEach(cells.filter { $0.day.setCount > 0 || $0.day.bareWorkouts > 0 }, id: \.day.id) { cell in
                        let frame = layout.cell(week: cell.week, weekday: cell.weekday)
                        Button("\(cell.day.date.formatted(date: .abbreviated, time: .omitted)), \(cell.day.text)") {
                            select(cell.day)
                        }
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
        }
    }

    private var cells: [(week: Int, weekday: Int, day: ActivityDay)] {
        year.weeks.enumerated().flatMap { week, column in
            column.days.enumerated().compactMap { weekday, day in day.map { (week, weekday, $0) } }
        }
    }

    private func select(_ day: ActivityDay?) {
        guard let day, !day.isFuture else { return }
        selectedDate = selectedDate == day.date ? nil : day.date
    }

    private func draw(_ day: ActivityDay, week: Int, weekday: Int, in context: GraphicsContext) {
        let frame = layout.cell(week: week, weekday: weekday)
        let shape = RoundedRectangle(cornerRadius: layout.cellSize / 4, style: .continuous)
        var context = context
        context.opacity = day.isFuture ? 0.35 : 1
        context.fill(
            shape.path(in: frame),
            with: .color(ActivityShading.color(forLevel: day.level(highestCount: maxCount), tint: tint))
        )
        if day.date == selectedDate {
            context.stroke(shape.path(in: frame.insetBy(dx: 0.5, dy: 0.5)), with: .color(.primary), lineWidth: 2)
        } else if day.isToday {
            context.stroke(shape.path(in: frame.insetBy(dx: 0.75, dy: 0.75)), with: .color(tint), lineWidth: 1.5)
        }
    }
}

/// The tapped day and its workouts of the shown category.
private struct ActivityDayBar: View {
    let day: ActivityDay
    let workouts: [(session: WorkoutSession, count: Int)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Text(day.date.formatted(date: .complete, time: .omitted))
                Text(" · \(day.text)")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            ForEach(workouts, id: \.session.id) { workout in
                NavigationLink {
                    WorkoutDetailView(session: workout.session)
                } label: {
                    row(workout.session)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: 520, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func row(_ session: WorkoutSession) -> some View {
        let time = session.date.formatted(date: .omitted, time: .shortened)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name.isEmpty ? "Workout" : session.name)
                    .font(.headline)
                Text("\(time) • \(session.summary)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
