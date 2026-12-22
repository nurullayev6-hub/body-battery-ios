import SwiftUI

/// Цвета экрана «Сегодня»: фон показывает уровень запаса
private enum Tone {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func c(_ v: UInt32) -> UIColor {
            UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
    }
    /// Насыщенный фон под белый текст, одинаковый в светлой и тёмной теме
    static func field(_ v: Double) -> Color {
        let c: UInt32 = v >= 76 ? 0x0A7257 : v >= 51 ? 0x2A7A30 : v >= 26 ? 0xA94C0A : 0xB0261D
        return Color(red: Double(c >> 16 & 255) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255)
    }
    /// Тот же смысл для текста на обычном фоне
    static func text(_ v: Double) -> Color {
        v >= 76 ? pair(0x0A7257, 0x4FD6A6) : v >= 51 ? pair(0x2A7A30, 0x9FD45F) : v >= 26 ? pair(0xA94C0A, 0xFFA253) : pair(0xB0261D, 0xFF7568)
    }
    static let up = pair(0x0B7A55, 0x4FCF9D)
    static let down = pair(0xB8291F, 0xFF8174)
    static let sleep = pair(0x4650B4, 0x98A2FF)
    static let heart = pair(0xC2264A, 0xFF7D98)
    static let steps = pair(0xB4530A, 0xF5A35C)
    static let breath = pair(0x1C7287, 0x66C4DA)
}

