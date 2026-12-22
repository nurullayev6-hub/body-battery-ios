import SwiftUI
import Charts

struct EnergyView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    DayStrip()
                    if let s = model.summary(day: model.selectedDay) {
                        header(s)
                        LevelChart(points: s.points, base: model.raw?.base ?? Date())
                        balance(s)
                        states(s)
                        week()
                        events(s)
                    } else {
                        Card { Text(tr("За этот день нет данных.", "No data for this day.")).foregroundStyle(.secondary) }
                    }
                    if let t = model.lastSync {
                        Text(tr("Синхронизировано в ", "Synced at ") + Fmt.time(t)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .dayMiniHeader(model.summary(day: model.selectedDay).map { tr("резерв ", "reserve ") + "\(Int($0.current.rounded()))" })
            .background(Color(.systemGroupedBackground))
            .navigationTitle(tr("Резерв", "Reserve"))
            .toolbar { SettingsButton() }
            .refreshable { await model.refresh(force: true) }
    }

    private func header(_ s: DaySummary) -> some View {
        Card {
            HStack(alignment: .center, spacing: 18) {
                BatteryGauge(level: s.current).frame(width: 82, height: 140)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isToday(model.selectedDay) ? tr("Сейчас", "Now") : tr("Конец дня, ", "End of day, ") + Fmt.dayLong(model.dayDate(model.selectedDay)))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("\(Int(s.current.rounded()))")
                        .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Palette.level(s.current))
                        .contentTransition(.numericText())
                    Text(levelWord(s.current)).font(.headline)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                pill(tr("Максимум", "High"), "\(Int(s.high.rounded()))", .primary)
                pill(tr("Минимум", "Low"), "\(Int(s.low.rounded()))", .primary)
                pill(tr("Заряд", "Charged"), Fmt.signed(s.charged), Palette.rest)
                pill(tr("Расход", "Drained"), Fmt.signed(s.drained), Palette.high)
            }
        }
    }

    private func pill(_ label: String, _ value: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.headline.weight(.bold)).monospacedDigit().foregroundStyle(c)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func balance(_ s: DaySummary) -> some View {
        Card(title: tr("Откуда заряд и куда ушло", "Where energy came from and went"), subtitle: tr("Единицы резерва за день", "Reserve units for the day")) {
            let colors: [Color] = [Palette.sleep, .gray, Palette.med, Palette.steps, Palette.activity]
            let names = [tr("Сон", "Sleep"), tr("Бодрствование", "Being awake"), tr("Стресс", "Stress"), tr("Ходьба", "Walking"), tr("Тренировки", "Workouts")]
            let top = max(1, s.bySource.map { abs($0.1) }.max() ?? 1)
            VStack(spacing: 10) {
                ForEach(Array(s.bySource.enumerated()).filter { abs($0.element.1) >= 0.5 }, id: \.offset) { i, item in
                    HStack(spacing: 8) {
                        Text(i < names.count ? names[i] : item.0).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: 124, alignment: .leading)
                        GeometryReader { g in
                            HStack(spacing: 0) {
                                if item.1 < 0 { Spacer(minLength: 0) }
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(i < colors.count ? colors[i] : .gray)
                                    .frame(width: max(2, g.size.width * CGFloat(abs(item.1) / top)), height: 12)
                                if item.1 >= 0 { Spacer(minLength: 0) }
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .frame(height: 18)
                        Text(Fmt.signed(item.1)).font(.subheadline.weight(.bold)).monospacedDigit()
                            .foregroundStyle(item.1 >= 0 ? Palette.rest : Palette.high)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func states(_ s: DaySummary) -> some View {
        let order: [ActivityKind] = [.sleep, .rest, .low, .med, .high, .activity]
        let total = max(1, order.reduce(0) { $0 + (s.minutesByKind[$1] ?? 0) })
        return Card(title: tr("Состояние за день", "Day breakdown"), subtitle: s.avgStress.map { tr("Средний стресс в покое: \($0) из 100", "Average resting stress: \($0) of 100") }) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(order, id: \.self) { k in
                        let m = s.minutesByKind[k] ?? 0
                        if m > 0 {
                            Rectangle().fill(Palette.kind(k))
                                .frame(width: max(2, g.size.width * CGFloat(m) / CGFloat(total) - 2))
                        }
                    }
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                ForEach(order, id: \.self) { k in
                    HStack(spacing: 6) {
                        Circle().fill(Palette.kind(k)).frame(width: 8, height: 8)
                        Text(k.title).font(.caption)
                        Spacer()
                        Text(Fmt.hm(s.minutesByKind[k] ?? 0)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
        }
    }

    private func week() -> some View {
        let days = (1...7).compactMap { model.summary(day: $0) }
        return Card(title: tr("Неделя", "Week"), subtitle: tr("Диапазон резерва по дням", "Daily reserve range")) {
            Chart {
                ForEach(days, id: \.day) { d in
                    BarMark(x: .value("День", Fmt.dayShort(model.dayDate(d.day))),
                            yStart: .value("Мин", d.low), yEnd: .value("Макс", d.high), width: 18)
                        .foregroundStyle(Palette.level(d.high).gradient)
                        .cornerRadius(9)
                        .opacity(d.day == model.selectedDay ? 1 : 0.55)
                }
            }
            .chartYScale(domain: 0...100)
            .frame(height: 150)
        }
    }

    private func events(_ s: DaySummary) -> some View {
        let k = model.selectedDay
        let night = model.night(endingOn: k)
        let wos = (model.raw?.workouts ?? []).filter { $0.start / 1440 == k }
        return Card(title: tr("События дня", "Day events")) {
            VStack(alignment: .leading, spacing: 12) {
                if let n = night {
                    eventRow(icon: "moon.fill", color: Palette.sleep, title: tr("Сон ", "Sleep ") + Fmt.hm(n.asleep),
                             detail: "\(Fmt.time(model.date(n.fellAsleep)))–\(Fmt.time(model.date(n.wokeUp))), " + tr("оценка", "score") + " \(n.score)",
                             delta: n.charge)
                }
                ForEach(wos) { w in
                    let drain = s.points.filter { $0.m >= w.start && $0.m < w.end + EnergyConfig.postWorkoutMin }
                        .reduce(0) { $0 + $1.parts.activity }
                    eventRow(icon: w.symbol, color: SportIcon.color(w.symbol), title: w.type,
                             detail: "\(Fmt.time(w.startDate)), \(Fmt.hm(w.duration))", delta: drain)
                }
                if night == nil && wos.isEmpty {
                    Text(tr("Нет сна и тренировок за этот день.", "No sleep or workouts on this day.")).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func eventRow(icon: String, color: Color, title: String, detail: String, delta: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.white).frame(width: 34, height: 34)
                .background(Circle().fill(color))
            VStack(alignment: .leading) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Fmt.signed(delta)).font(.headline).monospacedDigit()
                .foregroundStyle(delta >= 0 ? Palette.rest : Palette.high)
        }
    }
}

/// График уровня за сутки с полосой состояний снизу
struct LevelChart: View {
    var points: [EnergyPoint]
    var base: Date
    @State private var selected: Date?

    private func d(_ m: Int) -> Date { base.addingTimeInterval(TimeInterval(m * 60)) }

    var body: some View {
        let sel: EnergyPoint? = selected.flatMap { s in
            let m = Int(s.timeIntervalSince(base) / 60)
            return points.min { abs($0.m - m) < abs($1.m - m) }
        }
        return Card(title: tr("Уровень за сутки", "Level over the day")) {
            if let sel {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(sel.level.rounded()))").font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.level(sel.level))
                    Spacer()
                    Text(Fmt.time(d(sel.m)) + " · " + sel.kind.title + (sel.hr.map { " · \(Int($0)) " + tr("уд/мин", "bpm") } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Нажмите и ведите пальцем по графику", "Touch and drag on the chart")).font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(points, id: \.m) { p in
                    AreaMark(x: .value("Время", d(p.m)), y: .value("Резерв", p.level))
                        .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.35), Palette.accent.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Время", d(p.m)), y: .value("Резерв", p.level))
                        .foregroundStyle(Palette.accent)
                        .interpolationMethod(.monotone)
                    RectangleMark(xStart: .value("с", d(p.m)), xEnd: .value("по", d(p.m + 5)),
                                  yStart: .value("н", -12), yEnd: .value("в", -4))
                        .foregroundStyle(Palette.kind(p.kind))
                }
                if let sel {
                    RuleMark(x: .value("Выбор", d(sel.m))).foregroundStyle(Color.secondary.opacity(0.4))
                    PointMark(x: .value("Время", d(sel.m)), y: .value("Резерв", sel.level))
                        .foregroundStyle(Palette.accent).symbolSize(60)
                }
            }
            .chartXSelection(value: $selected)
            .chartYScale(domain: -12...100)
            .chartYAxis {
                AxisMarks(values: [0, 25, 50, 75, 100]) { _ in AxisGridLine(); AxisValueLabel() }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                    AxisGridLine(); AxisValueLabel(format: .dateTime.hour())
                }
            }
            .frame(height: 220)
        }
    }
}
