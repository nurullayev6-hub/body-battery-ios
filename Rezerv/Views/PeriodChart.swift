import SwiftUI
import Charts

/// Период графика, как в приложении «Здоровье»: Д / Н / М / 6М / Г
enum ChartPeriod: String, CaseIterable, Identifiable {
    case day, week, month, half, year
    var id: String { rawValue }

    var label: String {
        switch self {
        case .day: return tr("Д", "D")
        case .week: return tr("Н", "W")
        case .month: return tr("М", "M")
        case .half: return tr("6М", "6M")
        case .year: return tr("Г", "Y")
        }
    }

    /// Шаг, по которому группируются значения
    var bucket: Calendar.Component {
        switch self {
        case .day: return .hour
        case .week, .month: return .day
        case .half: return .weekOfYear
        case .year: return .month
        }
    }

    /// Начало и конец периода, заканчивающегося сегодня
    func range(now: Date) -> (Date, Date) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: today)!
        switch self {
        case .day: return (today, end)
        case .week: return (cal.date(byAdding: .day, value: -6, to: today)!, end)
        case .month: return (cal.date(byAdding: .day, value: -29, to: today)!, end)
        case .half:
            let a = cal.date(byAdding: .month, value: -6, to: end)!
            return (cal.dateInterval(of: .weekOfYear, for: a)?.start ?? a, end)
        case .year:
            let a = cal.date(byAdding: .month, value: -11, to: today)!
            return (cal.dateInterval(of: .month, for: a)?.start ?? a, end)
        }
    }

    /// Подписи оси X
    func axisDates(_ a: Date, _ b: Date) -> [Date] {
        let cal = Calendar.current
        var out: [Date] = []
        var d = a
        let step: (Calendar.Component, Int)
        switch self {
        case .day: step = (.hour, 6)
        case .week: step = (.day, 1)
        case .month: step = (.day, 7)
        case .half, .year:
            step = (.month, 1)
            d = cal.dateInterval(of: .month, for: a)?.start ?? a
            if d < a { d = cal.date(byAdding: .month, value: 1, to: d)! }
        }
        while d < b {
            out.append(d)
            d = cal.date(byAdding: step.0, value: step.1, to: d)!
        }
        return out
    }

    func axisLabel(_ d: Date) -> String {
        let loc = Fmt.loc
        switch self {
        case .day: return d.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow)).locale(loc))
        case .week: return d.formatted(.dateTime.weekday(.abbreviated).locale(loc))
        case .month: return d.formatted(.dateTime.day().locale(loc))
        case .half: return d.formatted(.dateTime.month(.abbreviated).locale(loc))
        case .year: return d.formatted(.dateTime.month(.narrow).locale(loc))
        }
    }

    /// Подпись выбранного столбика
    func bucketLabel(_ d: Date) -> String {
        let cal = Calendar.current
        let loc = Fmt.loc
        switch self {
        case .day:
            let e = cal.date(byAdding: .hour, value: 1, to: d)!
            return Fmt.time(d) + "–" + Fmt.time(e)
        case .week, .month:
            return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(loc))
        case .half:
            let e = cal.date(byAdding: .day, value: 6, to: d)!
            return d.formatted(.dateTime.day().month(.abbreviated).locale(loc)) + " – " + e.formatted(.dateTime.day().month(.abbreviated).year().locale(loc))
        case .year:
            return d.formatted(.dateTime.month(.wide).year().locale(loc))
        }
    }

    func rangeLabel(_ a: Date, _ b: Date) -> String {
        let loc = Fmt.loc
        if self == .day { return Fmt.dayLong(a) }
        let e = b.addingTimeInterval(-1)
        return a.formatted(.dateTime.day().month(.abbreviated).locale(loc)) + " – " + e.formatted(.dateTime.day().month(.abbreviated).year().locale(loc))
    }

    var seconds: Double {
        switch self {
        case .day: return 3600
        case .week, .month: return 86400
        case .half: return 7 * 86400
        case .year: return 30 * 86400
        }
    }
}

