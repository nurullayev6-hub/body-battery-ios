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

    private var hrChart: some View {
        Card(title: tr("Пульс", "Heart rate")) {
            Chart {
                ForEach(a.stream.filter { $0.hr != nil }, id: \.t) { p in
                    LineMark(x: .value("Мин", p.t), y: .value("Пульс", p.hr ?? 0))
                        .foregroundStyle(Palette.heart)
                        .interpolationMethod(.monotone)
                }
                ForEach(0..<5, id: \.self) { i in
                    RuleMark(y: .value("Зона", hrZones[i].lo * model.profile.maxHR))
                        .foregroundStyle(Palette.zones[i].opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
                }
            }
            .chartXAxisLabel(position: .bottom) { Text(tr("минуты", "minutes")) }
            .frame(height: 190)
        }
    }

    private var paceChart: some View {
        let pts = a.stream.indices.compactMap { i -> (Int, Double)? in
            let lo = max(0, i - 1), hi = min(a.stream.count - 1, i + 1)
            let sp = mean(a.stream[lo...hi].map(\.speed))
            return sp > 1.2 ? (a.stream[i].t, 1000 / sp / 60) : nil
        }
        return Card(title: tr("Темп", "Pace"), subtitle: tr("мин/км, ниже — быстрее", "min/km, lower is faster")) {
            Chart {
                ForEach(pts, id: \.0) { p in
                    LineMark(x: .value("Мин", p.0), y: .value("Темп", p.1))
                        .foregroundStyle(Palette.accent)
                        .interpolationMethod(.monotone)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .frame(height: 170)
        }
    }

    private var splits: some View {
        Card(title: tr("Отрезки по километрам", "Kilometer splits")) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(tr("Км", "Km")).foregroundStyle(.secondary)
                    Text(tr("Темп", "Pace")).foregroundStyle(.secondary)
                    Text(tr("Пульс", "HR")).foregroundStyle(.secondary)
                }
                .font(.caption)
                let best = a.splits.filter { !$0.partial }.map(\.sec).min() ?? 0
                ForEach(a.splits) { s in
                    GridRow {
                        Text(s.partial ? Fmt.one(s.km) : "\(Int(s.km))").monospacedDigit()
                        Text(Fmt.pace(s.sec)).monospacedDigit().fontWeight(s.sec == best ? .bold : .regular)
                        Text("\(s.hr)").monospacedDigit().foregroundStyle(Palette.heart)
                    }
                    .font(.subheadline)
                }
            }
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
