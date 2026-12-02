import SwiftUI
import Charts

struct HeartView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    DayStrip(compact: true)
                    if let s = model.summary(day: model.selectedDay) {
                        let pts = s.points.filter { $0.hr != nil }
                        overview(pts)
                        hrvCard()
                        dayChart(pts)
                        byState(pts)
                        zones(pts)
                    }
                    trends()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .dayMiniHeader(heartMini)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(tr("Пульс", "Heart"))
            .toolbar { SettingsButton() }
            .refreshable { await model.refresh(force: true) }
    }

    private var heartMini: String {
        var parts: [String] = []
        if let r = model.raw?.restingHR[model.selectedDay] ?? nil { parts.append(tr("покоя ", "resting ") + "\(Int(r.rounded()))") }
        if let h = model.night(endingOn: model.selectedDay)?.hrvAvg { parts.append("HRV \(Int(h.rounded()))") }
        return parts.joined(separator: " · ")
    }

    private func overview(_ pts: [EnergyPoint]) -> some View {
        let hrs = pts.compactMap(\.hr)
        let rhr = model.raw?.restingHR[model.selectedDay] ?? nil
        return Card {
            HStack {
                Stat(label: tr("Покоя", "Resting"), value: rhr.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("уд/мин", "bpm"), color: Palette.heart)
                Stat(label: tr("Средний", "Average"), value: hrs.isEmpty ? "—" : "\(Int(mean(hrs).rounded()))", unit: tr("уд/мин", "bpm"))
                Stat(label: tr("Мин", "Min"), value: hrs.min().map { "\(Int($0))" } ?? "—")
                Stat(label: tr("Макс", "Max"), value: hrs.max().map { "\(Int($0))" } ?? "—")
            }
        }
    }

    /// Замеры HRV (SDNN) за выбранный день и ночь перед ним
    private func hrvCard() -> some View {
        let k = model.selectedDay
        let from = k * 1440, to = from + 1440
        let day = (model.raw?.hrv ?? []).filter { $0.t >= from && $0.t < to }
        let dayStart = model.date(from)
        let night = model.night(endingOn: k)?.hrvAvg
        let base = model.profile.hrvBaseline
        return Card(title: tr("Вариабельность пульса (HRV)", "Heart rate variability (HRV)"),
                    subtitle: tr("SDNN по замерам Apple Watch, сутки 00:00–24:00", "SDNN from Apple Watch readings, 00:00–24:00")) {
            HStack {
                Stat(label: tr("За ночь", "Overnight"), value: night.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("мс", "ms"), color: Palette.sleep)
                Stat(label: tr("За день", "Day average"), value: day.isEmpty ? "—" : "\(Int(mean(day.map(\.value)).rounded()))", unit: tr("мс", "ms"))
                Stat(label: tr("Норма", "Baseline"), value: "\(Int(base.rounded()))", unit: tr("мс", "ms"))
            }
            if day.isEmpty {
                Text(tr("За этот день в Здоровье нет замеров HRV. Apple Watch измеряет HRV сама несколько раз в день и ночью, если часы надеты; ещё один замер даёт приложение «Осознанность».",
                        "No HRV readings in Health for this day. Apple Watch measures HRV on its own several times a day and at night while worn; the Mindfulness app adds a reading."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(day, id: \.t) { h in
                        PointMark(x: .value("Время", model.date(h.t)), y: .value("HRV", h.value))
                            .foregroundStyle(Palette.sleep)
                    }
                    RuleMark(y: .value("Норма", base)).lineStyle(StrokeStyle(dash: [4])).foregroundStyle(.secondary)
                }
                .chartXScale(domain: dayStart...dayStart.addingTimeInterval(86400))
                .chartXAxis { DayAxis.marks(dayStart) }
                .frame(height: 140)
                Text(tr("Замеров: \(day.count)", "Readings: \(day.count)")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func dayChart(_ pts: [EnergyPoint]) -> some View {
        HeartDayChart(pts: pts, base: model.raw?.base ?? Date(), restingHR: model.profile.restingHR)
    }

    private func byState(_ pts: [EnergyPoint]) -> some View {
        let order: [ActivityKind] = [.sleep, .rest, .low, .med, .high, .activity]
        let rows: [(ActivityKind, Double, Int)] = order.compactMap { k in
            let h = pts.filter { $0.kind == k }.compactMap(\.hr)
            return h.isEmpty ? nil : (k, mean(h), h.count * 5)
        }
        return Card(title: tr("Пульс по состояниям", "Heart rate by state")) {
            let top = max(1, rows.map(\.1).max() ?? 1)
            VStack(spacing: 10) {
                ForEach(rows, id: \.0) { r in
                    HStack(spacing: 8) {
                        Text(r.0.title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: 118, alignment: .leading)
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 4).fill(Palette.kind(r.0))
                                .frame(width: max(4, g.size.width * CGFloat(r.1 / top)), height: 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        }
                        .frame(height: 18)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("\(Int(r.1.rounded()))").font(.subheadline.weight(.bold)).monospacedDigit()
                            Text(Fmt.hm(r.2)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: 72, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func zones(_ pts: [EnergyPoint]) -> some View {
        var mins = [0, 0, 0, 0, 0]
        for p in pts { if let h = p.hr { let z = zoneIndex(h, maxHR: model.profile.maxHR, rest: model.profile.restingHR); if z >= 0 { mins[z] += 5 } } }
        let total = max(1, mins.reduce(0, +))
        return Card(title: tr("Время в пульсовых зонах", "Time in HR zones"),
                    subtitle: HRZoneSettings.useManual ? tr("Свои зоны, уд/мин", "Custom zones, bpm") : tr("Как в Apple Watch, уд/мин", "Like Apple Watch, bpm")) {
            VStack(spacing: 8) {
                ForEach(0..<5, id: \.self) { i in
                    ZoneRow(index: i, minutes: mins[i], total: total, maxHR: model.profile.maxHR, rest: model.profile.restingHR)
                }
            }
        }
    }

    @ViewBuilder private func trends() -> some View {
        if let rep = model.report {
            PeriodChartCard(title: tr("Пульс покоя", "Resting heart rate"),
                            note: tr("Полоса — ваш обычный диапазон за 60 дней. Нажмите и ведите пальцем по графику.", "The band is your usual 60-day range. Touch and drag on the chart."),
                            chart: PeriodChart(unit: tr("уд/мин", "bpm"), color: Palette.heart, style: .line, initial: .month,
                                               daily: rep.rhr.points, band: rep.rhr.band))
            PeriodChartCard(title: tr("HRV по дням", "HRV by day"),
                            note: tr("Среднее за ночь, если были замеры во сне, иначе за день. Д — сегодняшние замеры.", "Overnight average when measured during sleep, otherwise the day average. D shows today's readings."),
                            chart: PeriodChart(unit: tr("мс", "ms"), color: Palette.sleep, style: .line,
                                               periods: [.day, .week, .month, .half, .year], initial: .month,
                                               daily: rep.hrv.points, dayPoints: model.hrvToday, band: rep.hrv.band))
        }
    }
}

/// Пульс за сутки: точки по состояниям, касание показывает время и пульс
struct HeartDayChart: View {
    var pts: [EnergyPoint]
    var base: Date
    var restingHR: Double
    @State private var selected: Date?

    private func d(_ m: Int) -> Date { base.addingTimeInterval(TimeInterval(m * 60)) }
    /// Полночь выбранного дня: ось всегда от 00:00 до 24:00
    private var dayStart: Date { d(((pts.first?.m ?? 0) / 1440) * 1440) }

    var body: some View {
        let sel: EnergyPoint? = selected.flatMap { s in
            let m = Int(s.timeIntervalSince(base) / 60)
            return pts.min { abs($0.m - m) < abs($1.m - m) }
        }
        return Card(title: tr("Пульс за сутки", "Heart rate today"), subtitle: tr("Цвет точки показывает состояние", "Dot color shows the state")) {
            if let sel, let hr = sel.hr {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(hr))").font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.kind(sel.kind))
                    Text(tr("уд/мин", "bpm")).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(Fmt.time(d(sel.m)) + " · " + sel.kind.title).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Нажмите и ведите пальцем по графику", "Touch and drag on the chart")).font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(pts, id: \.m) { p in
                    PointMark(x: .value("Время", d(p.m)), y: .value("Пульс", p.hr ?? 0))
                        .symbolSize(sel?.m == p.m ? 60 : 10)
                        .foregroundStyle(Palette.kind(p.kind))
                }
                RuleMark(y: .value("Покоя", restingHR))
                    .lineStyle(StrokeStyle(dash: [4])).foregroundStyle(.secondary)
                if let sel {
                    RuleMark(x: .value("Выбор", d(sel.m))).foregroundStyle(Color.secondary.opacity(0.35))
                }
            }
            .chartXScale(domain: dayStart...dayStart.addingTimeInterval(86400))
            .chartXAxis { DayAxis.marks(dayStart) }
            .chartXSelection(value: $selected)
            .environment(\.locale, Fmt.loc)
            .frame(height: 200)
        }
    }
}

/// Ось X на полные сутки: 0, 6, 12, 18, 24
enum DayAxis {
    static func marks(_ start: Date) -> some AxisContent {
        AxisMarks(values: (0...4).map { start.addingTimeInterval(Double($0) * 6 * 3600) }) { v in
            AxisGridLine()
            AxisValueLabel(anchor: .top) {
                if let d = v.as(Date.self) { Text("\(Int((d.timeIntervalSince(start) / 3600).rounded()))") }
            }
        }
    }
}