/// Точка ряда: значение, а для диапазона ещё нижняя граница
struct SeriesPoint {
    var date: Date
    var value: Double
    var low: Double? = nil
}

/// Интерактивный график за период с переключателем Д/Н/М/6М/Г.
/// Нажмите и ведите пальцем — сверху покажется значение и дата.
struct PeriodChart: View {
    enum Style { case bar, line, range }

    struct Bucket: Identifiable {
        var date: Date
        var value: Double
        var low: Double?
        var id: Date { date }
    }

    var unit: String
    var color: Color
    var digits: Int = 0
    var style: Style = .bar
    var periods: [ChartPeriod]
    var daily: [SeriesPoint]
    var dayPoints: [SeriesPoint]
    var band: ClosedRange<Double>?
    var goal: Double?
    var format: ((Double) -> String)?
    var height: CGFloat
    var reversedY: Bool
    var yStride: Double?

    @State private var period: ChartPeriod
    @State private var selected: Date?

    init(unit: String, color: Color, digits: Int = 0, style: Style = .bar,
         periods: [ChartPeriod] = [.week, .month, .half, .year], initial: ChartPeriod = .month,
         daily: [SeriesPoint], dayPoints: [SeriesPoint] = [], band: ClosedRange<Double>? = nil, goal: Double? = nil,
         height: CGFloat = 190, reversedY: Bool = false, yStride: Double? = nil, format: ((Double) -> String)? = nil) {
        self.unit = unit; self.color = color; self.digits = digits; self.style = style
        let ps = periods.filter { $0 != .day || !dayPoints.isEmpty }
        self.periods = ps
        self.daily = daily; self.dayPoints = dayPoints; self.band = band; self.goal = goal
        self.height = height; self.format = format; self.reversedY = reversedY; self.yStride = yStride
        _period = State(initialValue: ps.contains(initial) ? initial : (ps.first ?? .month))
    }

    private func text(_ v: Double) -> String {
        if let format { return format(v) }
        return digits == 0 ? "\(Int(v.rounded()))" : Fmt.one(v)
    }

    private var span: (Date, Date) { period.range(now: Date()) }

    private var buckets: [Bucket] {
        let cal = Calendar.current
        let (a, b) = span
        let src = (period == .day ? dayPoints : daily).filter { $0.date >= a && $0.date < b }
        var groups: [Date: [SeriesPoint]] = [:]
        for p in src {
            let k = cal.dateInterval(of: period.bucket, for: p.date)?.start ?? p.date
            groups[k, default: []].append(p)
        }
        return groups.map { k, v in
            let lows = v.compactMap(\.low)
            return Bucket(date: max(k, a), value: mean(v.map(\.value)), low: lows.isEmpty ? nil : mean(lows))
        }.sorted { $0.date < $1.date }
    }

    private func pick(_ bs: [Bucket]) -> Bucket? {
        guard let s = selected else { return nil }
        let half = period.seconds / 2
        return bs.min { abs($0.date.addingTimeInterval(half).timeIntervalSince(s)) < abs($1.date.addingTimeInterval(half).timeIntervalSince(s)) }
    }

