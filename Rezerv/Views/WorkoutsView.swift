import SwiftUI
import Charts

struct WorkoutsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
            List {
                Section(tr("Эта неделя", "This week")) {
                    if model.workouts.isEmpty {
                        Text(tr("Тренировок за неделю нет", "No workouts this week")).foregroundStyle(.secondary)
                    }
                    ForEach(model.workouts, id: \.0.id) { item in
                        NavigationLink { WorkoutDetail(workout: item.0, a: item.1) } label: { WorkoutRow(w: item.0, a: item.1) }
                    }
                }
                let weekIds = Set(model.workouts.map(\.0.id))
                let older = model.runs.filter { !weekIds.contains($0.workout.id) }
                if !older.isEmpty {
                    Section(tr("Пробежки за 90 дней", "Runs, last 90 days")) {
                        ForEach(older) { r in
                            NavigationLink { WorkoutDetail(workout: r.workout, a: r.analysis) } label: { WorkoutRow(w: r.workout, a: r.analysis) }
                        }
                    }
                }
            }
            .navigationTitle(tr("Тренировки", "Workouts"))
            .toolbar { SettingsButton() }
            .refreshable { await model.refresh() }
    }
}

struct WorkoutRow: View {
    var w: WorkoutRecord
    var a: WorkoutAnalysis

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: w.symbol).foregroundStyle(.white).frame(width: 38, height: 38)
                .background(Circle().fill(Palette.activity))
            VStack(alignment: .leading, spacing: 2) {
                Text(w.type).font(.headline)
                Text(w.startDate.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute().locale(Fmt.loc)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if a.dist > 300 { Text("\(Fmt.one(a.dist / 1000)) " + tr("км", "km")).font(.subheadline.weight(.semibold)) }
                Text(Fmt.hm(a.dur)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct WorkoutDetail: View {
    @EnvironmentObject var model: AppModel
    var workout: WorkoutRecord
    var a: WorkoutAnalysis
    @State private var picked: Set<Double> = []
    @State private var hrSel: Int?
    @State private var paceSel: Int?

    /// Выбранные отрезки, по порядку
    private var chosen: [Split] { a.splits.filter { picked.contains($0.km) } }
    /// Диапазон минут, на котором показываем графики
    private var window: ClosedRange<Int> {
        let last = max(1, a.stream.count - 1)
        guard let f = chosen.first, let l = chosen.last else { return 0...last }
        return max(0, f.from)...min(last, max(f.from + 1, l.to))
    }
    private func inPicked(_ t: Int) -> Bool { chosen.isEmpty || chosen.contains { t >= $0.from && t < $0.to } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(workout.startDate.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute().locale(Fmt.loc)))
                            .font(.caption).foregroundStyle(.secondary)
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                            GridRow {
                                Stat(label: tr("Время", "Time"), value: Fmt.clock(Double(a.dur)))
                                if a.dist > 300 { Stat(label: tr("Дистанция", "Distance"), value: Fmt.one(a.dist / 1000), unit: tr("км", "km")) }
                                else { Stat(label: tr("Калории", "Calories"), value: "\(Int(a.kcal.rounded()))", unit: tr("ккал", "kcal")) }
                            }
                            GridRow {
                                if let p = a.pace { Stat(label: tr("Темп", "Pace"), value: Fmt.pace(p), unit: tr("/км", "/km")) }
                                else if let v = a.speedKmh { Stat(label: tr("Скорость", "Speed"), value: Fmt.one(v), unit: tr("км/ч", "km/h")) }
                                else { Stat(label: tr("Нагрузка (TRIMP)", "Load (TRIMP)"), value: "\(Int(a.trimp.rounded()))") }
                                Stat(label: tr("Пульс ср./макс.", "HR avg/max"), value: "\(a.avgHR) / \(a.maxHR)", color: Palette.heart)
                            }
                            GridRow {
                                Stat(label: tr("Эффект", "Effect"), value: a.effect)
                                Stat(label: tr("Восстановление 1 мин", "1-min HR recovery"), value: a.recovery1.map { "−\(Int($0.rounded()))" } ?? "—", unit: tr("уд", "bpm"))
                            }
                            if a.run || a.dist > 300 {
                                GridRow {
                                    Stat(label: tr("Каденс", "Cadence"), value: a.cadence > 0 ? "\(a.cadence)" : "—", unit: tr("шаг/мин", "spm"))
                                    Stat(label: tr("Калории", "Calories"), value: "\(Int(a.kcal.rounded()))", unit: tr("ккал", "kcal"))
                                }
                            }
                        }
                    }
                }
                if !chosen.isEmpty { pickedSummary }
                hrChart
                if a.run { paceChart; splits }
                zones
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(workout.type)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func clock(_ t: Int) -> String { String(format: "%d:%02d", t / 60, t % 60) }

    /// Сводка по выбранным отрезкам
    private var pickedSummary: some View {
        let mins = chosen.reduce(0) { $0 + ($1.to - $1.from) }
        let meters = chosen.reduce(0.0) { $0 + $1.meters }
        let pts = a.stream.filter { inPicked($0.t) }
        let hr = pts.compactMap(\.hr)
        let cad = pts.map(\.cadence).filter { $0 > 0 }
        let gain = chosen.compactMap(\.elevGain)
        let flat = chosen.compactMap { s in s.gap.map { s.meters * s.sec / $0 } }.reduce(0, +)
        let names = chosen.map { $0.partial ? Fmt.one($0.km) : "\(Int($0.km))" }.joined(separator: ", ")
        return Card(title: tr("Выбрано отрезков: \(chosen.count)", "Splits selected: \(chosen.count)"), subtitle: tr("Км ", "Km ") + names) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Stat(label: tr("Время", "Time"), value: Fmt.clock(Double(mins)))
                    Stat(label: tr("Дистанция", "Distance"), value: Fmt.two(meters / 1000), unit: tr("км", "km"))
                    Stat(label: tr("Темп", "Pace"), value: meters > 0 ? Fmt.pace(Double(mins) * 60 * 1000 / meters) : "—", unit: tr("/км", "/km"))
                }
                GridRow {
                    Stat(label: tr("Пульс", "HR"), value: hr.isEmpty ? "—" : "\(Int(mean(hr).rounded()))", unit: tr("уд/мин", "bpm"), color: Palette.heart)
                    Stat(label: tr("Т/у", "GAP"), value: flat > 0 ? Fmt.pace(Double(mins) * 60 * 1000 / flat) : "—", unit: tr("/км", "/km"))
                    Stat(label: tr("Каденс", "Cadence"), value: cad.isEmpty ? "—" : "\(Int(mean(cad).rounded()))")
                }
            }
            HStack {
                Text(gain.isEmpty ? "" : tr("Набор высоты: +\(gain.reduce(0, +)) м", "Elevation gain: +\(gain.reduce(0, +)) m"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Сбросить", "Clear")) { withAnimation { picked = [] } }.font(.subheadline)
            }
        }
    }

    /// Полосы выбранных отрезков на графиках
    @ChartContentBuilder private var bands: some ChartContent {
        ForEach(chosen) { s in
            RectangleMark(xStart: .value("с", s.from), xEnd: .value("по", s.to))
                .foregroundStyle(Palette.accent.opacity(0.10))
        }
    }

    private func header(_ value: String, _ unit: String, _ t: Int?, _ color: Color, hint: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let t {
                Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
                Text(unit).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(tr("минута ", "minute ") + clock(t) + distanceAt(t)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func distanceAt(_ t: Int) -> String {
        guard a.dist > 300, t < a.stream.count else { return "" }
        return " · " + Fmt.two(a.stream[t].distance / 1000) + tr(" км", " km")
    }

    private var hint: String {
        chosen.isEmpty ? tr("Нажмите и ведите пальцем по графику. Нажмите на отрезки ниже, чтобы выделить их.", "Touch and drag on the chart. Tap splits below to highlight them.")
                       : tr("Показаны выбранные отрезки", "Showing the selected splits")
    }

    private var hrChart: some View {
        let w = window
        let pts = a.stream.filter { $0.hr != nil && w.contains($0.t) }
        let sel = hrSel.flatMap { s in pts.min { abs($0.t - s) < abs($1.t - s) } }
        let hrs = pts.compactMap(\.hr)
        let lo = (hrs.min() ?? 60) - 5, hi = (hrs.max() ?? 180) + 5
        return Card(title: tr("Пульс", "Heart rate")) {
            header(sel?.hr.map { "\(Int($0))" } ?? "", tr("уд/мин", "bpm"), sel?.t, Palette.heart, hint: hint)
            Chart {
                bands
                ForEach(pts, id: \.t) { p in
                    LineMark(x: .value("Мин", p.t), y: .value("Пульс", p.hr ?? 0))
                        .foregroundStyle(Palette.heart.opacity(inPicked(p.t) ? 1 : 0.3))
                        .interpolationMethod(.monotone)
                }
                ForEach(0..<5, id: \.self) { i in
                    let v = hrZones[i].lo * model.profile.maxHR
                    if v > lo && v < hi {
                        RuleMark(y: .value("Зона", v))
                            .foregroundStyle(Palette.zones[i].opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
                    }
                }
                if let sel, let h = sel.hr {
                    RuleMark(x: .value("Выбор", sel.t)).foregroundStyle(Color.secondary.opacity(0.4))
                    PointMark(x: .value("Мин", sel.t), y: .value("Пульс", h)).foregroundStyle(Palette.heart).symbolSize(60)
                }
            }
            .chartXScale(domain: w.lowerBound...w.upperBound)
            .chartYScale(domain: lo...hi)
            .chartXSelection(value: $hrSel)
            .chartXAxisLabel(position: .bottom) { Text(tr("минуты", "minutes")) }
            .frame(height: 190)
        }
    }

    private var paceChart: some View {
        let w = window
        let pts = a.stream.indices.compactMap { i -> (Int, Double)? in
            guard w.contains(a.stream[i].t) else { return nil }
            let lo = max(0, i - 1), hi = min(a.stream.count - 1, i + 1)
            let sp = mean(a.stream[lo...hi].map(\.speed))
            return sp > 1.2 ? (a.stream[i].t, 1000 / sp / 60) : nil
        }
        let sel = paceSel.flatMap { s in pts.min { abs($0.0 - s) < abs($1.0 - s) } }
        return Card(title: tr("Темп", "Pace"), subtitle: tr("мин/км, ниже — быстрее", "min/km, lower is faster")) {
            header(sel.map { Fmt.pace($0.1 * 60) } ?? "", tr("/км", "/km"), sel?.0, Palette.accent, hint: hint)
            Chart {
                bands
                ForEach(pts, id: \.0) { p in
                    LineMark(x: .value("Мин", p.0), y: .value("Темп", p.1))
                        .foregroundStyle(Palette.accent.opacity(inPicked(p.0) ? 1 : 0.3))
                        .interpolationMethod(.monotone)
                }
                if let sel {
                    RuleMark(x: .value("Выбор", sel.0)).foregroundStyle(Color.secondary.opacity(0.4))
                    PointMark(x: .value("Мин", sel.0), y: .value("Темп", sel.1)).foregroundStyle(Palette.accent).symbolSize(60)
                }
            }
            .chartXScale(domain: w.lowerBound...w.upperBound)
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .chartYAxis {
                AxisMarks { v in
                    AxisGridLine()
                    AxisValueLabel { if let m = v.as(Double.self) { Text(Fmt.pace(m * 60)) } }
                }
            }
            .chartXSelection(value: $paceSel)
            .frame(height: 170)
        }
    }

    private func row(_ c: String...) -> some View {
        HStack(spacing: 4) {
            Text(c[0]).frame(width: 34, alignment: .leading)
            ForEach(1..<c.count, id: \.self) { i in Text(c[i]).frame(maxWidth: .infinity, alignment: .trailing) }
        }
        .padding(.horizontal, 6)
    }

    private var splits: some View {
        let best = a.splits.filter { !$0.partial }.map(\.sec).min() ?? 0
        let hasEle = a.splits.contains { $0.elevGain != nil }
        return Card(title: tr("Отрезки по километрам", "Kilometer splits"),
                    subtitle: tr("Нажмите на отрезки, чтобы выделить их на графиках", "Tap splits to highlight them on the charts")) {
            VStack(spacing: 0) {
                row(tr("Км", "Km"), tr("Темп", "Pace"), tr("Т/у", "GAP"), tr("Пульс", "HR"), tr("Каденс", "Cad."), tr("Подъём", "Gain"))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                ForEach(a.splits) { s in
                    let on = picked.contains(s.km)
                    HStack(spacing: 4) {
                        Text(s.partial ? Fmt.one(s.km) : "\(Int(s.km))").frame(width: 34, alignment: .leading)
                        Text(Fmt.pace(s.sec)).fontWeight(s.sec == best ? .bold : .regular).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(s.gap.map { Fmt.pace($0) } ?? "—").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(s.hr > 0 ? "\(s.hr)" : "—").foregroundStyle(Palette.heart).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(s.cadence > 0 ? "\(s.cadence)" : "—").frame(maxWidth: .infinity, alignment: .trailing)
                        Text(s.elevGain.map { "+\($0)" } ?? "—").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.subheadline).monospacedDigit()
                    .padding(.vertical, 7).padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(on ? Palette.accent.opacity(0.15) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if on { picked.remove(s.km) } else { picked.insert(s.km) }
                            hrSel = nil; paceSel = nil
                        }
                    }
                }
            }
            Text((hasEle ? "" : tr("Нет высоты по маршруту, поэтому Т/у равен темпу. ", "No route altitude, so GAP equals pace. "))
                 + tr("Т/у — темп с учётом уклона: каким был бы темп на ровном месте при тех же усилиях (модель Минетти). Подъём — набор высоты на отрезке по данным часов.",
                      "GAP is grade-adjusted pace: your pace on flat ground for the same effort (Minetti model). Gain is the climb within the split from the watch."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var zones: some View {
        let total = max(1, a.zones.reduce(0, +))
        return Card(title: tr("Пульсовые зоны", "Heart rate zones")) {
            ForEach(0..<5, id: \.self) { i in
                HStack {
                    Text(hrZones[i].name).font(.subheadline).frame(width: 64, alignment: .leading)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 4).fill(Palette.zones[i])
                            .frame(width: max(2, g.size.width * CGFloat(a.zones[i]) / CGFloat(total)))
                    }
                    .frame(height: 14)
                    Text(Fmt.hm(a.zones[i])).font(.caption).monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            }
        }
    }
}
