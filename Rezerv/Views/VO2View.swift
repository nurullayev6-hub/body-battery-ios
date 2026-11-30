import SwiftUI
import Charts

struct VO2View: View {
    @EnvironmentObject var model: AppModel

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
            .refreshable { await model.refresh() }
    }

    private var appleLatest: Double? { model.raw?.vo2Apple.last?.value }

    private var current: some View {
        Card {
            if let v = model.currentVO2 {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Fmt.one(v)).font(.system(size: 56, weight: .bold, design: .rounded))
                        Text(tr("мл/кг/мин", "ml/kg/min")).foregroundStyle(.secondary)
                    }
                    Text(tr("Уровень: ", "Level: ") + VO2Engine.category(v, age: model.profile.age)).font(.headline).foregroundStyle(Palette.accent)
                    HStack {
                        Stat(label: tr("Кардиофитнес Apple", "Apple Cardio Fitness"), value: appleLatest.map { Fmt.one($0) } ?? "—")
                        Stat(label: tr("Пробежек в расчёте", "Runs used"), value: "\(model.runs.filter { $0.estimate.value != nil && model.endMinute - $0.workout.start <= 30 * 1440 }.count)")
                    }
                    Text(tr("Оценка по связи пульса и скорости на ровных участках пробежек за 30 дней. Свежие пробежки весят больше.", "Estimated from heart rate vs speed on steady parts of runs over 30 days. Recent runs weigh more."))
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
        return Card(title: tr("Динамика за 90 дней", "90-day trend")) {
            Chart {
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
            .frame(height: 190)
        }
    }

    private var races: some View {
        Card(title: tr("Прогноз на дистанциях", "Race predictions"),
             subtitle: tr("VO2max — по формулам Дэниелса. Ригель — от лучшей пробежки за 90 дней.", "VO2max uses Daniels' formulas. Riegel scales your best run of the last 90 days.")) {
            if let rep = model.report, rep.races.contains(where: { $0.daniels != nil || $0.riegel != nil }) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading)
                        Text("VO2max").gridColumnAlignment(.trailing)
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
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }

    private func bestLine(_ b: BestEffort) -> String {
        let km: String = Fmt.one(b.meters / 1000)
        let head: String = tr("Лучшая пробежка: ", "Best run: ") + Fmt.date(b.date)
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
                        Text("\(Fmt.one(r.analysis.dist / 1000)) " + tr("км", "km") + ", " + Fmt.hm(r.analysis.dur))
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
            2. Кислородная стоимость бега по скорости — уравнение Дэниелса–Гилберта.
            3. VO2max = (VO2 − 3,5) / доля резерва пульса + 3,5, медиана по минутам; при хорошей линейной связи добавляем экстраполяцию до макс. пульса.
            4. Итог — взвешенное среднее за 30 дней.
            Прогноз Ригеля: T2 = T1 × (D2 / D1)^1,06 от пробежки с лучшим VDOT за 90 дней.
            Это оценка, а не лабораторный тест. Ошибка обычно 3–5 единиц.
            """, """
            1. We take minutes after a 10-minute warm-up where speed is steady (variation < 6%) and heart rate is 55–95% of reserve.
            2. Oxygen cost of running at that speed comes from the Daniels–Gilbert equation.
            3. VO2max = (VO2 − 3.5) / heart rate reserve fraction + 3.5, median over minutes; with a good linear fit we blend in an extrapolation to max HR.
            4. The result is a weighted 30-day average.
            Riegel prediction: T2 = T1 × (D2 / D1)^1.06 from the run with the best VDOT in 90 days.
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