    var body: some View {
        let bs = buckets
        let sel = pick(bs)
        let (a, b) = span
        return VStack(alignment: .leading, spacing: 10) {
            if periods.count > 1 {
                Picker("", selection: $period) {
                    ForEach(periods) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            header(bs, sel, a, b)
            if bs.isEmpty {
                Text(tr("Нет данных за этот период.", "No data for this period."))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height * 0.5)
            } else {
                chart(bs, sel, a, b)
            }
        }
        .onChange(of: period) { selected = nil }
    }

    private func header(_ bs: [Bucket], _ sel: Bucket?, _ a: Date, _ b: Date) -> some View {
        let value: String
        let caption: String
        let when: String
        if let sel {
            caption = style == .range ? tr("ДИАПАЗОН", "RANGE") : (period == .week || period == .month ? tr("ЗА ДЕНЬ", "DAY") : tr("В СРЕДНЕМ", "AVERAGE"))
            value = style == .range ? text(sel.low ?? sel.value) + "–" + text(sel.value) : text(sel.value)
            when = period.bucketLabel(sel.date)
        } else {
            caption = style == .range ? tr("В СРЕДНЕМ", "AVERAGE") : tr("В СРЕДНЕМ", "AVERAGE")
            if bs.isEmpty {
                value = "—"
            } else if style == .range {
                let lows = bs.compactMap(\.low)
                value = (lows.isEmpty ? "" : text(mean(lows)) + "–") + text(mean(bs.map(\.value)))
            } else {
                value = text(mean(bs.map(\.value)))
            }
            when = period.rangeLabel(a, b)
        }
        return VStack(alignment: .leading, spacing: 1) {
            Text(caption).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(sel == nil ? Color.primary : color)
                if !unit.isEmpty { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
            }
            Text(when).font(.caption).foregroundStyle(.secondary)
        }
        .animation(.none, value: selected)
    }

    private func chart(_ bs: [Bucket], _ sel: Bucket?, _ a: Date, _ b: Date) -> some View {
        let u = period.bucket
        let dim = sel != nil
        return Chart {
            if let band {
                RectangleMark(xStart: .value("с", a), xEnd: .value("по", b),
                              yStart: .value("н", band.lowerBound), yEnd: .value("в", band.upperBound))
                    .foregroundStyle(color.opacity(0.10))
            }
            ForEach(bs) { bk in
                let on = !dim || sel?.date == bk.date
                if style == .bar {
                    BarMark(x: .value("Дата", bk.date, unit: u), y: .value("Значение", bk.value))
                        .foregroundStyle(color.opacity(on ? 1 : 0.35))
                        .cornerRadius(3)
                } else if style == .range {
                    BarMark(x: .value("Дата", bk.date, unit: u),
                            yStart: .value("От", bk.low ?? bk.value), yEnd: .value("До", bk.value))
                        .foregroundStyle(color.opacity(on ? 1 : 0.35))
                        .cornerRadius(4)
                } else {
                    LineMark(x: .value("Дата", bk.date, unit: u), y: .value("Значение", bk.value))
                        .foregroundStyle(color.opacity(dim ? 0.5 : 1))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Дата", bk.date, unit: u), y: .value("Значение", bk.value))
                        .foregroundStyle(color.opacity(on ? 1 : 0.35))
                        .symbolSize(sel?.date == bk.date ? 70 : (bs.count > 40 ? 10 : 24))
                }
            }
            if let goal {
                RuleMark(y: .value("Цель", goal)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary)
            }
            if let sel {
                RuleMark(x: .value("Выбор", sel.date, unit: u))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: a...b)
        .chartYScale(domain: .automatic(includesZero: style == .bar, reversed: reversedY))
        .chartXAxis {
            AxisMarks(values: period.axisDates(a, b)) { v in
                AxisGridLine()
                AxisValueLabel(anchor: .topLeading) {
                    if let d = v.as(Date.self) { Text(period.axisLabel(d)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: yStride.map { AxisMarkValues.stride(by: $0) } ?? AxisMarkValues.automatic()) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(format.map { $0(d) } ?? (digits == 0 ? "\(Int(d.rounded()))" : Fmt.one(d))) }
                }
            }
        }
        .chartXSelection(value: $selected)
        .frame(height: height)
        .sensoryFeedback(.selection, trigger: sel?.date)
    }
}

/// Карточка с заголовком вокруг PeriodChart
struct PeriodChartCard: View {
    var title: String
    var subtitle: String? = nil
    var note: String? = nil
    var chart: PeriodChart

    var body: some View {
        Card(title: title, subtitle: subtitle) {
            chart
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Значения ряда показателя в точки графика
extension MetricTrend {
    var points: [SeriesPoint] { series.map { SeriesPoint(date: $0.date, value: $0.value) } }
    var band: ClosedRange<Double>? {
        guard let b = baseline, let s = sd, s > 0 else { return nil }
        return (b - s)...(b + s)
    }
}
