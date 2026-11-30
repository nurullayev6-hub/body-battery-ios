import SwiftUI
import Charts

/// «Нагрузка»: форма/усталость/свежесть, ACWR, недели, виды спорта, распределение интенсивности
struct LoadView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let rep = model.report {
                    formCard(rep)
                    pmcChart(rep)
                    acwrCard(rep)
                    weeksCard(rep)
                    sportsCard(rep)
                    intensityCard(rep)
                    recentCard(rep)
                    method
                } else {
                    Card {
                        HStack(spacing: 12) {
                            if model.historyLoading { ProgressView() }
                            Text(tr("Загружаю тренировки за год…", "Loading a year of workouts…")).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("Нагрузка", "Training load"))
        .toolbar { SettingsButton() }
        .refreshable { await model.refresh() }
    }

    private var ctlColor: Color { Palette.accent }
    private var atlColor: Color { Palette.activity }
    private var tsbColor: Color { Palette.sleep }

    private func formCard(_ rep: TrainingReport) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Stat(label: tr("Форма CTL", "Fitness CTL"), value: "\(Int(rep.ctl.rounded()))", color: ctlColor)
                    Stat(label: tr("Усталость ATL", "Fatigue ATL"), value: "\(Int(rep.atl.rounded()))", color: atlColor)
                    Stat(label: tr("Свежесть TSB", "Form TSB"), value: Fmt.signed(rep.tsb), color: tsbColor)
                }
                Text(rep.formState.title).font(.headline)
                Text(rep.formState.note).font(.subheadline).foregroundStyle(.secondary)
                Text(tr("Изменение формы за 7 дней: ", "Fitness change over 7 days: ") + (rep.ramp >= 0 ? "+" : "") + Fmt.one(rep.ramp))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func pmcChart(_ rep: TrainingReport) -> some View {
        PMCCard(pmc: rep.pmc, ctlColor: ctlColor, atlColor: atlColor, tsbColor: tsbColor)
    }

    private func acwrCard(_ rep: TrainingReport) -> some View {
        Card(title: tr("Баланс нагрузки", "Load balance"),
             subtitle: tr("ACWR = средняя нагрузка за 7 дней / за 28 дней", "ACWR = 7-day average load / 28-day average")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Stat(label: "ACWR", value: rep.acwr.map { Fmt.two($0) } ?? "—", color: acwrColor(rep.acwr))
                    Stat(label: tr("Острая (7 дн)", "Acute (7 d)"), value: "\(Int(rep.acute7.rounded()))")
                    Stat(label: tr("Хроническая (28 дн)", "Chronic (28 d)"), value: "\(Int(rep.chronic28.rounded()))")
                }
                ACWRBar(value: rep.acwr)
                HStack {
                    Stat(label: tr("Монотонность", "Monotony"), value: rep.monotony.map { Fmt.one($0) } ?? "—",
                         color: (rep.monotony ?? 0) > 2 ? Palette.med : .primary)
                    Stat(label: tr("Напряжение", "Strain"), value: "\(Int(rep.strain.rounded()))")
                }
                Text(acwrText(rep.acwr)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func acwrColor(_ a: Double?) -> Color {
        guard let a else { return .primary }
        return a > 1.5 ? Palette.high : a > 1.3 ? Palette.med : a < 0.8 ? Palette.sleep : Palette.rest
    }

    private func acwrText(_ a: Double?) -> String {
        guard let a else { return tr("Нужно больше истории тренировок с пульсом.", "Needs more workout history with heart rate.") }
        if a > 1.5 { return tr("Опасная зона: нагрузка выросла слишком резко.", "Danger zone: load jumped too fast.") }
        if a > 1.3 { return tr("Повышенный риск: нагрузка растёт быстро.", "Caution: load is rising fast.") }
        if a >= 0.8 { return tr("Оптимальная зона 0,8–1,3: нагрузка растёт безопасно.", "Sweet spot 0.8–1.3: load is building safely.") }
        return tr("Ниже 0,8: нагрузки меньше, чем организм привык. Форма начнёт снижаться.", "Below 0.8: less load than you are used to. Fitness will start to fade.")
    }

    private func weeksCard(_ rep: TrainingReport) -> some View {
        Card(title: tr("Нагрузка по неделям", "Weekly load"), subtitle: tr("Последние 12 недель, hrTSS", "Last 12 weeks, hrTSS")) {
            Chart {
                ForEach(rep.weeks) { w in
                    BarMark(x: .value("Неделя", w.start, unit: .day), y: .value("Нагрузка", w.load), width: 14)
                        .foregroundStyle(Palette.accent.gradient)
                        .cornerRadius(4)
                }
            }
            .frame(height: 170)
            if let w = rep.weeks.last {
                Text(tr("Эта неделя: ", "This week: ") + "\(Int(w.load.rounded())) hrTSS, " + Fmt.hm(w.minutes))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func sportsCard(_ rep: TrainingReport) -> some View {
        let total = max(1, rep.sports.reduce(0) { $0 + $1.load })
        return Card(title: tr("Виды спорта, 28 дней", "Sports, 28 days"), subtitle: tr("Доля в общей нагрузке", "Share of total load")) {
            if rep.sports.isEmpty {
                Text(tr("Тренировок за 4 недели нет.", "No workouts in 4 weeks.")).foregroundStyle(.secondary)
            }
            ForEach(rep.sports) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(s.group.title).font(.subheadline)
                        Spacer()
                        Text("\(Int((s.load / total * 100).rounded()))% · \(s.count)× · " + Fmt.hm(s.minutes))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressView(value: s.load, total: total).tint(Palette.accent)
                }
            }
            if rep.noHRCount > 0 {
                Text(tr("Тренировок без пульса: \(rep.noHRCount). Их нагрузка не учтена.", "Workouts without heart rate: \(rep.noHRCount). Their load is not counted."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func intensityCard(_ rep: TrainingReport) -> some View {
        let d = rep.intensity
        let names = [tr("Легко", "Easy"), tr("Средне", "Moderate"), tr("Тяжело", "Hard")]
        let colors = [Palette.zones[1], Palette.zones[2], Palette.zones[4]]
        let lt = Int(model.profile.thresholdHR)
        let ranges = ["< \(Int(0.9 * Double(lt)))", "\(Int(0.9 * Double(lt)))–\(lt)", "> \(lt)"]
        return Card(title: tr("Распределение интенсивности", "Intensity distribution"),
                    subtitle: tr("28 дней, без ходьбы. Зоны от пульса на пороге \(lt)", "28 days, walks excluded. Zones from threshold HR \(lt)")) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { i in
                        if d.fractions[i] > 0 {
                            Rectangle().fill(colors[i]).frame(width: max(2, g.size.width * d.fractions[i] - 2))
                        }
                    }
                }
            }
            .frame(height: 16)
            .clipShape(Capsule())
            ForEach(0..<3, id: \.self) { i in
                HStack {
                    Circle().fill(colors[i]).frame(width: 10, height: 10)
                    Text(names[i]).font(.subheadline)
                    Text(ranges[i]).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((d.fractions[i] * 100).rounded()))%").font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text(Fmt.hm(Int(d.minutes[i]))).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                }
            }
            HStack {
                Text(tr("Модель: ", "Model: ") + d.model).font(.headline)
                Spacer()
                if let pi = d.pi { Text(tr("Индекс поляризации ", "Polarization index ") + Fmt.two(pi)).font(.caption).foregroundStyle(.secondary) }
            }
            Text(d.advice).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func recentCard(_ rep: TrainingReport) -> some View {
        Card(title: tr("Последние тренировки", "Recent workouts")) {
            ForEach(rep.workouts.prefix(12)) { x in
                let info = WorkoutTypeInfo.of(raw: x.w.activity)
                HStack(spacing: 12) {
                    Image(systemName: info.symbol).foregroundStyle(.white).frame(width: 32, height: 32)
                        .background(Circle().fill(Palette.activity))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.name).font(.subheadline.weight(.semibold))
                        Text(rowDetail(x.w)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(x.w.hasHR ? "\(Int(x.load.rounded()))" : "—").font(.headline).monospacedDigit()
                        Text(x.w.hasHR ? "hrTSS · \(x.avgHR) " + tr("уд", "bpm") as String : tr("нет пульса", "no HR")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func rowDetail(_ w: LoadWorkout) -> String {
        var s = Fmt.date(w.start) + ", " + Fmt.hm(w.minutes)
        if w.distance > 300 { s += ", " + Fmt.one(w.distance / 1000) + tr(" км", " km") }
        return s
    }

    private var method: some View {
        Card(title: tr("Как считается", "How it works")) {
            Text(tr("""
            • Нагрузка тренировки — TRIMP Банистера по поминутному пульсу, переведённый в hrTSS: 100 = час на пульсе порога.
            • Форма (CTL) — экспоненциальное среднее нагрузки за 42 дня, усталость (ATL) — за 7 дней, свежесть (TSB) = CTL − ATL на вчера. Это модель «импульс–отклик» Банистера.
            • ACWR — соотношение острой и хронической нагрузки (Габбетт). Монотонность и напряжение — по Фостеру.
            • Интенсивность — три зоны по пульсу порога; индекс поляризации — по Треффу.
            Пульс покоя, максимальный и пороговый можно поправить в настройках.
            """, """
            • Workout load is Banister TRIMP from minute-by-minute heart rate, scaled to hrTSS: 100 = one hour at threshold HR.
            • Fitness (CTL) is a 42-day exponential average of load, fatigue (ATL) a 7-day one, form (TSB) = yesterday's CTL − ATL. This is Banister's impulse-response model.
            • ACWR is the acute-to-chronic workload ratio (Gabbett). Monotony and strain follow Foster.
            • Intensity uses three zones from threshold HR; the polarization index follows Treff.
            You can adjust resting, max and threshold HR in Settings.
            """))
            .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Шкала ACWR с зонами 0,8–1,3–1,5
struct ACWRBar: View {
    var value: Double?
    private var maxV: Double { 2.0 }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Rectangle().fill(Palette.sleep.opacity(0.35)).frame(width: w * 0.8 / maxV)
                    Rectangle().fill(Palette.rest.opacity(0.6)).frame(width: w * 0.5 / maxV)
                    Rectangle().fill(Palette.med.opacity(0.6)).frame(width: w * 0.2 / maxV)
                    Rectangle().fill(Palette.high.opacity(0.6))
                }
                .clipShape(Capsule())
                if let v = value {
                    Circle().fill(Color.primary).frame(width: 14, height: 14)
                        .offset(x: max(0, min(w - 14, w * min(v, maxV) / maxV - 7)))
                }
            }
        }
        .frame(height: 14)
    }
}

/// Форма, усталость и свежесть с выбором периода и касанием по графику
struct PMCCard: View {
    var pmc: [DayLoad]
    var ctlColor: Color
    var atlColor: Color
    var tsbColor: Color

    @State private var period: ChartPeriod = .month
    @State private var selected: Date?

    private let periods: [ChartPeriod] = [.week, .month, .half, .year]

    var body: some View {
        let (a, b) = period.range(now: Date())
        let pts = pmc.filter { $0.date >= a && $0.date < b }
        let sel = selected.flatMap { s in pts.min { abs($0.date.addingTimeInterval(43200).timeIntervalSince(s)) < abs($1.date.addingTimeInterval(43200).timeIntervalSince(s)) } }
        let ctlName = tr("Форма", "Fitness"), atlName = tr("Усталость", "Fatigue"), loadName = tr("Нагрузка дня", "Daily load")
        let barUnit: Calendar.Component = period == .year ? .weekOfYear : .day
        let bars = loadBars(pts, unit: barUnit)
        return VStack(spacing: 16) {
            Card(title: tr("Форма и усталость", "Fitness and fatigue"),
                 subtitle: period == .year ? tr("Столбики — средняя нагрузка дня за неделю (hrTSS)", "Bars show average daily load per week (hrTSS)")
                                           : tr("Столбики — нагрузка дня (hrTSS)", "Bars show daily load (hrTSS)")) {
                Picker("", selection: $period) {
                    ForEach(periods) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                header(sel, a, b, pts)
                Chart {
                    ForEach(bars, id: \.0) { d in
                        BarMark(x: .value("Дата", d.0, unit: barUnit), y: .value("Нагрузка", d.1))
                            .foregroundStyle(by: .value("Ряд", loadName))
                            .opacity(0.35)
                    }
                    ForEach(pts) { p in
                        LineMark(x: .value("Дата", p.date, unit: .day), y: .value("CTL", p.ctl), series: .value("Ряд", ctlName))
                            .foregroundStyle(by: .value("Ряд", ctlName))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Дата", p.date, unit: .day), y: .value("ATL", p.atl), series: .value("Ряд", atlName))
                            .foregroundStyle(by: .value("Ряд", atlName))
                            .interpolationMethod(.monotone)
                    }
                    if let sel {
                        RuleMark(x: .value("Выбор", sel.date, unit: .day)).foregroundStyle(Color.secondary.opacity(0.4))
                    }
                }
                .chartForegroundStyleScale([ctlName: ctlColor, atlName: atlColor, loadName: Color.gray])
                .chartXScale(domain: a...b)
                .chartXAxis { axis(a, b) }
                .chartXSelection(value: $selected)
                .sensoryFeedback(.selection, trigger: sel?.date)
                .frame(height: 220)
            }
            Card(title: tr("Свежесть (TSB)", "Form (TSB)"),
                 subtitle: tr("Выше 0 — свежесть, от −10 до −30 — продуктивная нагрузка, ниже −30 — перегрузка", "Above 0 is fresh, −10 to −30 is productive, below −30 is overreaching")) {
                Chart {
                    RectangleMark(xStart: .value("с", a), xEnd: .value("по", b),
                                  yStart: .value("н", -30), yEnd: .value("в", -10))
                        .foregroundStyle(Palette.rest.opacity(0.10))
                    ForEach(pts) { p in
                        AreaMark(x: .value("Дата", p.date, unit: .day), y: .value("TSB", p.tsb))
                            .foregroundStyle(tsbColor.opacity(0.25))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Дата", p.date, unit: .day), y: .value("TSB", p.tsb))
                            .foregroundStyle(tsbColor)
                            .interpolationMethod(.monotone)
                    }
                    RuleMark(y: .value("0", 0)).foregroundStyle(.secondary)
                    if let sel {
                        RuleMark(x: .value("Выбор", sel.date, unit: .day)).foregroundStyle(Color.secondary.opacity(0.4))
                        PointMark(x: .value("Дата", sel.date, unit: .day), y: .value("TSB", sel.tsb)).foregroundStyle(tsbColor)
                    }
                }
                .chartXScale(domain: a...b)
                .chartXAxis { axis(a, b) }
                .chartXSelection(value: $selected)
                .frame(height: 160)
            }
        }
        .onChange(of: period) { selected = nil }
    }

    private func axis(_ a: Date, _ b: Date) -> some AxisContent {
        AxisMarks(values: period.axisDates(a, b)) { v in
            AxisGridLine()
            AxisValueLabel(anchor: .topLeading) {
                if let d = v.as(Date.self) { Text(period.axisLabel(d)) }
            }
        }
    }

    private func loadBars(_ pts: [DayLoad], unit: Calendar.Component) -> [(Date, Double)] {
        guard unit != .day else { return pts.map { ($0.date, $0.load) } }
        let cal = Calendar.current
        var g: [Date: [Double]] = [:]
        for p in pts { g[cal.dateInterval(of: unit, for: p.date)?.start ?? p.date, default: []].append(p.load) }
        return g.map { ($0.key, mean($0.value)) }.sorted { $0.0 < $1.0 }
    }

    private func header(_ sel: DayLoad?, _ a: Date, _ b: Date, _ pts: [DayLoad]) -> some View {
        let p = sel ?? pts.last
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                item(tr("Форма", "Fitness"), p.map { "\(Int($0.ctl.rounded()))" } ?? "—", ctlColor)
                item(tr("Усталость", "Fatigue"), p.map { "\(Int($0.atl.rounded()))" } ?? "—", atlColor)
                item(tr("Свежесть", "Form"), p.map { Fmt.signed($0.tsb) } ?? "—", tsbColor)
                item(tr("Нагрузка", "Load"), p.map { "\(Int($0.load.rounded()))" } ?? "—", .secondary)
            }
            Text(sel.map { ChartPeriod.week.bucketLabel($0.date) } ?? period.rangeLabel(a, b))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func item(_ name: String, _ value: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit().foregroundStyle(c)
        }
    }
}
