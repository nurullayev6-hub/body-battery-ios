import SwiftUI
import Charts

/// «Сегодня»: готовность к нагрузке, отклонения и ключевые показатели
struct TodayView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                batteryCard
                if let rep = model.report {
                    tiles(rep)
                    anomalies(rep)
                    keyNumbers(rep)
                } else {
                    Card {
                        HStack(spacing: 12) {
                            if model.historyLoading { ProgressView() }
                            Text(model.historyLoading
                                 ? tr("Считаю нагрузку и нормы за год. Первый раз это занимает до пары минут.", "Computing load and baselines for a year. The first time can take a couple of minutes.")
                                 : tr("Нет данных для аналитики. Проверьте доступ к Здоровью в настройках iPhone.", "No data for analytics yet. Check Health access in iPhone Settings."))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("Сегодня", "Today"))
        .toolbar { SettingsButton() }
        .refreshable { await model.refresh(force: true) }
    }

    /// Уровень, с которым начался день: момент пробуждения, иначе первая точка суток
    private func morningLevel(_ s: DaySummary) -> (Double, Date)? {
        if let n = model.night(endingOn: 7), let p = s.points.min(by: { abs($0.m - n.end) < abs($1.m - n.end) }) {
            return (p.level, model.date(p.m))
        }
        return s.points.first.map { ($0.level, model.date($0.m)) }
    }

    /// Запас энергии — главный показатель экрана, как Body Battery в Garmin
    @ViewBuilder private var batteryCard: some View {
        if let s = model.summary(day: 7) {
            NavigationLink { EnergyView() } label: {
                Card {
                    HStack(alignment: .center, spacing: 18) {
                        BatteryGauge(level: s.current)
                            .frame(width: 82, height: 140)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("Запас энергии", "Energy reserve")).font(.subheadline).foregroundStyle(.secondary)
                            Text("\(Int(s.current.rounded()))")
                                .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(Palette.level(s.current))
                            Text(levelWord(s.current)).font(.headline)
                            if let m = morningLevel(s) {
                                Text(tr("Утром было \(Int(m.0.rounded())) (в \(Fmt.time(m.1)))", "Started the day at \(Int(m.0.rounded())) (\(Fmt.time(m.1)))"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    DaySparkline(points: s.points).frame(height: 44)
                    HStack(spacing: 16) {
                        Label(tr("заряд ", "charged ") + Fmt.signed(s.charged), systemImage: "arrow.up").foregroundStyle(Palette.rest)
                        Label(tr("расход ", "drained ") + Fmt.signed(s.drained), systemImage: "arrow.down").foregroundStyle(Palette.high)
                    }
                    .font(.caption.weight(.semibold)).monospacedDigit()
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// Плитки: сон, пульс покоя, HRV, готовность, шаги
    private func tiles(_ rep: TrainingReport) -> some View {
        let night = model.night(endingOn: 7)
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                NavigationLink { SleepView() } label: {
                    Tile(icon: "bed.double.fill", color: Palette.core, title: tr("Сон", "Sleep"),
                         value: night.map { Fmt.hm($0.asleep) } ?? rep.sleep.latest.map { Fmt.one($0) + tr(" ч", " h") } ?? "—",
                         note: night.map { tr("оценка \($0.score)", "score \($0.score)") } ?? "")
                }
                NavigationLink { HeartView() } label: {
                    Tile(icon: "heart.fill", color: Palette.heart, title: tr("Пульс покоя", "Resting HR"),
                         value: rep.rhr.latest.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("уд/мин", "bpm"),
                         note: rep.rhr.baseline.map { tr("норма \(Int($0.rounded()))", "usual \(Int($0.rounded()))") } ?? "")
                }
            }
            GridRow {
                NavigationLink { HeartView() } label: {
                    Tile(icon: "waveform.path.ecg", color: Palette.pace, title: "HRV",
                         value: rep.hrv.latest.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("мс", "ms"),
                         note: rep.hrv.baseline.map { tr("норма \(Int($0.rounded()))", "usual \(Int($0.rounded()))") } ?? "")
                }
                NavigationLink { ReadinessView(rep: rep) } label: {
                    Tile(icon: "gauge.with.needle", color: rep.readiness.map { Palette.level(Double($0.score)) } ?? .gray,
                         title: tr("Готовность", "Readiness"),
                         value: rep.readiness.map { "\($0.score)" } ?? "—", unit: tr("из 100", "of 100"),
                         note: rep.readiness?.title ?? "")
                }
            }
            GridRow {
                NavigationLink { StepsView() } label: {
                    let d = StepsDay.make(model, day: 7)
                    Tile(icon: "figure.walk", color: Palette.steps, title: tr("Шаги", "Steps"),
                         value: Fmt.int(d.steps), unit: Fmt.km(d.meters),
                         note: tr("этажей \(Int(d.flights.rounded())) · ходьба \(Fmt.hm(d.activeMinutes))", "flights \(Int(d.flights.rounded())) · walking \(Fmt.hm(d.activeMinutes))"))
                }
                .gridCellColumns(2)
            }
        }
        .buttonStyle(.plain)
    }

    static func readinessCard(_ readiness: Readiness?) -> some View {
        Card {
            if let r = readiness {
                VStack(spacing: 14) {
                    ScoreRing(score: Double(r.score), label: tr("готовность", "readiness"), color: Palette.level(Double(r.score)), size: 170)
                        .frame(maxWidth: .infinity)
                    Text(r.title).font(.title3.weight(.semibold))
                    if let m = r.morning {
                        Text(tr("Утром \(m) → сейчас \(r.score)", "This morning \(m) → now \(r.score)") +
                             (r.recoveryHours.map { $0 >= 1 ? tr(" · восстановление ~\(Int($0.rounded())) ч", " · recovery ~\(Int($0.rounded())) h") : "" } ?? ""))
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                    Text(r.advice).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    VStack(spacing: 10) {
                        ForEach(r.parts) { p in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(p.name).font(.subheadline)
                                    Spacer()
                                    Text("\(Int(p.score.rounded()))").font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                                ProgressView(value: p.score, total: 100).tint(Palette.level(p.score))
                                Text(p.note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                Text(tr("Для оценки готовности нужно хотя бы 10 дней с HRV или пульсом покоя.", "Readiness needs at least 10 days of HRV or resting HR."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func anomalies(_ rep: TrainingReport) -> some View {
        Card(title: tr("Отклонения", "Alerts")) {
            if rep.anomalies.isEmpty {
                Label(tr("Всё в пределах вашей нормы", "Everything is within your normal range"), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Palette.rest)
            }
            ForEach(rep.anomalies) { a in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: a.symbol).foregroundStyle(.white).frame(width: 32, height: 32)
                        .background(Circle().fill(color(a.severity)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.subheadline.weight(.semibold))
                        Text(a.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func color(_ s: Severity) -> Color {
        switch s { case .info: return Palette.sleep; case .warn: return Palette.med; case .alert: return Palette.high }
    }

    private func keyNumbers(_ rep: TrainingReport) -> some View {
        Card(title: tr("Форма", "Fitness")) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Stat(label: tr("Форма (CTL)", "Fitness (CTL)"), value: "\(Int(rep.ctl.rounded()))")
                    Stat(label: tr("Свежесть (TSB)", "Form (TSB)"), value: Fmt.signed(rep.tsb), color: rep.tsb < -20 ? Palette.high : .primary)
                }
                GridRow {
                    Stat(label: "ACWR", value: rep.acwr.map { Fmt.two($0) } ?? "—")
                    Stat(label: "VO2max", value: model.displayVO2.map { Fmt.one($0) } ?? "—")
                }
            }
            Text(rep.formState.title + ". " + rep.formState.note).font(.caption).foregroundStyle(.secondary)
        }
    }

}

/// Плитка с иконкой, значением и подписью
struct Tile: View {
    var icon: String
    var color: Color
    var title: String
    var value: String
    var unit: String = ""
    var note: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(color)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(color)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
            Text(note.isEmpty ? " " : note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// Готовность подробно — открывается с плитки
struct ReadinessView: View {
    @EnvironmentObject var model: AppModel
    var rep: TrainingReport

    private var snap: ReadinessSnapshot? {
        guard let h = model.patchedHistory else { return nil }
        return TrainingEngine.snapshot(at: model.dayDate(model.selectedDay), days: h.days, pmc: rep.pmc)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                DayStrip(compact: true)
                if let s = snap, s.readiness != nil {
                    // сегодня — оценка «сейчас», с учётом тренировок после пробуждения (то же число, что на «Сегодня»)
                    TodayView.readinessCard(model.selectedDay == 7 ? rep.readiness ?? s.readiness : s.readiness)
                    ReadinessTipsCard(tips: ReadinessTip.make(s))
                } else if model.selectedDay == 7 {
                    TodayView.readinessCard(rep.readiness)
                } else {
                    Card { Text(tr("За этот день мало данных для оценки готовности.", "Not enough data for readiness on this day.")).foregroundStyle(.secondary) }
                }
            }
            .padding(16)
        }
        .dayMiniHeader(snap?.readiness.map { tr("готовность ", "readiness ") + "\($0.score)" })
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("Готовность", "Readiness"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Совет, как поднять готовность: от самой слабой составляющей к сильной
struct ReadinessTip: Identifiable {
    var id: String { title }
    var symbol: String
    var color: Color
    var title: String
    var text: String
    var rank: Double

    static func make(_ snap: ReadinessSnapshot) -> [ReadinessTip] {
        var out: [ReadinessTip] = []
        let parts = snap.readiness?.parts ?? []
        func score(_ name: String) -> Double { parts.first { $0.name == name }?.score ?? 100 }

        // Сон
        let sleepS = score(tr("Сон", "Sleep"))
        if sleepS < 75 {
            let last = snap.sleepMin ?? 0
            let debt = snap.debt7
            var t = last > 0 && last < 420
                ? tr("Прошлой ночью \(Fmt.hm(Int(last))). Сегодня ложитесь на 30–60 минут раньше.", "Last night \(Fmt.hm(Int(last))). Go to bed 30–60 minutes earlier tonight.")
                : tr("Ложитесь на 30–60 минут раньше обычного.", "Go to bed 30–60 minutes earlier than usual.")
            if debt >= 60 { t += tr(" Недосып за неделю \(Fmt.hm(Int(debt))): возвращайте его за 2–3 ночи, а не одной.", " Weekly sleep debt is \(Fmt.hm(Int(debt))): pay it back over 2–3 nights, not in one.") }
            t += tr(" За 1–2 часа до сна без экрана, кофеина и тяжёлой еды, в спальне прохладно и темно.", " No screens, caffeine or heavy food 1–2 hours before bed; keep the bedroom cool and dark.")
            out.append(ReadinessTip(symbol: "bed.double.fill", color: .blue, title: tr("Больше сна", "More sleep"), text: t, rank: sleepS))
        }
        // HRV
        let hrvS = score("HRV")
        if hrvS < 70 {
            out.append(ReadinessTip(symbol: "waveform.path.ecg", color: Palette.accent, title: tr("HRV ниже нормы", "HRV below normal"),
                text: tr("Организм ещё восстанавливается. Сегодня отдых или лёгкая тренировка в зоне 1–2. Вечером без алкоголя, пейте больше воды. Перед сном 5 минут медленного дыхания: вдох 4 с, выдох 6 с.",
                         "Your body is still recovering. Rest or an easy zone 1–2 session today. No alcohol tonight and drink more water. Before bed, 5 minutes of slow breathing: 4 s in, 6 s out."),
                rank: hrvS))
        }
        // Пульс покоя
        let rhrS = score(tr("Пульс покоя", "Resting HR"))
        if rhrS < 70 {
            let d = (snap.rhr ?? 0) - (snap.rhrBase ?? snap.rhr ?? 0)
            let pre = d >= 1 ? tr("Пульс покоя на \(Int(d.rounded())) уд/мин выше нормы. ", "Resting HR is \(Int(d.rounded())) bpm above baseline. ") : ""
            out.append(ReadinessTip(symbol: "heart.fill", color: Palette.high, title: tr("Пульс покоя повышен", "Resting HR is up"),
                text: pre + tr("Так бывает от усталости, начала простуды, алкоголя, жары или позднего ужина. Снизьте интенсивность и проверьте самочувствие. Если держится 3 дня и больше, возьмите день отдыха.",
                               "This comes from fatigue, an oncoming cold, alcohol, heat or a late dinner. Lower the intensity and check how you feel. If it lasts 3 days or more, take a rest day."),
                rank: rhrS))
        }
        // Нагрузка
        let loadS = score(tr("Нагрузка", "Training load"))
        if loadS < 70 {
            var t = ""
            if snap.tsb < -10 { t += tr("Свежесть \(Fmt.signed(snap.tsb)): накопилась усталость. 1–2 дня отдыха или лёгкие 30–40 минут. ", "Form is \(Fmt.signed(snap.tsb)): fatigue has built up. Take 1–2 rest days or easy 30–40 minutes. ") }
            if let a = snap.acwr, a > 1.3 { t += tr("Нагрузка за неделю выросла резко (ACWR \(Fmt.two(a))). Добавляйте не больше 10% объёма в неделю.", "Weekly load jumped (ACWR \(Fmt.two(a))). Add no more than 10% volume per week.") }
            if t.isEmpty { t = tr("Чередуйте тяжёлые и лёгкие дни, после интенсивной тренировки нужен лёгкий день.", "Alternate hard and easy days; an intense session needs an easy day after it.") }
            out.append(ReadinessTip(symbol: "figure.run", color: Palette.med, title: tr("Разгрузите нагрузку", "Ease the load"), text: t, rank: loadS))
        }
        // Режим
        if let sd = snap.onsetSD, sd > 45 {
            out.append(ReadinessTip(symbol: "clock.fill", color: .teal, title: tr("Ровный режим", "Steady schedule"),
                text: tr("Время засыпания скачет на ±\(Int(sd.rounded())) мин. Ложитесь и вставайте в одно время, в пределах получаса, и в выходные тоже.",
                         "Your bedtime varies by ±\(Int(sd.rounded())) min. Go to bed and get up at the same time, within half an hour, weekends included."),
                rank: 80))
        }
        out.sort { $0.rank < $1.rank }
        if out.isEmpty {
            out.append(ReadinessTip(symbol: "checkmark.seal.fill", color: Palette.rest, title: tr("Всё в норме", "All good"),
                text: tr("Сохраняйте режим: сон 7–9 часов, ложиться в одно время, тяжёлые тренировки чередовать с лёгкими.",
                         "Keep it up: 7–9 hours of sleep, a regular bedtime, and hard sessions alternated with easy ones."),
                rank: 100))
        }
        return out
    }
}

struct ReadinessTipsCard: View {
    var tips: [ReadinessTip]
    var body: some View {
        Card(title: tr("Как поднять готовность", "How to raise readiness")) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(tips) { t in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: t.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(t.color)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(t.color.opacity(0.15)))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t.title).font(.subheadline.weight(.semibold))
                            Text(t.text).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

/// Кольцо с числом 0–100
struct ScoreRing: View {
    var score: Double
    var label: String
    var color: Color
    var size: CGFloat = 160

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: size * 0.09)
            Circle()
                .trim(from: 0, to: max(0.01, score / 100))
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int(score.rounded()))")
                    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(label).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Вертикальная батарейка с уровнем 0–100
struct BatteryGauge: View {
    var level: Double

    var body: some View {
        GeometryReader { g in
            let cap = g.size.height * 0.07
            let bh = g.size.height - cap
            let lw = max(3, g.size.width * 0.06)
            let inner = bh - lw * 3
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.35))
                    .frame(width: g.size.width * 0.38, height: cap)
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: g.size.width * 0.2, style: .continuous)
                        .stroke(Color.primary.opacity(0.35), lineWidth: lw)
                    RoundedRectangle(cornerRadius: g.size.width * 0.12, style: .continuous)
                        .fill(LinearGradient(colors: [Palette.level(level), Palette.level(level).opacity(0.75)], startPoint: .bottom, endPoint: .top))
                        .frame(height: max(6, inner * CGFloat(min(100, max(0, level)) / 100)))
                        .padding(lw * 1.5)
                }
                .frame(height: bh)
            }
        }
        .animation(.easeInOut, value: level)
        .accessibilityElement()
        .accessibilityLabel(tr("Резерв энергии \(Int(level.rounded())) из 100", "Energy reserve \(Int(level.rounded())) of 100"))
    }
}

/// Мини-кривая уровня за сегодня
struct DaySparkline: View {
    var points: [EnergyPoint]

    var body: some View {
        Chart {
            ForEach(points, id: \.m) { p in
                AreaMark(x: .value("t", p.m), y: .value("v", p.level))
                    .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.3), Palette.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("t", p.m), y: .value("v", p.level))
                    .foregroundStyle(Palette.accent)
                    .interpolationMethod(.monotone)
            }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}
