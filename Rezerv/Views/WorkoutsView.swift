import SwiftUI
import Charts
import MapKit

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
    @State private var eleSel: Int?
    @State private var bigMap = false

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
                                Stat(label: tr("Время", "Time"), value: Fmt.clock(a.seconds / 60))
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
                if a.route.count > 1 { routeMap }
                if !chosen.isEmpty { pickedSummary }
                hrChart
                if a.stream.contains(where: { $0.ele != nil }) { elevationChart }
                if a.run { paceChart; splits }
                zones
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(workout.type)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $bigMap) {
            NavigationStack {
                RouteMap(route: a.route, highlight: highlightSegments, marker: markerCoord, interactive: true)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(tr("Маршрут", "Route"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button(tr("Готово", "Done")) { bigMap = false } }
            }
        }
    }

    // MARK: Карта

    /// Минута, выбранная пальцем на любом из графиков
    private var touchedMinute: Int? { hrSel ?? paceSel ?? eleSel }

    /// Куски маршрута внутри выбранных отрезков
    private var highlightSegments: [[CLLocationCoordinate2D]] {
        chosen.map { sp in
            a.route.filter { $0.t >= Double(sp.from * 60) && $0.t <= Double(sp.to * 60) }
                .map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        }.filter { $0.count > 1 }
    }

    private var markerCoord: CLLocationCoordinate2D? {
        guard let m = touchedMinute else { return nil }
        let t = Double(m * 60) + 30
        guard let p = a.route.min(by: { abs($0.t - t) < abs($1.t - t) }) else { return nil }
        return CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
    }

    private var routeMap: some View {
        Card(title: tr("Маршрут", "Route"), subtitle: tr("Нажмите на карту, чтобы открыть её целиком", "Tap the map to open it full screen")) {
            RouteMap(route: a.route, highlight: highlightSegments, marker: markerCoord, interactive: false)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { bigMap = true }
        }
    }

    private func clock(_ t: Int) -> String { String(format: "%d:%02d", t / 60, t % 60) }

    /// Сводка по выбранным отрезкам
    private var pickedSummary: some View {
        let secs = chosen.reduce(0.0) { $0 + $1.seconds }
        let meters = chosen.reduce(0.0) { $0 + $1.meters }
        let pts = a.stream.filter { inPicked($0.t) }
        let hr = pts.compactMap(\.hr)
        let cad = pts.map(\.cadence).filter { $0 > 0 }
        let gain = chosen.compactMap(\.elevGain)
        let gapSecs = chosen.reduce(0.0) { $0 + ($1.gap ?? $1.sec) * $1.meters / 1000 }
        let names = chosen.map { $0.partial ? Fmt.one($0.km) : "\(Int($0.km))" }.joined(separator: ", ")
        return Card(title: tr("Выбрано отрезков: \(chosen.count)", "Splits selected: \(chosen.count)"), subtitle: tr("Км ", "Km ") + names) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Stat(label: tr("Время", "Time"), value: Fmt.clock(secs / 60))
                    Stat(label: tr("Дистанция", "Distance"), value: Fmt.two(meters / 1000), unit: tr("км", "km"))
                    Stat(label: tr("Темп", "Pace"), value: meters > 0 ? Fmt.pace(secs * 1000 / meters) : "—", unit: tr("/км", "/km"))
                }
                GridRow {
                    Stat(label: tr("Пульс", "HR"), value: hr.isEmpty ? "—" : "\(Int(mean(hr).rounded()))", unit: tr("уд/мин", "bpm"), color: Palette.heart)
                    Stat(label: tr("Т/у", "GAP"), value: meters > 0 ? Fmt.pace(gapSecs * 1000 / meters) : "—", unit: tr("/км", "/km"))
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

    private var elevationChart: some View {
        let w = window
        let pts = a.stream.filter { $0.ele != nil && w.contains($0.t) }
        let sel = eleSel.flatMap { s in pts.min { abs($0.t - s) < abs($1.t - s) } }
        let es = pts.compactMap(\.ele)
        let lo = (es.min() ?? 0), hi = (es.max() ?? 10)
        let pad = max(5, (hi - lo) * 0.15)
        let t0 = pts.first?.t ?? 0
        let g0: Double = t0 > 0 ? a.stream[t0 - 1].elevGain : 0
        let g1: Double = pts.last?.elevGain ?? 0
        let gain = Int((g1 - g0).rounded())
        return Card(title: tr("Высота", "Elevation"), subtitle: tr("Набор высоты +\(gain) м", "Elevation gain +\(gain) m")) {
            header(sel?.ele.map { "\(Int($0.rounded()))" } ?? "", tr("м", "m"), sel?.t, Palette.awake, hint: hint)
            Chart {
                bands
                ForEach(pts, id: \.t) { p in
                    AreaMark(x: .value("Мин", p.t), yStart: .value("Низ", lo - pad), yEnd: .value("Высота", p.ele ?? lo))
                        .foregroundStyle(LinearGradient(colors: [Palette.awake.opacity(inPicked(p.t) ? 0.45 : 0.15), Palette.awake.opacity(0.03)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Мин", p.t), y: .value("Высота", p.ele ?? lo))
                        .foregroundStyle(Palette.awake.opacity(inPicked(p.t) ? 1 : 0.35))
                        .interpolationMethod(.monotone)
                }
                if let sel, let e = sel.ele {
                    RuleMark(x: .value("Выбор", sel.t)).foregroundStyle(Color.secondary.opacity(0.4))
                    PointMark(x: .value("Мин", sel.t), y: .value("Высота", e)).foregroundStyle(Palette.awake).symbolSize(60)
                }
            }
            .chartXScale(domain: w.lowerBound...w.upperBound)
            .chartYScale(domain: (lo - pad)...(hi + pad))
            .chartXSelection(value: $eleSel)
            .chartXAxisLabel(position: .bottom) { Text(tr("минуты", "minutes")) }
            .frame(height: 140)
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
                            hrSel = nil; paceSel = nil; eleSel = nil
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

/// Карта с линией маршрута: старт, финиш, выделенные отрезки и точка под пальцем
struct RouteMap: View {
    var route: [RoutePoint]
    var highlight: [[CLLocationCoordinate2D]]
    var marker: CLLocationCoordinate2D?
    var interactive: Bool

    private var coords: [CLLocationCoordinate2D] { route.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } }

    var body: some View {
        let c = coords
        Map(initialPosition: .automatic, interactionModes: interactive ? .all : []) {
            MapPolyline(coordinates: c)
                .stroke(Palette.accent.opacity(highlight.isEmpty ? 1 : 0.45), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            ForEach(highlight.indices, id: \.self) { i in
                MapPolyline(coordinates: highlight[i])
                    .stroke(Palette.activity, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if let f = c.first {
                Annotation(tr("Старт", "Start"), coordinate: f) {
                    Circle().fill(Palette.rest).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if let l = c.last {
                Annotation(tr("Финиш", "Finish"), coordinate: l) {
                    Image(systemName: "flag.checkered").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(Circle().fill(Color.black.opacity(0.8)))
                }
            }
            if let m = marker {
                Annotation("", coordinate: m) {
                    Circle().fill(Palette.heart).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 3))
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}
