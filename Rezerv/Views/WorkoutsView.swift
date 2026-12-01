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
            SportIcon(symbol: w.symbol, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(w.type).font(.headline)
                Text(w.startDate.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute().locale(Fmt.loc)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if a.dist > 300 { Text("\(Fmt.one(a.dist / 1000)) " + tr("км", "km")).font(.subheadline.weight(.semibold)) }
                HStack(spacing: 4) {
                    Text(Fmt.hm(a.dur)).foregroundStyle(.secondary)
                    if a.avgHR > 0 {
                        Text("·").foregroundStyle(.secondary)
                        Image(systemName: "heart.fill").font(.system(size: 9)).foregroundStyle(Palette.heart)
                        Text("\(a.avgHR)").foregroundStyle(Palette.heart)
                    }
                }
                .font(.caption).monospacedDigit()
            }
        }
    }
}

struct WorkoutDetail: View {
    @EnvironmentObject var model: AppModel
    var workout: WorkoutRecord
    var a: WorkoutAnalysis
    @State private var picked: Set<Double> = []
    @State private var sel: Int?
    @State private var shown: Set<Series> = [.hr, .pace, .ele]
    @State private var bigMap = false
    @State private var compact = false

    enum Series: CaseIterable { case hr, pace, ele }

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
                summaryCard
                    .background(GeometryReader { g in
                        Color.clear.preference(key: TopCardBottom.self, value: g.frame(in: .named("wscroll")).maxY)
                    })
                if a.route.count > 1 { routeMap }
                if !chosen.isEmpty { pickedSummary }
                combinedChart
                if a.run { splits }
                zones
            }
            .padding(16)
        }
        .coordinateSpace(name: "wscroll")
        .onPreferenceChange(TopCardBottom.self) { y in
            let c = y < 0
            if c != compact { withAnimation(.easeInOut(duration: 0.2)) { compact = c } }
        }
        .overlay(alignment: .top) { if compact { miniHeader.transition(.move(edge: .top).combined(with: .opacity)) } }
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

    /// Короткая строка сверху, когда главная карточка уехала за экран
    private var miniHeader: some View {
        var parts = [workout.startDate.formatted(.dateTime.weekday(.abbreviated).day().month().locale(Fmt.loc))]
        if a.dist > 300 { parts.append(Fmt.two(a.dist / 1000) + tr(" км", " km")) }
        if let p = a.pace { parts.append(Fmt.pace(p) + tr(" /км", " /km")) }
        else if let v = a.speedKmh { parts.append(Fmt.one(v) + tr(" км/ч", " km/h")) }
        else { parts.append(Fmt.clock(a.seconds / 60)) }
        return HStack(spacing: 0) {
            Text(parts.joined(separator: " · ")).foregroundStyle(.secondary)
            Text(" · ").foregroundStyle(.secondary)
            Text("♥ \(a.avgHR)").foregroundStyle(Palette.heart)
        }
        .font(.caption.weight(.medium)).monospacedDigit().lineLimit(1)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// «12° · 65%» из метаданных тренировки (Apple Watch пишет погоду для уличных тренировок)
    private var weather: String? {
        var p: [String] = []
        if let t = workout.tempC { p.append("\(Int(t.rounded()))°") }
        if let h = workout.humidity { p.append("\(Int(h.rounded()))%") }
        return p.isEmpty ? nil : p.joined(separator: " · ")
    }

    private var summaryCard: some View {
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
                                GridRow {
                                    Stat(label: tr("Набор высоты", "Elevation gain"), value: a.elev > 0 ? "+\(a.elev)" : "—", unit: tr("м", "m"))
                                    Stat(label: tr("Погода", "Weather"), value: weather ?? "—")
                                }
                            } else if weather != nil {
                                GridRow {
                                    Stat(label: tr("Погода", "Weather"), value: weather ?? "—")
                                    Color.clear.frame(height: 1)
                                }
                            }
                        }
                    }
                }
    }

    // MARK: Карта

    /// Минута, выбранная пальцем на любом из графиков
    private var touchedMinute: Int? { sel }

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
        Card(title: tr("Маршрут", "Route")) {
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
        let gain = chosen.reduce(0.0) { acc, sp in
            let s = a.stream
            guard !s.isEmpty else { return acc }
            let from = min(max(0, sp.from), s.count - 1), to = min(max(0, sp.to - 1), s.count - 1)
            let g0 = from > 0 ? s[from - 1].elevGain : 0
            return acc + max(0, s[to].elevGain - g0)
        }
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
                GridRow {
                    Stat(label: tr("Набор высоты", "Elevation gain"), value: a.elev > 0 ? "+\(Int(gain.rounded()))" : "—", unit: tr("м", "m"))
                    Color.clear.frame(height: 1)
                    Color.clear.frame(height: 1)
                }
            }
            HStack {
                Spacer()
                Button(tr("Сбросить", "Clear")) { withAnimation { picked = [] } }.font(.subheadline)
            }
        }
    }

    private func distanceAt(_ t: Int) -> String {
        guard a.dist > 300, t < a.stream.count else { return "" }
        return " · " + Fmt.two(a.stream[t].distance / 1000) + tr(" км", " km")
    }

    // MARK: Общий график: пульс, темп, высота

    private struct Pt { var t: Int; var hr: Double?; var pace: Double?; var ele: Double? }

    private func name(_ s: Series) -> String {
        switch s { case .hr: return tr("Пульс", "HR"); case .pace: return tr("Темп", "Pace"); case .ele: return tr("Высота", "Elevation") }
    }
    private func color(_ s: Series) -> Color {
        switch s { case .hr: return Palette.heart; case .pace: return Palette.pace; case .ele: return Color.gray }
    }
    private var available: [Series] {
        var r: [Series] = [.hr]
        if a.run { r.append(.pace) }
        if a.stream.contains(where: { $0.ele != nil }) { r.append(.ele) }
        return r
    }

    /// Поминутные точки в окне; при выбранных отрезках — только внутри них
    private var points: [Pt] {
        let w = window
        return a.stream.indices.compactMap { i -> Pt? in
            let p = a.stream[i]
            guard w.contains(p.t), inPicked(p.t) else { return nil }
            // сглаживаем скользящим средним, чтобы линии не дёргались от минуты к минуте
            var pace: Double? = nil
            if a.run {
                let lo = max(0, i - 2), hi = min(a.stream.count - 1, i + 2)
                let sp = mean(a.stream[lo...hi].map(\.speed))
                if sp > 1.2 { pace = 1000 / sp }
            }
            let hl = max(0, i - 1), hh = min(a.stream.count - 1, i + 1)
            let hrs = a.stream[hl...hh].compactMap(\.hr)
            return Pt(t: p.t, hr: p.hr == nil || hrs.isEmpty ? nil : mean(hrs), pace: pace, ele: p.ele)
        }
    }

    private func value(_ s: Series, _ p: Pt) -> Double? {
        switch s { case .hr: return p.hr; case .pace: return p.pace; case .ele: return p.ele }
    }

    /// Номер выбранного отрезка — чтобы линии не соединялись через скрытые куски
    private func segment(_ t: Int) -> Int { chosen.firstIndex { t >= $0.from && t < $0.to } ?? 0 }

    private func label(_ s: Series, _ v: Double) -> String {
        switch s {
        case .hr: return "\(Int(v.rounded())) " + tr("уд/мин", "bpm")
        case .pace: return Fmt.pace(v) + tr(" /км", " /km")
        case .ele: return "\(Int(v.rounded())) " + tr("м", "m")
        }
    }

    private var combinedChart: some View {
        let pts = points
        let series = available.filter { shown.contains($0) }
        // каждый ряд растягиваем на свою высоту: 0…1; темп переворачиваем, чтобы быстрее было выше
        var range: [Series: (Double, Double)] = [:]
        for s in available {
            let v = pts.compactMap { value(s, $0) }
            if let lo = v.min(), let hi = v.max() { range[s] = (lo, max(hi, lo + (s == .ele ? 10 : 1))) }
        }
        // пульс сверху, темп снизу — у каждого своя полоса, чтобы линии не путались; высота — фон
        let both = series.contains(.hr) && series.contains(.pace)
        func band(_ s: Series) -> (Double, Double) {
            switch s {
            case .ele: return (0, 0.85)
            case .hr: return both ? (0.56, 1) : (0.08, 1)
            case .pace: return both ? (0.06, 0.46) : (0.08, 1)
            }
        }
        func norm(_ s: Series, _ v: Double) -> Double {
            guard let r = range[s] else { return 0 }
            var x = (v - r.0) / (r.1 - r.0)
            if s == .pace { x = 1 - x }
            let b = band(s)
            return b.0 + x * (b.1 - b.0)
        }
        let selPt = sel.flatMap { m in pts.min { abs($0.t - m) < abs($1.t - m) } }
        let w = window
        return Card(title: tr("Пульс, темп и высота", "Heart rate, pace and elevation")) {
            HStack(spacing: 8) {
                ForEach(available, id: \.self) { s in
                    let on = shown.contains(s)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if on { if shown.count > 1 { shown.remove(s) } } else { shown.insert(s) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(on ? color(s) : Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
                            Text(name(s)).font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(on ? color(s).opacity(0.14) : Color.clear))
                        .overlay(Capsule().stroke(on ? Color.clear : Color.secondary.opacity(0.3), lineWidth: 1))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            if let p = selPt {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 14) {
                        ForEach(series, id: \.self) { s in
                            if let v = value(s, p) {
                                Text(label(s, v)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(color(s))
                            }
                        }
                    }
                    Text(tr("минута ", "minute ") + clock(p.t) + distanceAt(p.t)).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(" ").font(.subheadline)
                Text(" ").font(.caption)
            }
            Chart {
                if shown.contains(.ele) && available.contains(.ele) {
                    ForEach(pts.filter { $0.ele != nil }, id: \.t) { p in
                        AreaMark(x: .value("Мин", p.t), y: .value("Знач", norm(.ele, p.ele!)),
                                 series: .value("Ряд", "e\(segment(p.t))"), stacking: .unstacked)
                            .foregroundStyle(Color.gray.opacity(0.10))
                            .interpolationMethod(.catmullRom)
                        LineMark(x: .value("Мин", p.t), y: .value("Знач", norm(.ele, p.ele!)),
                                 series: .value("Ряд", "el\(segment(p.t))"))
                            .foregroundStyle(Color.gray.opacity(0.3))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .interpolationMethod(.catmullRom)
                    }
                }
                ForEach(series.filter { $0 != .ele }, id: \.self) { s in
                    ForEach(pts.filter { value(s, $0) != nil }, id: \.t) { p in
                        LineMark(x: .value("Мин", p.t), y: .value("Знач", norm(s, value(s, p)!)),
                                 series: .value("Ряд", "\(s)\(segment(p.t))"))
                            .foregroundStyle(color(s))
                            .lineStyle(StrokeStyle(lineWidth: s == .pace ? 1.3 : 2.2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.catmullRom)
                    }
                }
                if let p = selPt {
                    RuleMark(x: .value("Выбор", p.t)).foregroundStyle(Color.secondary.opacity(0.4))
                    ForEach(series, id: \.self) { s in
                        if let v = value(s, p) {
                            PointMark(x: .value("Мин", p.t), y: .value("Знач", norm(s, v))).foregroundStyle(color(s)).symbolSize(s == .ele ? 30 : 60)
                        }
                    }
                }
            }
            .chartXScale(domain: w.lowerBound...w.upperBound)
            .chartYScale(domain: -0.02...1.04)
            .chartYAxis(.hidden)
            .chartXSelection(value: $sel)
            .chartXAxisLabel(position: .bottom) { Text(tr("минуты", "minutes")) }
            .frame(height: 220)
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
        return Card(title: tr("Отрезки по километрам", "Kilometer splits")) {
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
                            sel = nil
                        }
                    }
                }
            }
        }
    }

    /// Диапазон пульса зоны по макс. пульсу профиля: «<131», «131–149», «>168»
    private func zoneRange(_ i: Int) -> String {
        let m = model.profile.maxHR
        let lo = [0.5, 0.6, 0.7, 0.8, 0.9].map { Int((m * $0).rounded()) }
        let u = tr(" уд/мин", " bpm")
        if i == 0 { return "<\(lo[1])" + u }
        if i == 4 { return "≥\(lo[4])" + u }
        return "\(lo[i])–\(lo[i + 1] - 1)" + u
    }

    private var zones: some View {
        let total = max(1, a.zones.reduce(0, +))
        return Card(title: tr("Пульсовые зоны", "Heart rate zones")) {
            ForEach(0..<5, id: \.self) { i in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Z\(i + 1) (\(hrZones[i].note))").font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(zoneRange(i)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(width: 158, alignment: .leading)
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

private struct TopCardBottom: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Значок вида спорта: мягкий кружок с цветным значком
struct SportIcon: View {
    var symbol: String
    var size: CGFloat = 36

    static func color(_ symbol: String) -> Color {
        if symbol.contains("run") { return Color(red: 1.0, green: 0.50, blue: 0.20) }
        if symbol.contains("walk") || symbol.contains("hiking") { return Color(red: 0.20, green: 0.72, blue: 0.45) }
        if symbol.contains("cycle") { return Color(red: 0.15, green: 0.55, blue: 0.95) }
        if symbol.contains("swim") { return Color(red: 0.10, green: 0.70, blue: 0.85) }
        if symbol.contains("soccer") || symbol.contains("basketball") || symbol.contains("tennis") { return Color(red: 0.10, green: 0.65, blue: 0.60) }
        if symbol.contains("dumbbell") || symbol.contains("boxing") || symbol.contains("core") || symbol.contains("bolt") { return Color(red: 0.95, green: 0.35, blue: 0.30) }
        return Color(red: 0.45, green: 0.55, blue: 0.65)
    }

    var body: some View {
        let c = Self.color(symbol)
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(c)
            .frame(width: size, height: size)
            .background(Circle().fill(c.opacity(0.16)))
    }
}
