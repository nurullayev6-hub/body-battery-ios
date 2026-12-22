import SwiftUI
import Charts

struct VO2View: View {
    @EnvironmentObject var model: AppModel
    @State private var vo2Sel: Date?

    var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    current
                    trend
                    races
                    efficiency
                    runsList
                    method
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(tr("Прогресс", "Progress"))
            .toolbar { SettingsButton() }
            .refreshable { await model.refresh(force: true) }
    }

    private var appleLatest: Double? { model.raw?.vo2Apple.last?.value }

    private var current: some View {
        Card {
            if let v = model.displayVO2 {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Fmt.one(v)).font(.system(size: 56, weight: .bold, design: .rounded))
                        Text(tr("мл/кг/мин", "ml/kg/min")).foregroundStyle(.secondary)
                    }
                    Text(tr("Уровень: ", "Level: ") + VO2Engine.category(v, age: model.profile.age)).font(.headline).foregroundStyle(Palette.accent)
                    HStack {
                        Stat(label: tr("Кардиофитнес Apple", "Apple Cardio Fitness"), value: model.appleVO2.map { Fmt.one($0) } ?? "—")
                        Stat(label: tr("Оценка по пробежкам", "Estimate from runs"), value: model.currentVO2.map { Fmt.one($0) } ?? "—")
                        Stat(label: tr("Беговой VDOT", "Running VDOT"), value: model.report?.best.map { Fmt.one($0.vdot) } ?? "—")
                    }
                    Text(tr("Главное число — кардиофитнес Apple Watch (если есть за 60 дней). Оценка по пробежкам — по связи пульса и скорости на ровных участках за 30 дней. VDOT — по лучшему результату за 90 дней, по нему считаются прогнозы на дистанциях.",
                            "The main number is Apple Watch Cardio Fitness (if measured in the last 60 days). The run estimate uses heart rate vs speed on steady parts of runs over 30 days. VDOT comes from your best result in 90 days and drives the race predictions."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Нужна хотя бы одна пробежка на улице от 15 минут с Apple Watch за последние 30 дней.", "Needs at least one outdoor run of 15+ minutes with Apple Watch in the last 30 days."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var trend: some View {
        let est = model.runs.compactMap { r in r.estimate.value.map { (r.workout.startDate, $0) } }
        let apple = (model.raw?.vo2Apple ?? []).map { (model.date($0.t), $0.value) }
        let perRun = tr("По пробежке", "Per run")
        let all: [(Date, Double, String)] = est.map { ($0.0, $0.1, perRun) } + apple.map { ($0.0, $0.1, "Apple") }
        let sel = vo2Sel.flatMap { s in all.min { abs($0.0.timeIntervalSince(s)) < abs($1.0.timeIntervalSince(s)) } }
        return Card(title: tr("Динамика за 90 дней", "90-day trend")) {
            if let sel {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.one(sel.1)).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(tr("мл/кг/мин", "ml/kg/min")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(Fmt.date(sel.0) + " · " + sel.2).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Нажмите на точку, чтобы увидеть дату и значение", "Touch a point to see its date and value")).font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                if let sel {
                    RuleMark(x: .value("Выбор", sel.0)).foregroundStyle(Color.secondary.opacity(0.4))
                }
                ForEach(est, id: \.0) { p in
                    PointMark(x: .value("Дата", p.0), y: .value("VO2max", p.1))
                        .foregroundStyle(by: .value("Источник", perRun))
                }
                ForEach(apple, id: \.0) { p in
                    LineMark(x: .value("Дата", p.0), y: .value("VO2max", p.1))
                        .foregroundStyle(by: .value("Источник", "Apple"))
                        .interpolationMethod(.monotone)
                }
            }
            .chartForegroundStyleScale([perRun: Palette.accent, "Apple": Color.gray])
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXSelection(value: $vo2Sel)
            .frame(height: 190)
        }
    }

    private var races: some View {
        Card(title: tr("Прогноз на дистанциях", "Race predictions"),
             subtitle: tr("Оба прогноза — от лучшего результата за 90 дней: эквивалент Дэниелса по VDOT и формула Ригеля.", "Both use your best result in 90 days: Daniels' VDOT equivalent and Riegel's formula.")) {
            if let rep = model.report, rep.races.contains(where: { $0.daniels != nil || $0.riegel != nil }) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading)
                        Text(tr("Дэниелс", "Daniels")).gridColumnAlignment(.trailing)
                        Text(tr("Ригель", "Riegel")).gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(rep.races) { r in
                        GridRow {
                            Text(r.name)
                            cell(r.daniels, r.meters)
                            cell(r.riegel, r.meters)
                        }
                    }
                }
                if let b = rep.best {
                    Text(bestLine(b)).font(.caption).foregroundStyle(.secondary)
                }
                if let m = rep.marathon {
                    Text(tr("Марафон обе формулы обещают слишком быстрым, честнее ждать ", "Both formulas are too optimistic for the marathon, a fair range is ") + hoursMinutes(m.lowerBound) + "–" + hoursMinutes(m.upperBound) + ".")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }

    private func hoursMinutes(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    private func bestLine(_ b: BestEffort) -> String {
        let km: String = Fmt.one(b.meters / 1000)
        let head: String = (b.segment ? tr("Лучший отрезок: ", "Best segment: ") : tr("Лучшая пробежка: ", "Best run: ")) + Fmt.date(b.date)
        let body: String = ", " + km + tr(" км за ", " km in ") + Fmt.clock(b.minutes)
        return head + body + ", VDOT " + Fmt.one(b.vdot)
    }

    private func driftLine(_ d: Double) -> String {
        let verdict: String = d < 5 ? tr("Меньше 5% — хорошая аэробная база.", "Under 5% means a solid aerobic base.")
            : tr("Больше 5% — аэробной базе нужен объём в зоне 2.", "Over 5% means the aerobic base needs more zone 2 volume.")
        return tr("Дрейф пульса (Pa:Hr) за последние пробежки: ", "Cardiac drift (Pa:Hr), recent runs: ") + Fmt.one(d) + "%. " + verdict
    }

    private func cell(_ t: Double?, _ meters: Double) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(t.map { Fmt.clock($0) } ?? "—").font(.headline).monospacedDigit()
            if let t { Text(Fmt.pace(t * 60 / (meters / 1000)) + tr("/км", "/km")).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var efficiency: some View {
        let pts = model.report?.efficiency ?? []
        return Card(title: tr("Аэробная эффективность", "Aerobic efficiency"),
                    subtitle: tr("Метров в минуту на удар пульса. Рост — значит, на том же пульсе вы бежите быстрее.",
                                 "Meters per minute per heartbeat. Rising means you run faster at the same heart rate.")) {
            if pts.count >= 2 {
                Chart {
                    ForEach(pts) { p in
                        PointMark(x: .value("Дата", p.date), y: .value("EF", p.ef)).foregroundStyle(Palette.accent)
                    }
                    if let f = linearFit(pts.map { ($0.date.timeIntervalSince1970, $0.ef) }) {
                        LineMark(x: .value("Дата", pts.first!.date), y: .value("EF", f.0 + f.1 * pts.first!.date.timeIntervalSince1970), series: .value("t", "fit"))
                            .foregroundStyle(.secondary)
                        LineMark(x: .value("Дата", pts.last!.date), y: .value("EF", f.0 + f.1 * pts.last!.date.timeIntervalSince1970), series: .value("t", "fit"))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 170)
                let dec = pts.suffix(5).compactMap(\.decoupling)
                if !dec.isEmpty {
                    Text(driftLine(mean(dec))).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Нужно хотя бы 2 пробежки с пульсом и дистанцией.", "Needs at least 2 runs with heart rate and distance.")).foregroundStyle(.secondary)
            }
        }
    }

    private var runsList: some View {
        Card(title: tr("Оценка по каждой пробежке", "Estimate per run")) {
            ForEach(model.runs.prefix(15)) { r in
                HStack {
                    VStack(alignment: .leading) {
                        Text(r.workout.startDate.formatted(.dateTime.day().month().locale(Fmt.loc)))
                            .font(.subheadline)
                        Text("\(Fmt.two(r.analysis.dist / 1000)) " + tr("км", "km") + ", " + Fmt.hm(r.analysis.dur))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let v = r.estimate.value {
                        VStack(alignment: .trailing) {
                            Text(Fmt.one(v)).font(.headline).monospacedDigit()
                            Text("\(r.estimate.valid) " + tr("уст. мин", "steady min")).font(.caption2).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(r.estimate.reason ?? tr("нет оценки", "no estimate")).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }
    }

    private var method: some View {
        Card(title: tr("Как считается", "How it works")) {
            Text(tr("""
            1. Берём минуты пробежки после 10-минутной разминки, где скорость ровная (разброс < 6%) и пульс 55–95% резерва.
            2. Кислородная стоимость бега: 0,2 × скорость в метрах в минуту + 3,5 (формула ACSM), с поправкой на уклон.
            3. VO2max = (VO2 − 3,5) / доля резерва пульса + 3,5, медиана по минутам; при хорошей линейной связи добавляем экстраполяцию до макс. пульса.
            4. Итог — взвешенное среднее за 30 дней.
            5. Оценки вне 20–80 считаются ошибкой данных и отбрасываются. Дистанция берётся только от одного источника (часов), иначе iPhone и часы удваивают скорость.
            Прогнозы: VDOT лучшей пробежки или лучшего отрезка 5 и 10 км внутри пробежек за 90 дней → эквивалентное время по таблицам Дэниелса; Ригель: T2 = T1 × (D2 / D1)^1,06. Полумарафон и марафон считаются по пробежке от 15 км, если она была.
            Это оценка, а не лабораторный тест. Ошибка обычно 3–5 единиц.
            """, """
            1. We take minutes after a 10-minute warm-up where speed is steady (variation < 6%) and heart rate is 55–95% of reserve.
            2. Oxygen cost of running: 0.2 × speed in meters per minute + 3.5 (ACSM), adjusted for grade.
            3. VO2max = (VO2 − 3.5) / heart rate reserve fraction + 3.5, median over minutes; with a good linear fit we blend in an extrapolation to max HR.
            4. The result is a weighted 30-day average.
            5. Estimates outside 20–80 are treated as data errors and skipped. Distance comes from one source only (the watch), otherwise iPhone plus watch doubles the speed.
            Predictions: VDOT of your best run, or best 5 and 10 km segment inside a run, in 90 days → Daniels' equivalent time; Riegel: T2 = T1 × (D2 / D1)^1.06. Half and full marathon use a run of 15 km or longer when there is one.
            This is an estimate, not a lab test. Typical error is 3–5 points.
            """))
            .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Линейная регрессия: (свободный член, наклон)
func linearFit(_ p: [(Double, Double)]) -> (Double, Double)? {
    guard p.count >= 2 else { return nil }
    let mx = mean(p.map(\.0)), my = mean(p.map(\.1))
    let sxx = p.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
    guard sxx > 0 else { return nil }
    let b = p.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / sxx
    return (my - b * mx, b)
}
