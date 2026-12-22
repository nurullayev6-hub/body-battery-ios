import SwiftUI

/// Готовность подробно — открывается с плитки
struct ReadinessView: View {
    @EnvironmentObject var model: AppModel
    var rep: TrainingReport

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
                    ReadinessView.readinessCard(model.isToday(model.selectedDay) ? rep.readiness ?? s.readiness : s.readiness)
                    ReadinessTipsCard(tips: ReadinessTip.make(s))
                } else if model.isToday(model.selectedDay) {
                    ReadinessView.readinessCard(rep.readiness)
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