/// «Сегодня»: запас энергии на весь день, который можно перемотать, и главное за день в плитках.
/// Любой прошлый день открывается в ленте или в календаре.
struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @State private var date: Date?          // nil — сегодня
    @State private var pending: Date?       // день, который загружается
    @State private var missing: String?

    private var today: Date { Calendar.current.startOfDay(for: model.dayDate(7)) }

    var body: some View {
        let shown = date ?? today
        Group {
            if let src = model.source(for: shown), let story = src.model.story(day: src.day) {
                DayPage(source: src.model, story: story, shown: shown, today: today, pending: pending, missing: missing, select: select)
                    .id(shown)
            } else if date != nil {
                // прошлую неделю сбросило обновление данных — загружаем её снова
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { await open(shown) }
            } else {
                ContentUnavailableView(tr("Пока нет данных", "No data yet"), systemImage: "heart.text.square",
                                       description: Text(tr("Проверьте доступ к Здоровью в настройках iPhone.", "Check Health access in iPhone Settings.")))
            }
        }
        .navigationTitle(tr("Сегодня", "Today"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func select(_ d: Date) {
        missing = nil
        if Calendar.current.isDate(d, inSameDayAs: today) { pending = nil; date = nil }
        else if model.source(for: d) != nil { pending = nil; date = d }
        else { Task { await open(d) } }
    }

    private func open(_ d: Date) async {
        pending = d
        let ok = await model.openArchive(d)
        guard pending == d else { return }   // пока грузилось, выбрали другой день
        pending = nil
        if ok { date = d } else {
            if date == d { date = nil }
            missing = tr("За \(Fmt.date(d)) подробностей в Здоровье нет.", "No details in Health for \(Fmt.date(d)).")
        }
    }
}

// MARK: - Страница дня

private struct DayPage: View {
    @EnvironmentObject var model: AppModel
    /// Модель недели, в которую входит день: текущая или прошлая
    let source: AppModel
    let story: DayStory
    let shown: Date
    let today: Date
    let pending: Date?
    let missing: String?
    let select: (Date) -> Void

    @State private var cursor: Int?        // слот под пальцем, nil — последние данные
    @State private var scrubbing = false
    @State private var hours = 8
    @State private var route: Route?
    @State private var showCalendar = false
    @State private var showSettings = false
    @State private var refreshing = false

    enum Route: Hashable { case sleep, heart, steps, energy, readiness, workout(UUID) }

    private var t: Int { min(cursor ?? story.now, story.now) }

    var body: some View {
        let level = story.level(t), field = Tone.field(level)
        ScrollView {
            VStack(spacing: 0) {
                hero(level)
                    .background(LinearGradient(stops: [.init(color: field, location: 0.38), .init(color: field.mix(black: 0.24), location: 1)],
                                               startPoint: .top, endPoint: .bottom))
                sheet
            }
        }
        .scrollDisabled(scrubbing)
        .background {
            // над листом при оттягивании — цвет запаса, под ним — обычный фон
            VStack(spacing: 0) { field; Color(.systemBackground) }.ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.3), value: Tone.field(level))
        .refreshable { await model.refresh(force: true) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showCalendar = true } label: {
                    HStack(spacing: 6) {
                        if pending != nil { ProgressView().controlSize(.small).tint(.white) }
                        else { Image(systemName: "calendar") }
                        Text(pending == nil ? dayTitle(shown) : tr("Загружаю…", "Loading…")).fontWeight(.semibold)
                    }
                    .foregroundStyle(.white)
                    .fixedSize()
                }
                .accessibilityLabel(tr("Выбрать дату, ", "Choose a date, ") + dayTitle(shown))
            }
            ToolbarItem(placement: .principal) { Text("").accessibilityHidden(true) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "gearshape").foregroundStyle(.white) }
                    .accessibilityLabel(tr("Настройки", "Settings"))
            }
        }
        .toolbarBackground(field, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationDestination(item: $route) { destination($0).environmentObject(source) }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .sheet(isPresented: $showCalendar) {
            DayCalendar(selected: shown, today: today) { d in showCalendar = false; pick(d) }
                .environmentObject(model)
                .presentationDetents([.height(540), .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func dayTitle(_ d: Date) -> String { Fmt.dayLong(d).prefix(1).uppercased() + Fmt.dayLong(d).dropFirst() }

    private func pick(_ d: Date) {
        if Calendar.current.isDate(d, inSameDayAs: shown) { withAnimation { cursor = nil } } else { select(d) }
    }

    private func go(_ r: Route) {
        source.selectedDay = story.day
        route = r
    }

    @ViewBuilder private func destination(_ r: Route) -> some View {
        switch r {
        case .sleep: SleepView()
        case .heart: HeartView()
        case .steps: StepsView()
        case .energy: EnergyView()
        case .readiness: if let rep = source.report { ReadinessView(rep: rep) }
        case .workout(let id):
            if let w = source.workouts.first(where: { $0.0.id == id }) { WorkoutDetail(workout: w.0, a: w.1) }
        }
    }

    // MARK: Верх: число и кривая

    private func hero(_ level: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DayRibbon(shown: shown, today: today, trained: trainedDays, field: Tone.field(level), select: pick)
            if let missing {
                Text(missing).font(.subheadline.weight(.medium)).padding(.horizontal, 20).padding(.top, 10)
            }
            Text("\(Int(level.rounded()))")
                .font(.system(size: 118, weight: .semibold)).tracking(-5).monospacedDigit()
                .lineLimit(1)
                .contentTransition(.numericText())
                .frame(height: 118)
                .padding(.leading, 16).padding(.top, 4)
                .accessibilityLabel(tr("Запас энергии \(Int(level.rounded())) из 100", "Energy reserve \(Int(level.rounded())) of 100"))
            HStack(spacing: 12) {
                Text(levelWord(level))
                if let r = rate { Text(r).opacity(0.85).monospacedDigit() }
                Spacer()
                if cursor != nil {
                    Button { withAnimation { cursor = nil } } label: {
                        Label(story.isToday ? tr("сейчас", "now") : tr("конец дня", "end of day"), systemImage: "arrow.uturn.right")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.2)))
                    }
                    .buttonStyle(.plain)
                }
                Text(Fmt.time(shown.addingTimeInterval(Double(t) * 300))).monospacedDigit()
            }
            .font(.body.weight(.medium))
            .frame(minHeight: 34)
            .padding(.horizontal, 20)
            DayCurve(story: story, cursor: $cursor, scrubbing: $scrubbing)
                .frame(height: 204)
                .padding(.bottom, 30)
        }
        .foregroundStyle(.white)
    }

    /// Как запас менялся за последний час
    private var rate: String? {
        guard t >= 6 else { return nil }
        let d = story.level(t) - story.level(max(0, t - 12))
        return abs(d) < 0.5 ? tr("ровно за час", "flat this hour") : tr("\(Fmt.signed(d)) за час", "\(Fmt.signed(d)) this hour")
    }

    private var trainedDays: Set<Date> {
        let cal = Calendar.current
        return Set((model.history?.workouts ?? []).filter { $0.group != .walk && $0.minutes >= EnergyConfig.minWorkoutMin }.map { cal.startOfDay(for: $0.start) })
    }

    // MARK: Лист под кривой

    private var sheet: some View {
        let say = story.advice(t)
        return VStack(alignment: .leading, spacing: 0) {
            block {
                Text(say.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text(say.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            block {
                Text(story.isToday ? tr("Сегодня", "Today") : Fmt.date(shown)).font(.title3.weight(.semibold))
                tiles
            }
            link(tr("Откуда заряд", "Where energy came from"), .energy) { balance }
            link(tr("Готовность к тренировке", "Training readiness"), .readiness) { readiness }
            if story.isToday { block { morning } }
            block(last: true) { sync }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous).fill(Color(.systemBackground)))
        .padding(.top, -24)
    }

    private func block<C: View>(last: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 24)
            .overlay(alignment: .bottom) { if !last { Divider() } }
    }

    private func link<C: View>(_ title: String, _ r: Route, @ViewBuilder _ content: @escaping () -> C) -> some View {
        Button { go(r) } label: {
            block {
                HStack {
                    Text(title).font(.title3.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
                }
                content()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(r == .readiness && source.report == nil)
    }

    // MARK: Плитки

    private var tiles: some View {
        let hr = story.heart(t)
        let awake = story.night != nil && t >= (story.wakeSlot ?? 0)
        let recent = (source.patchedHistory?.days ?? []).filter { $0.date <= shown }.suffix(14)
        let last = source.workouts.first { !$0.0.isWalk && $0.0.duration >= EnergyConfig.minWorkoutMin && $0.0.end <= story.day * 1440 + t * 5 + 5 }
        return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                DayTile(icon: "figure.walk", color: Tone.steps, title: tr("Шаги", "Steps"), value: Fmt.int(story.stepsUntil(t)),
                        note: stepsNote, action: { go(.steps) }) { MiniBars(values: story.hourSteps(t), color: Tone.steps) }
                DayTile(icon: "moon.fill", color: Tone.sleep, title: tr("Сон", "Sleep"),
                        value: awake ? clock(story.night?.asleep ?? 0) : "…", unit: tr("ч", "h"),
                        note: awake ? tr("глубокий \(clock(stage(.deep))), REM \(clock(stage(.rem)))", "deep \(clock(stage(.deep))), REM \(clock(stage(.rem)))")
                            : story.night == nil ? tr("нет данных за ночь", "no data for the night") : tr("ночь ещё идёт", "still asleep"),
                        action: { go(.sleep) }) { if awake { stages } }
            }
            GridRow {
                DayTile(icon: "heart.fill", color: Tone.heart, title: tr("Пульс", "Heart rate"),
                        value: hr.last.map { "\(Int($0))" } ?? "…", unit: tr("уд/мин", "bpm"),
                        note: tr("покой ", "resting ") + (story.rhr.map { "\(Int($0.rounded()))" } ?? "…") + (hr.max().map { tr(", макс ", ", max ") + "\(Int($0))" } ?? ""),
                        action: { go(.heart) }) { MiniLine(values: hr, color: Tone.heart) }
                DayTile(icon: "waveform.path.ecg", color: Tone.up, title: "HRV",
                        value: story.hrvNight.map { "\(Int($0.rounded()))" } ?? "…", unit: tr("мс", "ms"),
                        note: story.usualHRV.map { tr("обычно ", "usually ") + "\(Int($0.low.rounded()))–\(Int($0.high.rounded()))" } ?? "",
                        action: { go(.heart) }) { MiniLine(values: recent.compactMap(\.hrv), color: Tone.up) }
            }
            GridRow {
                DayTile(icon: "lungs.fill", color: Tone.breath, title: tr("Дыхание", "Breathing"),
                        value: story.resp.map { Fmt.one($0) } ?? "…", unit: tr("в мин", "/min"),
                        note: story.spo2.map { tr("кислород ", "oxygen ") + "\(Int($0.rounded()))%" } ?? tr("во сне", "asleep"),
                        action: { go(.sleep) }) { MiniLine(values: recent.compactMap(\.resp), color: Tone.breath) }
                    .gridCellColumns(last == nil ? 2 : 1)
                if let (w, a) = last {
                    DayTile(icon: w.symbol, color: SportIcon.color(w.symbol), title: w.type,
                            value: a.dist > 300 ? Fmt.one(a.dist / 1000) : a.dur >= 60 ? clock(a.dur) : "\(a.dur)",
                            unit: a.dist > 300 ? tr("км", "km") : a.dur >= 60 ? tr("ч", "h") : tr("мин", "min"),
                            note: workoutNote(w, a), action: { go(.workout(w.id)) }) {
                        MiniLine(values: a.stream.compactMap(\.hr), color: SportIcon.color(w.symbol))
                    }
                }
            }
        }
    }

    private func clock(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }
    private func stage(_ s: SleepStage) -> Int { story.night?.stages[s] ?? 0 }

    private var stepsNote: String {
        var p: [String] = []
        let m = story.meters(t), f = Int(story.flights(t).rounded())
        if m > 0 { p.append(Fmt.km(m)) }
        if f > 0 { p.append(tr("\(f) эт.", "\(f) fl.")) }
        p.append(tr("\(story.activeMinutes(t)) мин", "\(story.activeMinutes(t)) min"))
        return p.joined(separator: ", ")
    }

    private func workoutNote(_ w: WorkoutRecord, _ a: WorkoutAnalysis) -> String {
        var p: [String] = []
        if let pace = a.pace { p.append(Fmt.pace(pace) + tr(" /км", " /km")) } else if a.avgHR > 0 { p.append("♥ \(a.avgHR)") }
        if a.elev > 0 { p.append(tr("↑ \(a.elev) м", "↑ \(a.elev) m")) } else if a.kcal > 0 { p.append(tr("\(Int(a.kcal.rounded())) ккал", "\(Int(a.kcal.rounded())) kcal")) }
        p.append(w.startDate.formatted(.dateTime.day().month(.abbreviated).locale(Fmt.loc)))
        return p.joined(separator: ", ")
    }

    /// Фазы сна одной полосой
    private var stages: some View {
        let order: [SleepStage] = [.deep, .core, .rem, .awake]
        let total = CGFloat(max(1, order.reduce(0) { $0 + stage($1) }))
        return GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(order, id: \.self) { s in
                    Palette.stage(s).frame(width: max(0, (g.size.width - 6) * CGFloat(stage(s)) / total))
                }
            }
        }
        .frame(height: 12)
        .clipShape(Capsule())
        .frame(maxHeight: .infinity)
    }

    // MARK: Заряд, готовность, утро

    private var balance: some View {
        let b = story.balance(t)
        let works = story.works.filter { !$0.isWalk && $0.from <= t }
        let name = works.count == 1 ? works[0].type : tr("Тренировки", "Workouts")
        let items: [(String, Double, Color)] = [(tr("Сон", "Sleep"), b.sleep, Tone.up), (tr("День", "Day"), b.rest, Tone.down.opacity(0.6))]
            + (b.workouts < -1 ? [(name, b.workouts, Tone.down)] : [])
        let total = CGFloat(max(1, items.reduce(0) { $0 + abs($1.1) }))
        return VStack(alignment: .leading, spacing: 12) {
            GeometryReader { g in
                HStack(spacing: 3) {
                    ForEach(items, id: \.0) { i in
                        RoundedRectangle(cornerRadius: 5).fill(i.2)
                            .frame(width: max(2, (g.size.width - CGFloat(items.count - 1) * 3) * CGFloat(abs(i.1)) / total))
                    }
                }
            }
            .frame(height: 34)
            HStack(spacing: 16) {
                ForEach(items, id: \.0) { i in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(i.2).frame(width: 10, height: 10)
                        Text(i.0)
                        Text(Int(i.1.rounded()) == 0 ? "0" : Fmt.signed(i.1)).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(i.1 >= 0 ? Tone.up : Tone.down)
                    }
                }
            }
            .font(.subheadline)
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var readiness: some View {
        if let r = story.ready(t) {
            let word = r.now >= 80 ? tr("высокая", "high") : r.now >= 65 ? tr("хорошая", "good") : r.now >= 50 ? tr("умеренная", "moderate") : tr("низкая", "low")
            let h = Int(r.hours.rounded())
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.now)").font(.system(size: 44, weight: .semibold)).monospacedDigit().foregroundStyle(Tone.text(Double(r.now)))
                    Text(r.penalty >= 1 ? tr("\(word), утром \(r.morning)", "\(word), morning \(r.morning)") : tr("из 100, \(word)", "of 100, \(word)"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(h > 0 ? tr("~\(h) ч", "~\(h) h") : r.now >= 75 ? tr("готовы", "ready") : r.now >= 50 ? tr("с умом", "be smart") : tr("отдых", "rest"))
                        .font(.title.weight(.semibold)).monospacedDigit()
                    Text(h > 0 ? tr("восстановление", "recovery") : r.now >= 75 ? tr("можно тяжёлую", "hard is fine") : r.now >= 50 ? tr("лёгкая или средняя", "easy or moderate") : tr("лучше отдых", "better rest"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if model.historyLoading {
            HStack(spacing: 10) {
                ProgressView()
                Text(tr("Считаю нормы за год, первый раз до пары минут", "Computing a year of baselines, the first time takes a couple of minutes")).foregroundStyle(.secondary)
            }
        } else {
            Text(tr("Нужно хотя бы 10 дней с HRV или пульсом покоя", "Needs at least 10 days of HRV or resting HR")).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var morning: some View {
        let f = story.forecast(t, hours: hours), early = t < 276
        Text(tr("Каким будет утро", "How the morning will look")).font(.title3.weight(.semibold))
        Text(early ? tr("Если лечь в 23:00 и проспать", "If you go to bed at 23:00 and sleep") : tr("Если сейчас лечь и проспать", "If you go to bed now and sleep"))
            .foregroundStyle(.secondary)
        Picker(tr("Часов сна", "Hours of sleep"), selection: $hours) {
            ForEach(5...9, id: \.self) { Text(tr("\($0) ч", "\($0) h")).tag($0) }
        }
        .pickerStyle(.segmented)
        (Text(tr("Проснётесь с запасом около ", "You will wake up with about ")) + Text("\(f)").foregroundStyle(Tone.text(Double(f))) + Text(tr(", плюс-минус 7", ", give or take 7")))
            .font(.title3.weight(.medium)).monospacedDigit().padding(.top, 4)
            .fixedSize(horizontal: false, vertical: true)
        if early {
            Text(tr("Вечерняя тренировка сделает утро ниже.", "An evening workout will lower the morning.")).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var sync: some View {
        if let s = model.lastSync {
            Text(tr("Данные из Здоровья, обновлено в \(Fmt.time(s)).", "Data from Health, updated at \(Fmt.time(s)).")).font(.subheadline).foregroundStyle(.secondary)
        }
        Button {
            refreshing = true
            Task { await model.refresh(force: true); refreshing = false }
        } label: {
            HStack(spacing: 8) {
                if refreshing { ProgressView().controlSize(.small) }
                Text(refreshing ? tr("Обновляю…", "Updating…") : tr("Обновить", "Refresh")).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .disabled(refreshing)
    }
}

private extension Color {
    /// Тот же цвет, затемнённый на долю k
    func mix(black k: Double) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r) * (1 - k), green: Double(g) * (1 - k), blue: Double(b) * (1 - k))
    }
}

// MARK: - Кривая дня

/// Уровень запаса за сутки: ведите пальцем, чтобы перемотать день.
/// Снизу полосы сна, прогулок и тренировок, пунктиром — спокойный вечер до 23:00.
private struct DayCurve: View {
    let story: DayStory
    @Binding var cursor: Int?
    @Binding var scrubbing: Bool
    /// nil — направление жеста ещё не понятно, false — это прокрутка экрана
    @State private var horizontal: Bool?

    private var t: Int { min(cursor ?? story.now, story.now) }

    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in draw(ctx, size) }
                .contentShape(Rectangle())
                .onTapGesture { p in move(p.x, g.size.width) }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { v in
                            if horizontal == nil {
                                horizontal = abs(v.translation.width) > abs(v.translation.height)
                                scrubbing = horizontal == true
                            }
                            if horizontal == true { move(v.location.x, g.size.width) }
                        }
                        .onEnded { _ in horizontal = nil; scrubbing = false }
                )
        }
        .sensoryFeedback(.selection, trigger: t / 12)
        .accessibilityElement()
        .accessibilityLabel(tr("Время дня", "Time of day"))
        .accessibilityValue(Fmt.time(story.date.addingTimeInterval(Double(t) * 300)) + ", \(Int(story.level(t).rounded()))")
        .accessibilityAdjustableAction { d in cursor = min(story.now, max(0, t + (d == .increment ? 6 : -6))) }
    }

    private func move(_ x: CGFloat, _ width: CGFloat) {
        guard width > 0 else { return }
        let i = min(story.now, max(0, Int((x / width * 287).rounded())))
        cursor = i >= story.now ? nil : i
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height, base = h - 26   // ниже — часы суток
        let bars = base - 7, floor = base - 32               // полосы событий и их значки
        func X(_ i: Double) -> CGFloat { CGFloat(i / 287) * w }
        func Y(_ v: Double) -> CGFloat { 14 + CGFloat(1 - v / 100) * (floor - 14) }
        func line(_ r: ClosedRange<Int>) -> Path {
            Path { p in
                for i in r {
                    let q = CGPoint(x: X(Double(i)), y: Y(story.level(i)))
                    if i == r.lowerBound { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
        }
        let past = line(0...t)
        var area = past
        area.addLine(to: CGPoint(x: X(Double(t)), y: base)); area.addLine(to: CGPoint(x: 0, y: base)); area.closeSubpath()
        ctx.fill(area, with: .color(.black.opacity(0.18)))
        if t < story.now { ctx.stroke(line(t...story.now), with: .color(.white.opacity(0.45)), lineWidth: 2) }
        let evening = story.evening
        if evening.count > 1 {
            let p = Path { p in
                for (n, e) in evening.enumerated() {
                    let q = CGPoint(x: X(Double(e.slot)), y: Y(e.level))
                    if n == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
            ctx.stroke(p, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 6]))
            if let e = evening.last {
                ctx.draw(Text(tr("≈\(Int(e.level.rounded())) к 23:00", "≈\(Int(e.level.rounded())) by 23:00")).font(.footnote).foregroundStyle(.white),
                         at: CGPoint(x: X(Double(e.slot)), y: Y(e.level) - 16), anchor: .trailing)
            }
        }
        ctx.stroke(past, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

        // события дня: полоса показывает, где началось и где закончилось
        var events: [(a: Int, b: Int, icon: String)] = []
        if story.night != nil, let on = story.asleepSlot, let off = story.wakeSlot, on <= t { events.append((on, min(off, t), "moon.fill")) }
        for x in story.walks(t) { events.append((x.from, x.to + 1, "figure.walk")) }
        for x in story.works where !x.isWalk && x.from <= t { events.append((x.from, min(x.to, t), x.symbol)) }
        events.sort { $0.a < $1.a }
        var lastIcon: CGFloat = -100
        for e in events {
            let a = X(Double(e.a)), b = max(a + 4, X(Double(e.b)))
            ctx.fill(Path(roundedRect: CGRect(x: a, y: bars - 2.5, width: b - a, height: 5), cornerRadius: 2.5), with: .color(.white))
            let c = min(w - 10, max(10, (a + b) / 2))
            guard c - lastIcon > 20 else { continue }
            lastIcon = c
            ctx.draw(Text(Image(systemName: e.icon)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white), at: CGPoint(x: c, y: bars - 14))
        }

        let x = X(Double(t)), y = Y(story.level(t))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: base)) }, with: .color(.white), lineWidth: 1.5)
        let dot = min(w - 9, max(9, x))
        ctx.fill(Path(ellipseIn: CGRect(x: dot - 9, y: y - 9, width: 18, height: 18)), with: .color(.white))

        for (n, hour) in [0, 6, 12, 18, 24].enumerated() {
            let anchor: UnitPoint = n == 0 ? .leading : n == 4 ? .trailing : .center
            ctx.draw(Text(String(format: "%d:00", hour)).font(.footnote).foregroundStyle(.white),
                     at: CGPoint(x: n == 0 ? 20 : n == 4 ? w - 20 : X(Double(hour) * 12), y: h - 9), anchor: anchor)
        }
    }
}

// MARK: - Выбор дня

/// Лента дней: точка под числом — в этот день была тренировка
private struct DayRibbon: View {
    let shown: Date
    let today: Date
    let trained: Set<Date>
    let field: Color
    let select: (Date) -> Void

    var body: some View {
        let cal = Calendar.current
        let back = cal.dateComponents([.day], from: shown, to: today).day ?? 0
        // для давнего дня лента сдвигается к нему
        let end = back > 28 ? cal.date(byAdding: .day, value: 10, to: shown)! : today
        let days = (0..<35).reversed().map { cal.date(byAdding: .day, value: -$0, to: end)! }
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(days, id: \.self) { d in
                        let on = cal.isDate(d, inSameDayAs: shown)
                        Button { select(d) } label: {
                            VStack(spacing: 1) {
                                Text(Fmt.dayShort(d)).font(.footnote)
                                Text(Fmt.dayNum(d)).font(.title3.weight(.semibold)).monospacedDigit()
                                Circle().frame(width: 5, height: 5).opacity(trained.contains(cal.startOfDay(for: d)) ? 1 : 0)
                            }
                            .foregroundStyle(on ? field : .white)
                            .frame(width: 50, height: 66)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? Color.white : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(d)
                        .accessibilityLabel(Fmt.dayLong(d))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
            .onAppear { if let d = days.first(where: { cal.isDate($0, inSameDayAs: shown) }) { proxy.scrollTo(d, anchor: .center) } }
        }
        .padding(.top, 8)
    }
}

/// Календарь: полоска под числом — готовность в этот день
private struct DayCalendar: View {
    @EnvironmentObject var model: AppModel
    let selected: Date
    let today: Date
    let pick: (Date) -> Void
    @State private var month = Date.distantPast
    @State private var ready: [Date: Int] = [:]

    private var cal: Calendar { var c = Calendar.current; c.locale = Fmt.loc; c.firstWeekday = 2; return c }
    private func start(_ d: Date) -> Date { cal.dateInterval(of: .month, for: d)?.start ?? d }
    private var first: Date { model.history?.days.first { $0.steps != nil || $0.rhr != nil || $0.sleepMin != nil }?.date ?? model.dayDate(1) }

    var body: some View {
        let m = month == .distantPast ? start(selected) : month
        let count = cal.range(of: .day, in: .month, for: m)?.count ?? 30
        let lead = (cal.component(.weekday, from: m) + 5) % 7
        let prev = cal.date(byAdding: .month, value: -1, to: m)!, next = cal.date(byAdding: .month, value: 1, to: m)!
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    arrow("chevron.left", tr("Предыдущий месяц", "Previous month"), prev, prev >= start(first))
                    Spacer()
                    Text(title(m)).font(.title3.weight(.semibold))
                    Spacer()
                    arrow("chevron.right", tr("Следующий месяц", "Next month"), next, next <= today)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(weekday(i)).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(0..<lead, id: \.self) { i in Color.clear.frame(height: 1).id("gap\(i)") }
                    ForEach(0..<count, id: \.self) { i in
                        cell(cal.date(byAdding: .day, value: i, to: m)!, i + 1)
                    }
                }
                Text(tr("Полоска под числом: готовность в этот день.", "The bar under the number is that day's readiness.")).font(.footnote).foregroundStyle(.secondary)
                Button { pick(today) } label: {
                    Text(tr("Сегодня", "Today")).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 16)
        }
        .task(id: m) { ready = marks(m, count) }
    }

    private func title(_ m: Date) -> String {
        let s = m.formatted(.dateTime.month(.wide).year().locale(Fmt.loc))
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private func weekday(_ i: Int) -> String {
        let s = cal.shortStandaloneWeekdaySymbols
        return s[(i + 1) % 7]
    }

    private func arrow(_ icon: String, _ label: String, _ to: Date, _ enabled: Bool) -> some View {
        Button { month = to } label: { Image(systemName: icon).fontWeight(.semibold).frame(width: 48, height: 48).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.3)
            .accessibilityLabel(label)
    }

    private func cell(_ d: Date, _ n: Int) -> some View {
        let on = cal.isDate(d, inSameDayAs: selected), open = d >= cal.startOfDay(for: first) && d <= today, r = ready[d]
        return Button { pick(d) } label: {
            VStack(spacing: 4) {
                Text("\(n)").font(.body.weight(.medium)).monospacedDigit()
                Capsule().fill(r.map { Tone.text(Double($0)) } ?? .clear).frame(width: 18, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary, lineWidth: 2))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!open).opacity(open ? 1 : 0.3)
        .accessibilityLabel(Fmt.date(d) + (r.map { tr(", готовность \($0)", ", readiness \($0)") } ?? ""))
    }

    private func marks(_ m: Date, _ count: Int) -> [Date: Int] {
        guard let h = model.patchedHistory, let rep = model.report else { return [:] }
        var out: [Date: Int] = [:]
        for i in 0..<count {
            guard let d = cal.date(byAdding: .day, value: i, to: m), d <= today else { break }
            if d == today, let r = rep.readiness { out[d] = r.score; continue }
            if let r = TrainingEngine.snapshot(at: d, days: h.days, pmc: rep.pmc)?.readiness { out[d] = r.score }
        }
        return out
    }
}

// MARK: - Плитка и мини-графики

private struct DayTile<Chart: View>: View {
    let icon: String
    let color: Color
    let title: String
    let value: String
    var unit = ""
    let note: String
    let action: () -> Void
    @ViewBuilder let chart: Chart

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.subheadline.weight(.semibold))
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                .foregroundStyle(color)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value).font(.system(size: 29, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                    if !unit.isEmpty { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                chart.frame(maxWidth: .infinity).frame(height: 30).padding(.vertical, 4)
                Text(note.isEmpty ? " " : note).font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: false).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemBackground)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

private struct MiniBars: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard !values.isEmpty else { return }
            let top = max(1, values.max() ?? 1), step = size.width / CGFloat(values.count)
            for (i, v) in values.enumerated() {
                let h = max(1.5, CGFloat(v / top) * size.height)
                ctx.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step + step * 0.15, y: size.height - h, width: step * 0.7, height: h), cornerRadius: 1), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct MiniLine: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
            let p = Path { p in
                for (i, v) in values.enumerated() {
                    let q = CGPoint(x: CGFloat(i) / CGFloat(values.count - 1) * size.width, y: size.height - 2 - CGFloat((v - lo) / max(1e-9, hi - lo)) * (size.height - 4))
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
