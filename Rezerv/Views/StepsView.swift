import SwiftUI
import Charts

/// Шаги, дистанция ходьбы и бега, этажи — как в «Здоровье» и «Фитнесе».
/// Плюс то, чего там нет: как прогулки повлияли на резерв энергии.
struct StepsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("stepGoal") private var goal = 10000

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                DayStrip(compact: true)
                let d = StepsDay.make(model, day: model.selectedDay)
                overview(d)
                StepsHourChart(day: d)
                energyCard(d)
                trends()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .dayMiniHeader(mini)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("Шаги", "Steps"))
        .toolbar { SettingsButton() }
        .refreshable { await model.refresh() }
    }

    private var mini: String {
        let d = StepsDay.make(model, day: model.selectedDay)
        return Fmt.int(d.steps) + tr(" шагов · ", " steps · ") + Fmt.km(d.meters)
    }

    private func overview(_ d: StepsDay) -> some View {
        let p = min(1, d.steps / Double(max(1, goal)))
        return Card {
            HStack(alignment: .center, spacing: 18) {
                ZStack {
                    Circle().stroke(Palette.steps.opacity(0.15), lineWidth: 12)
                    Circle().trim(from: 0, to: p)
                        .stroke(Palette.steps, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "figure.walk").font(.title2.weight(.semibold)).foregroundStyle(Palette.steps)
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Шаги", "Steps")).font(.subheadline).foregroundStyle(.secondary)
                    Text(Fmt.int(d.steps))
                        .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Menu {
                        Picker(tr("Цель", "Goal"), selection: $goal) {
                            ForEach(Array(stride(from: 4000, through: 25000, by: 1000)), id: \.self) { Text(Fmt.int(Double($0))).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tr("\(Int((p * 100).rounded()))% от цели \(Fmt.int(Double(goal)))", "\(Int((p * 100).rounded()))% of \(Fmt.int(Double(goal))) goal"))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .font(.caption)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack {
                Stat(label: tr("Дистанция", "Distance"), value: Fmt.kmValue(d.meters), unit: tr("км", "km"), color: Palette.pace)
                Stat(label: tr("Этажи", "Flights"), value: "\(Int(d.flights.rounded()))", color: Palette.med)
                Stat(label: tr("Активно", "Active"), value: Fmt.hm(d.activeMinutes))
            }
            if d.steps > 0 && d.meters > 0 {
                Text(tr("Средняя длина шага около \(Int((d.meters / d.steps * 100).rounded())) см. Дистанция — ходьба и бег за день, включая тренировки.",
                        "Average step length about \(Int((d.meters / d.steps * 100).rounded())) cm. Distance is walking and running for the day, workouts included."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Как шаги этого дня повлияли на резерв: прогулки без записанной тренировки и сами тренировки
    private func energyCard(_ d: StepsDay) -> some View {
        Card(title: tr("Шаги и резерв энергии", "Steps and energy reserve"),
             subtitle: tr("Сколько энергии забрала ходьба в этот день", "How much energy walking took this day")) {
            HStack {
                Stat(label: tr("Ходьба без тренировки", "Walking, no workout"), value: Fmt.hm(d.walkMinutes))
                Stat(label: tr("Расход", "Drain"), value: d.walkMinutes > 0 ? Fmt.signed(d.walkDrain) : "0", color: Palette.activity)
            }
            if d.workoutMinutes > 0 {
                HStack {
                    Stat(label: tr("Тренировки", "Workouts"), value: Fmt.hm(d.workoutMinutes))
                    Stat(label: tr("Расход", "Drain"), value: Fmt.signed(d.workoutDrain), color: Palette.high)
                }
            }
            if d.walkMinutes > 0 {
                Text(tr("Шагов в эти отрезки: \(Fmt.int(d.walkSteps)).", "Steps in these stretches: \(Fmt.int(d.walkSteps)).")).font(.caption).foregroundStyle(.secondary)
            }
            Text(tr("Резерв считает ходьбу активностью, когда за 5 минут больше \(Int(EnergyConfig.walkStepsPerSlot)) шагов (около 60 в минуту), даже если тренировка не записана. Расход растёт с пульсом: спокойная прогулка стоит немного, быстрый шаг в горку — заметно больше. Медленные шаги по дому считаются обычным бодрствованием.",
                    "The reserve counts walking as activity when there are more than \(Int(EnergyConfig.walkStepsPerSlot)) steps in 5 minutes (about 60 per minute), even without a recorded workout. Drain grows with heart rate: an easy stroll costs little, a brisk uphill walk much more. Slow steps around the house count as ordinary waking time."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func trends() -> some View {
        if let h = model.history {
            let steps = h.days.compactMap { d in d.steps.map { SeriesPoint(date: d.date, value: $0) } }
            let km = h.days.compactMap { d in d.distance.map { SeriesPoint(date: d.date, value: $0 / 1000) } }
            let fl = h.days.compactMap { d in d.flights.map { SeriesPoint(date: d.date, value: $0) } }
            summary(h.days)
            PeriodChartCard(title: tr("Шаги", "Steps"),
                            note: tr("За неделю и месяц — шаги по дням, за 6 месяцев и год — среднее в день. Пунктир — ваша цель.", "Week and month show daily steps, 6 months and year show the daily average. The dashed line is your goal."),
                            chart: PeriodChart(unit: tr("шагов", "steps"), color: Palette.steps, initial: .week,
                                               daily: steps, goal: Double(goal), format: { Fmt.int($0) }))
            PeriodChartCard(title: tr("Дистанция ходьбы и бега", "Walking + running distance"),
                            chart: PeriodChart(unit: tr("км", "km"), color: Palette.pace, digits: 1, initial: .week, daily: km))
            PeriodChartCard(title: tr("Пройдено этажей", "Flights climbed"),
                            note: tr("Один этаж — около 3 метров подъёма пешком.", "One flight is about 3 m of climbing on foot."),
                            chart: PeriodChart(unit: tr("этажей", "flights"), color: Palette.med, initial: .week, daily: fl))
        } else if model.historyLoading {
            Card { HStack(spacing: 12) { ProgressView(); Text(tr("Загружаю шаги за год…", "Loading a year of steps…")).foregroundStyle(.secondary) } }
        }
    }

    /// Средние и рекорды, как «Тенденции» в «Фитнесе»
    private func summary(_ days: [DailyHealth]) -> some View {
        func avg(_ n: Int, _ f: (DailyHealth) -> Double?) -> Double? {
            let v = days.suffix(n + 1).dropLast().compactMap(f).filter { $0 > 0 }   // без сегодняшнего неполного дня
            return v.isEmpty ? nil : mean(v)
        }
        let best = days.filter { ($0.steps ?? 0) > 0 }.max { ($0.steps ?? 0) < ($1.steps ?? 0) }
        let a7 = avg(7, \.steps), a30 = avg(30, \.steps), a365 = avg(365, \.steps)
        let km30 = days.suffix(30).compactMap(\.distance).reduce(0, +)
        let trendUp = (a7 ?? 0) >= (a30 ?? 0)
        return Card(title: tr("В среднем", "Averages"), subtitle: tr("Без сегодняшнего дня", "Excluding today")) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Stat(label: tr("За 7 дней", "Last 7 days"), value: a7.map { Fmt.int($0) } ?? "—", color: Palette.steps)
                    Stat(label: tr("За 30 дней", "Last 30 days"), value: a30.map { Fmt.int($0) } ?? "—")
                }
                GridRow {
                    Stat(label: tr("За год", "Year"), value: a365.map { Fmt.int($0) } ?? "—")
                    Stat(label: tr("Км за 30 дней", "Km in 30 days"), value: Fmt.kmValue(km30))
                }
            }
            if let a7, let a30, a30 > 0 {
                Label(trendUp ? tr("Последнюю неделю вы ходите больше обычного (+\(Int(((a7 / a30 - 1) * 100).rounded()))%)", "You walked more than usual this week (+\(Int(((a7 / a30 - 1) * 100).rounded()))%)")
                              : tr("Последнюю неделю шагов меньше обычного (−\(Int(((1 - a7 / a30) * 100).rounded()))%)", "Fewer steps than usual this week (−\(Int(((1 - a7 / a30) * 100).rounded()))%)"),
                      systemImage: trendUp ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(trendUp ? Palette.rest : Palette.med)
            }
            if let best, let s = best.steps {
                Text(tr("Рекорд за год: \(Fmt.int(s)) шагов, \(Fmt.km(best.distance ?? 0)) — \(Fmt.date(best.date)).",
                        "Best day of the year: \(Fmt.int(s)) steps, \(Fmt.km(best.distance ?? 0)) — \(Fmt.date(best.date))."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Шаги одного дня недели: по часам и итоги, плюс влияние на резерв
struct StepsDay {
    var day: Int
    var date: Date
    var hours: [(hour: Int, steps: Double, meters: Double)]
    var steps: Double
    var meters: Double
    var flights: Double
    var activeMinutes: Int          // 5-минутки, где было хоть 300 шагов
    var walkMinutes = 0
    var walkDrain = 0.0
    var walkSteps = 0.0
    var workoutMinutes = 0
    var workoutDrain = 0.0

    @MainActor static func make(_ model: AppModel, day k: Int) -> StepsDay {
        let date = model.dayDate(k)
        guard let raw = model.raw else { return StepsDay(day: k, date: date, hours: [], steps: 0, meters: 0, flights: 0, activeMinutes: 0) }
        var hours: [(Int, Double, Double)] = []
        var fl = 0.0
        var active = 0
        for h in 0..<24 {
            let a = (k * 1440 + h * 60) / 5
            let st = (a..<(a + 12)).reduce(0.0) { $0 + ($1 < raw.steps.count ? raw.steps[$1] : 0) }
            for i in a..<(a + 12) where i < raw.steps.count && raw.steps[i] >= EnergyConfig.walkStepsPerSlot { active += 5 }
            let hi = k * 24 + h
            let m = hi < raw.hourDistance.count ? raw.hourDistance[hi] : 0
            if hi < raw.hourFlights.count { fl += raw.hourFlights[hi] }
            hours.append((h, st, m))
        }
        var d = StepsDay(day: k, date: date, hours: hours.map { (hour: $0.0, steps: $0.1, meters: $0.2) },
                         steps: hours.reduce(0) { $0 + $1.1 }, meters: hours.reduce(0) { $0 + $1.2 }, flights: fl, activeMinutes: active)
        // Если за неделю дистанции нет, берём дневную сумму из истории
        let cal = Calendar.current
        if let hd = model.history?.days.last(where: { cal.isDate($0.date, inSameDayAs: date) }) {
            if d.meters == 0, let v = hd.distance { d.meters = v }
            if d.flights == 0, let v = hd.flights { d.flights = v }
            if d.steps == 0, let v = hd.steps { d.steps = v }
        }
        if let s = model.summary(day: k) {
            for p in s.points where p.kind == .activity {
                let inWo = raw.workouts.contains { p.m >= $0.start && p.m < $0.end + EnergyConfig.postWorkoutMin }
                if inWo { d.workoutMinutes += 5; d.workoutDrain += p.parts.activity }
                else { d.walkMinutes += 5; d.walkDrain += p.parts.activity; d.walkSteps += p.steps }
            }
        }
        return d
    }
}

/// Шаги по часам за выбранный день, касание показывает час
struct StepsHourChart: View {
    var day: StepsDay
    @State private var selected: Int?

    var body: some View {
        let sel = selected.flatMap { s in day.hours.first { $0.hour == s } }
        return Card(title: tr("Шаги по часам", "Steps by hour")) {
            VStack(alignment: .leading, spacing: 1) {
                if let sel {
                    Text(String(format: "%02d:00–%02d:00", sel.hour, (sel.hour + 1) % 24)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Fmt.int(sel.steps)).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.steps)
                        Text(tr("шагов · ", "steps · ") + Fmt.km(sel.meters)).font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Text(tr("ВСЕГО", "TOTAL")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Fmt.int(day.steps)).font(.title2.weight(.semibold)).monospacedDigit()
                        Text(tr("шагов · ", "steps · ") + Fmt.km(day.meters)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text(Fmt.dayLong(day.date)).font(.caption).foregroundStyle(.secondary)
            }
            if day.hours.allSatisfy({ $0.steps == 0 }) {
                Text(tr("За этот день шагов нет.", "No steps this day.")).font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                let start = Calendar.current.startOfDay(for: day.date)
                let hd: (Int) -> Date = { start.addingTimeInterval(Double($0) * 3600) }
                Chart {
                    ForEach(day.hours, id: \.hour) { h in
                        BarMark(x: .value("Час", hd(h.hour), unit: .hour), y: .value("Шаги", h.steps))
                            .foregroundStyle(Palette.steps.opacity(sel == nil || sel?.hour == h.hour ? 1 : 0.35))
                            .cornerRadius(2)
                    }
                }
                .chartXScale(domain: start...start.addingTimeInterval(86400))
                .chartXAxis { DayAxis.marks(start) }
                .chartYAxis {
                    AxisMarks(position: .trailing) { v in
                        AxisGridLine()
                        AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.int(d)) } }
                    }
                }
                .chartXSelection(value: Binding(get: { selected.map(hd) },
                                                set: { selected = $0.map { min(23, max(0, Int($0.timeIntervalSince(start) / 3600))) } }))
                .frame(height: 170)
                .sensoryFeedback(.selection, trigger: selected)
            }
        }
    }
}
