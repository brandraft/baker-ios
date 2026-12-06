import SwiftUI

extension EnvironmentValues {
    /// The app's own diary, shared by every service that writes to it; set by the app from its runtime.
    @Entry var diaryLedger: LocalLedger? = nil
}

/// The Calendar, pushed over Today: a large title that collapses into the bar,
/// month paging in the bar's corner, and Monday-to-Sunday weeks of strips, newest first.
/// A day pushes that past day; today's row and the Today button go back to Today.
struct NativeCalendarLedger: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var dateWidth = 54.0
    @ScaledMetric(relativeTo: .body) private var totalWidth = 104.0
    @State private var model: YouHistoryModel
    @State private var month: String
    @State private var highlighted: String
    /// The first read usually lands within a frame or two; only a slow one earns a spinner.
    @State private var spinnerDue = false
    let today: String
    let target: Int?
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    let onSelect: (String) -> Void
    let onToday: () -> Void

    /// `ledger` is the app's own diary, the one every save writes through, so the page reads what was just logged.
    init(today: String, target: Int?, ledger: LocalLedger?, fixture: YouHistory?, l10n: BakerLocalization, formatter: NutritionFormatter,
         onSelect: @escaping (String) -> Void, onToday: @escaping () -> Void) {
        self.today = today; self.target = target; self.l10n = l10n; self.formatter = formatter
        self.onSelect = onSelect; self.onToday = onToday
        _model = State(initialValue: ledger.map { YouHistoryModel(ledger: $0, fixture: fixture) } ?? YouHistoryModel(fixture: fixture))
        _highlighted = State(initialValue: today)
        _month = State(initialValue: CalendarPaging.month(containing: today))
    }
    private var palette: BakerPalette { colorScheme == .dark ? BakerColors.dark : BakerColors.light }
    /// The strips share one span: 1.3 × the target, or the month's biggest day when that is larger.
    private func scale(_ weeks: [CalendarLedgerWeek]) -> Double {
        max(Double(target ?? 0) * 1.3, weeks.flatMap(\.days).map(\.total).max() ?? 0, 1)
    }
    var body: some View {
        let weeks = model.history.diaryWeeks(month: month, today: today)
        let span = scale(weeks)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if model.error {
                    Text(l10n.text("you.loadFailed")).bakerType(BakerType.body).padding(.top, 26)
                    BakerCapsuleButton(l10n.text("common.retry"), systemImage: "arrow.clockwise", role: .paper) { Task { await model.load() } }
                        .padding(.top, 12)
                } else if !model.loaded {
                    if spinnerDue {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 26)
                            .accessibilityLabel(l10n.text(.commonLoading))
                            .accessibilityIdentifier("native-calendar-loading")
                    }
                } else {
                    ForEach(weeks) { week in weekCard(week, span: span, first: week.id == weeks.first?.id) }
                }
                BakerCapsuleButton(l10n.text("history.today"), systemImage: "calendar", role: .paper, fullWidth: false, action: onToday)
                    .accessibilityIdentifier("native-calendar-today")
                    .padding(.top, 26)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, BakerSpacing.screen).padding(.top, 2).padding(.bottom, 34)
        }
        .accessibilityIdentifier("native-calendar")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.loaded && !model.error { footer }
        }
        .foregroundStyle(palette.textPrimary.color)
        .bakerPaperGround()
        .navigationTitle(l10n.text("s3.calendar"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(monthTitle(weeks.first)).bakerType(BakerType.navigation).monospacedDigit()
                    .accessibilityIdentifier("native-calendar-month")
            }
            ToolbarItem(placement: .topBarTrailing) { previousButton }
            ToolbarItem(placement: .topBarTrailing) { nextButton }
        }
        // Runs again each time the page reappears, so a day logged from a pushed past day shows on return.
        .task { await model.load() }
        .task {
            try? await Task.sleep(for: .seconds(BakerMotion.loadingDelay))
            if !Task.isCancelled { spinnerDue = true }
        }
    }

    private var previousButton: some View {
        Button(l10n.text("you.previousMonth"), systemImage: "chevron.left") { page(-1) }
            .accessibilityIdentifier("native-calendar-previous")
    }
    private var nextButton: some View {
        Button(l10n.text("you.nextMonth"), systemImage: "chevron.right") { page(1) }
            .disabled(!CalendarPaging.canPageForward(from: month, today: today))
            .accessibilityIdentifier("native-calendar-next")
    }

    private func page(_ months: Int) {
        month = CalendarPaging.adding(months, to: month)
        if let day = model.history.diaryWeeks(month: month, today: today).first?.days.first?.day {
            highlighted = day
        }
    }

    private func weekCard(_ week: CalendarLedgerWeek, span: Double, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let title = week.title(today: today, thisWeek: l10n.text("s3.thisWeek"))
            ViewThatFits(in: .horizontal) {
                BakerSectionHeader(title) {
                    averageLabel(week).lineLimit(1).fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    BakerSectionHeader(title)
                    averageLabel(week).padding(.horizontal, 4)
                }
            }
            VStack(spacing: 0) {
                ForEach(week.days) { day in
                    if day.id != week.days.first?.id {
                        Rectangle().fill(palette.rule.color).frame(height: 0.5)
                            .padding(.horizontal, BakerSpacing.screen).accessibilityHidden(true)
                    }
                    Button {
                        BakerHaptic.selection.fire()
                        highlighted = day.day
                        onSelect(day.day)
                    } label: { dayLabel(day, span: span).padding(.horizontal, BakerSpacing.screen) }
                        .buttonStyle(BakerPressStyle())
                        .accessibilityIdentifier("native-date-selector-day-\(day.day)")
                        .accessibilityLabel(dayAccessibility(day))
                        .accessibilityAddTraits(day.day == highlighted ? .isSelected : [])
                }
            }
            .bakerGroupCard().padding(.top, 6)
        }
        .padding(.top, first ? 12 : 16)
    }

    private func monthTitle(_ week: CalendarLedgerWeek?) -> String {
        guard let end = YouDates.date(month + "-01") else { return month }
        let f = DateFormatter()
        f.calendar = YouDates.calendar
        f.timeZone = YouDates.calendar.timeZone
        f.locale = Locale(identifier: "en_US")
        if let key = week?.days.last?.day, !key.hasPrefix(month), let start = YouDates.date(key) {
            f.dateFormat = YouDates.calendar.component(.year, from: start) == YouDates.calendar.component(.year, from: end) ? "MMM" : "MMM yyyy"
            let first = f.string(from: start)
            f.dateFormat = "MMM yyyy"
            return first + " – " + f.string(from: end)
        }
        f.dateFormat = "MMMM yyyy"
        return f.string(from: end)
    }

    private func shortDate(_ day: String) -> String {
        guard let date = YouDates.date(day) else { return day }
        let f = DateFormatter(); f.calendar = YouDates.calendar; f.timeZone = YouDates.calendar.timeZone; f.locale = Locale(identifier: "en_US"); f.dateFormat = "d MMM"; return f.string(from: date)
    }
    private func averageLabel(_ week: CalendarLedgerWeek) -> some View {
        let days = week.intake.loggedDays
        let label = week.average.map { mean in
            let key = target == nil ? (days == 1 ? "feToday.oneDay" : "feToday.week")
                : (days == 1 ? "week.oneDay" : "week.intake")
            return l10n.text(key, values: ["mean": formatter.calories(mean), "target": target.map(formatter.integer) ?? "",
                                            "days": formatter.integer(days)])
        } ?? l10n.text("week.empty")
        return Text(label).bakerType(BakerType.foot).monospacedDigit()
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("native-calendar-average-\(week.startDay)")
    }
    /// "Su 29", the day's strip, then the training mark, the kcal total and a chevron; "–" for an empty day.
    private func dayLabel(_ day: CalendarLedgerDay, span: Double) -> some View {
        let selected = day.day == highlighted
        let ink = selected ? palette.ink.color : palette.ink2.color
        let type = selected ? BakerType.bodyMedium : day.isLogged ? BakerType.body : Self.unlogged
        let date = Text(weekday(day.day, short: true) + " " + String(Int(day.day.suffix(2)) ?? 0))
            .bakerType(type).monospacedDigit().foregroundStyle(day.isLogged || selected ? ink : palette.ink3.color)
        let total = HStack(spacing: 6) {
            if !day.sessions.isEmpty {
                Image(systemName: "dumbbell").imageScale(.small)
                    .foregroundStyle(palette.ink3.color).accessibilityHidden(true)
            }
            Text(day.isLogged ? formatter.calories(day.total) : "–").bakerType(type).monospacedDigit()
                .foregroundStyle(ink).fixedSize()
            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(ink)
                .opacity(day.isLogged ? 1 : 0).accessibilityHidden(true)
        }
        return VStack(alignment: .leading, spacing: 2) {
            if dynamicTypeSize.isAccessibilitySize {
                HStack { date; Spacer(minLength: 0); total }
                mealBar(day, span: span, selected: selected)
            } else {
                HStack(spacing: 12) {
                    date.lineLimit(1).frame(width: dateWidth, alignment: .leading)
                    mealBar(day, span: span, selected: selected).frame(maxWidth: .infinity)
                    total.lineLimit(1).minimumScaleFactor(0.75).frame(width: totalWidth, alignment: .trailing)
                }
            }
            ForEach(Array(day.sessions.enumerated()), id: \.offset) { _, session in
                Text(l10n.text("feToday.session", values: [
                    "name": session.name,
                    "detail": session.minutes.map { l10n.text("you.minutes", values: ["count": formatter.integer($0)]) } ?? l10n.text("you.inProgress"),
                ]))
                .bakerType(BakerType.metadataItalic).foregroundStyle(palette.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : dateWidth + 12)
            }
        }
        .padding(.vertical, 2).frame(minHeight: 44)
        .contentShape(Rectangle())
    }
    private static let unlogged = BakerTypeToken(face: .sans, size: 17, weight: 400, textStyle: .body, italic: true)
    /// A monochrome strip on the recess: ink for the highlighted day, ink at 30% otherwise.
    private func mealBar(_ day: CalendarLedgerDay, span: Double, selected: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(palette.paper2.color)
                Rectangle().fill(palette.ink.color.opacity(selected ? 1 : 0.30))
                    .frame(width: proxy.size.width * min(1, max(0, day.total / span)))
            }
        }
        .frame(height: 8).accessibilityHidden(true)
    }
    private var footer: some View {
        let meals = model.history.meals.filter { $0.day == highlighted }
        return VStack(spacing: 8) {
            Rectangle().fill(palette.rule.color).frame(height: 1).accessibilityHidden(true)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(weekday(highlighted) + " " + YouFormat.dayMonth(highlighted)).bakerType(BakerType.metadataItalic)
                        .foregroundStyle(palette.ink2.color)
                    Text(meals.isEmpty ? "—" : formatter.calories(meals.reduce(0) { $0 + $1.totals.calories }))
                        .bakerType(BakerType.large).monospacedDigit()
                }
                Spacer()
                if !meals.isEmpty {
                    BakerMacroSquare(protein: meals.reduce(0) { $0 + $1.totals.protein },
                                     carbs: meals.reduce(0) { $0 + $1.totals.carbs },
                                     fat: meals.reduce(0) { $0 + $1.totals.fat }, seamColor: palette.surfaceCard.color).frame(width: 48, height: 48)
                }
            }
            .padding(12).bakerGroupCard()
        }
        .padding(.horizontal, BakerSpacing.screen).padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 12 : 4)
        .background(palette.paper.color)
    }
    private func weekday(_ key: String, short: Bool = false) -> String {
        let f = DateFormatter(); f.calendar = YouDates.calendar; f.timeZone = YouDates.calendar.timeZone; f.locale = Locale(identifier: "en_US"); f.dateFormat = short ? "EEEEEE" : "EEE"; return YouDates.date(key).map { f.string(from: $0) } ?? ""
    }
    private func dayAccessibility(_ day: CalendarLedgerDay) -> String {
        let parts = [shortDate(day.day), day.isLogged ? l10n.text("s3.kcal", values: ["count": formatter.calories(day.total)]) : l10n.text("you.notLogged")]
            + (day.sessions.isEmpty ? [] : [l10n.text("s3.trained")]) + day.sessions.map(\.name)
        return parts.joined(separator: ", ")
    }
}
