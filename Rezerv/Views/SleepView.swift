import SwiftUI
import Charts

struct SleepView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    DayStrip(compact: true)
                    if let n = model.night(endingOn: model.selectedDay) {
                        score(n)
                        hypnogram(n)
                        stages(n)
                        metrics(n)
                        components(n)
                    } else {
                        Card { Text(tr("Нет записи сна за эту ночь. Сон с этапами пишут Apple Watch, если носить их ночью.", "No sleep recorded for this night. Apple Watch records sleep stages when worn overnight.")).foregroundStyle(.secondary) }
                    }
                    trend()
                    history
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .dayMiniHeader(model.night(endingOn: model.selectedDay).map { Fmt.hm($0.asleep) + tr(" · оценка ", " · score ") + "\($0.score)" })
            .background(Color(.systemGroupedBackground))
            .navigationTitle(tr("Сон", "Sleep"))
            .toolbar { SettingsButton() }
            .refreshable { await model.refresh(force: true) }
    }

    private func score(_ n: Night) -> some View {
        Card {
            HStack(spacing: 20) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 12)
                    Circle().trim(from: 0, to: Double(n.score) / 100)
                        .stroke(Palette.sleep, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(n.score)").font(.system(size: 40, weight: .bold, design: .rounded))
                        Text(tr("из 100", "of 100")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text(n.score >= 85 ? tr("Отличный сон", "Excellent sleep") : n.score >= 70 ? tr("Хороший сон", "Good sleep") : n.score >= 55 ? tr("Средний сон", "Fair sleep") : tr("Слабый сон", "Poor sleep"))
                        .font(.title3.weight(.semibold))
                    Text("\(Fmt.time(model.date(n.fellAsleep)))–\(Fmt.time(model.date(n.wokeUp)))").foregroundStyle(.secondary)
                    Text(tr("Сон ", "Sleep ") + Fmt.hm(n.asleep) + tr(", заряд ", ", charge ") + Fmt.signed(n.charge)).font(.footnote)
                }
            }
        }
    }

    private func hypnogram(_ n: Night) -> some View {
        Hypnogram(night: n, base: model.raw?.base ?? Date())
    }

    private func stages(_ n: Night) -> some View {
        let asleep = max(1, n.asleep)
        return Card(title: tr("Распределение", "Breakdown")) {
            ForEach([SleepStage.deep, .core, .rem, .awake], id: \.self) { st in
                let m = n.stages[st] ?? 0
                HStack {
                    Circle().fill(Palette.stage(st)).frame(width: 10, height: 10)
                    Text(st.title)
                    Spacer()
                    Text(Fmt.hm(m)).monospacedDigit()
                    if st != .awake {
                        Text("\(Int((Double(m) / Double(asleep) * 100).rounded()))%")
                            .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing).monospacedDigit()
                    } else {
                        Text("").frame(width: 44)
                    }
                }
                .font(.subheadline)
            }
        }
    }

    private func metrics(_ n: Night) -> some View {
        Card(title: tr("Показатели ночи", "Night metrics")) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Stat(label: "HRV (SDNN)", value: n.hrvAvg.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("мс", "ms"))
                    Stat(label: tr("Норма HRV", "HRV baseline"), value: "\(Int((model.norms.hrvNight ?? model.profile.hrvBaseline).rounded()))", unit: tr("мс", "ms"))
                }
                GridRow {
                    Stat(label: tr("Пульс средний", "Average HR"), value: "\(Int(n.hrAvg.rounded()))", unit: tr("уд/мин", "bpm"))
                    Stat(label: tr("Пульс минимум", "Lowest HR"), value: n.hrMin.map { "\(Int($0))" } ?? "—", unit: tr("уд/мин", "bpm"))
                }
                GridRow {
                    Stat(label: tr("Дыхание", "Breathing"), value: n.resp.map { Fmt.one($0) } ?? "—", unit: tr("вд/мин", "br/min"))
                    Stat(label: tr("Пробуждения", "Awakenings"), value: "\(n.awakenings)")
                }
                GridRow {
                    Stat(label: tr("Эффективность", "Efficiency"), value: "\(Int((n.efficiency * 100).rounded()))", unit: "%")
                    Stat(label: tr("Засыпание", "Latency"), value: "\(n.window.latency)", unit: tr("мин", "min"))
                }
            }
        }
    }

    private func components(_ n: Night) -> some View {
        Card(title: tr("Из чего сложилась оценка", "Score breakdown")) {
            ForEach(n.scoreParts) { c in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(c.name).font(.subheadline)
                        Spacer()
                        Text("\(c.pts) / \(c.max)").font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    ProgressView(value: Double(c.pts), total: Double(c.max)).tint(Palette.sleep)
                    Text(c.note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func trend() -> some View {
        WeekStagesCard(items: (1...7).compactMap { k in model.night(endingOn: k).map { (model.dayDate(k), $0) } })
    }

    @ViewBuilder private var history: some View {
        if let rep = model.report {
            PeriodChartCard(title: tr("Длительность сна", "Time asleep"),
                            note: tr("Пунктир — цель 8 часов.", "Dashed line is the 8-hour goal."),
                            chart: PeriodChart(unit: tr("ч", "h"), color: Palette.sleep, digits: 1, style: .bar,
                                               initial: .month, daily: rep.sleep.points, goal: 8))
        }
        if let days = model.history?.days {
            let pts = days.compactMap { d -> SeriesPoint? in
                guard let a = d.sleepOnset, let b = d.sleepWake else { return nil }
                return SeriesPoint(date: d.date, value: b, low: a)
            }
            PeriodChartCard(title: tr("Режим сна", "Sleep schedule"),
                            note: tr("Столбик — от засыпания до пробуждения. Чем ровнее столбики, тем лучше: стабильный режим важнее одной длинной ночи.",
                                     "Each bar runs from falling asleep to waking up. The more even the bars, the better: a steady schedule matters more than one long night."),
                            chart: PeriodChart(unit: "", color: Palette.core, style: .range, initial: .week, daily: pts,
                                               reversedY: true, yStride: 120, format: clockFromSixPM))
        }
    }
}

/// Минуты от 18:00 предыдущего дня → «23:40»
func clockFromSixPM(_ m: Double) -> String {
    let t = ((Int(m.rounded()) + 18 * 60) % 1440 + 1440) % 1440
    return String(format: "%d:%02d", t / 60, t % 60)
}

/// Стадии сна одной ночи — сплошные полосы по строкам, как в «Здоровье» на iPhone
struct Hypnogram: View {
    var night: Night
    var base: Date
    @State private var selected: Date?

    struct Run: Identifiable {
        var a: Int
        var b: Int
        var stage: SleepStage
        var id: Int { a }
    }

    private func d(_ m: Int) -> Date { base.addingTimeInterval(TimeInterval(m * 60)) }

    static func row(_ s: SleepStage) -> Double {
        switch s {
        case .awake: return 3
        case .rem: return 2
        case .core: return 1
        case .deep: return 0
        }
    }

    static func short(_ r: Int) -> String {
        switch r {
        case 3: return tr("Бодр.", "Awake")
        case 2: return "REM"
        case 1: return tr("Основ.", "Core")
        default: return tr("Глуб.", "Deep")
        }
    }

    private var runs: [Run] {
        var out: [Run] = []
        for s in night.segments.sorted(by: { $0.m < $1.m }) {
            if var l = out.last, l.stage == s.stage, s.m <= l.b {
                l.b = max(l.b, s.m + 5)
                out[out.count - 1] = l
            } else {
                out.append(Run(a: s.m, b: s.m + 5, stage: s.stage))
            }
        }
        return out
    }

    var body: some View {
        let rs = runs
        var links: [(t: Int, y0: Double, y1: Double)] = []
        for i in rs.indices.dropFirst() where rs[i].a <= rs[i - 1].b {
            links.append((t: rs[i].a, y0: Hypnogram.row(rs[i - 1].stage), y1: Hypnogram.row(rs[i].stage)))
        }
        let sel: Run? = selected.flatMap { s in
            let m = Int(s.timeIntervalSince(base) / 60)
            return rs.first { m >= $0.a && m < $0.b }
        }
        return Card(title: tr("Стадии сна", "Sleep stages")) {
            VStack(alignment: .leading, spacing: 1) {
                if let sel {
                    Text(sel.stage.title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(Palette.stage(sel.stage))
                    Text(Fmt.hm(sel.b - sel.a)).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(Fmt.time(d(sel.a)) + "–" + Fmt.time(d(sel.b))).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(tr("ВО СНЕ", "ASLEEP")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(Fmt.hm(night.asleep)).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(Fmt.time(d(night.fellAsleep)) + "–" + Fmt.time(d(night.wokeUp)) + tr(" · нажмите на график", " · touch the chart"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Chart {
                ForEach(links, id: \.t) { l in
                    RuleMark(x: .value("t", d(l.t)), yStart: .value("a", l.y0), yEnd: .value("b", l.y1))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(Color.secondary.opacity(sel == nil ? 0.45 : 0.2))
                }
                ForEach(rs) { r in
                    let y = Hypnogram.row(r.stage)
                    RectangleMark(xStart: .value("с", d(r.a)), xEnd: .value("по", d(r.b)),
                                  yStart: .value("н", y - 0.36), yEnd: .value("в", y + 0.36))
                        .foregroundStyle(Palette.stage(r.stage).opacity(sel == nil || sel?.id == r.id ? 1 : 0.35))
                        .cornerRadius(4)
                }
                if let sel {
                    RuleMark(x: .value("Выбор", d((sel.a + sel.b) / 2))).foregroundStyle(Color.secondary.opacity(0.35))
                }
            }
            .chartYScale(domain: -0.6...3.6)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0.0, 1.0, 2.0, 3.0]) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let y = v.as(Double.self) { Text(Hypnogram.short(Int(y))) }
                    }
                }
            }
            .chartXScale(domain: d(night.start)...d(max(night.end, night.start + 60)))
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 2)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) }
            }
            .chartXSelection(value: $selected)
            .sensoryFeedback(.selection, trigger: sel?.id)
            .environment(\.locale, Fmt.loc)
            .frame(height: 190)
            HStack(spacing: 12) {
                ForEach([SleepStage.awake, .rem, .core, .deep], id: \.self) { st in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Circle().fill(Palette.stage(st)).frame(width: 8, height: 8)
                            Text(Hypnogram.short(Int(Hypnogram.row(st)))).font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(Fmt.hm(night.stages[st] ?? 0)).font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Стадии сна по ночам недели — столбики со слоями, как в «Здоровье»
struct WeekStagesCard: View {
    var items: [(Date, Night)]
    @State private var selected: Date?

    var body: some View {
        let order: [SleepStage] = [.deep, .core, .rem, .awake]
        let sel = selected.flatMap { s in items.min { abs($0.0.addingTimeInterval(43200).timeIntervalSince(s)) < abs($1.0.addingTimeInterval(43200).timeIntervalSince(s)) } }
        var rows: [(id: String, date: Date, stage: SleepStage, h: Double)] = []
        for it in items {
            for st in order {
                rows.append((id: "\(it.0.timeIntervalSince1970)-\(st.rawValue)", date: it.0, stage: st, h: Double(it.1.stages[st] ?? 0) / 60))
            }
        }
        let avg = items.isEmpty ? 0 : items.map { Double($0.1.asleep) }.reduce(0, +) / Double(items.count)
        return Card(title: tr("Сон за неделю", "Sleep this week")) {
            VStack(alignment: .leading, spacing: 1) {
                if let sel {
                    Text(sel.0.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Fmt.loc)).uppercased())
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(Fmt.hm(sel.1.asleep)).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(order.filter { $0 != .awake }.map { $0.title + " " + Fmt.hm(sel.1.stages[$0] ?? 0) }.joined(separator: " · ")
                         + tr(" · оценка ", " · score ") + "\(sel.1.score)")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(tr("В СРЕДНЕМ ЗА НОЧЬ", "NIGHTLY AVERAGE")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(Fmt.hm(Int(avg.rounded()))).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(tr("Нажмите на столбик, чтобы увидеть ночь", "Touch a bar to see the night")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Chart {
                ForEach(rows, id: \.id) { r in
                    BarMark(x: .value("День", r.date, unit: .day), y: .value("Часы", r.h))
                        .foregroundStyle(Palette.stage(r.stage).opacity(sel == nil || sel?.0 == r.date ? 1 : 0.35))
                }
                RuleMark(y: .value("Цель", 8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { v in
                    AxisValueLabel(centered: true) {
                        if let d = v.as(Date.self) { Text(Fmt.dayShort(d)) }
                    }
                }
            }
            .chartXSelection(value: $selected)
            .sensoryFeedback(.selection, trigger: sel?.0)
            .frame(height: 170)
        }
    }
}
