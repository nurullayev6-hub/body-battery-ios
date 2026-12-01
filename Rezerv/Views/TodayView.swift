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
                    readinessCard(rep)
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
                more
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("Сегодня", "Today"))
        .toolbar { SettingsButton() }
        .refreshable { await model.refresh() }
    }

    /// Батарейка резерва энергии — главный показатель, как карточка Body Battery в Garmin
    @ViewBuilder private var batteryCard: some View {
        if let s = model.summary(day: 7) {
            NavigationLink { EnergyView() } label: {
                Card {
                    HStack(alignment: .center, spacing: 16) {
                        BatteryGauge(level: s.current)
                            .frame(width: 74, height: 128)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("Резерв энергии", "Energy reserve")).font(.subheadline).foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(Int(s.current.rounded()))")
                                    .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(Palette.level(s.current))
                                Text(tr("из 100", "of 100")).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(levelWord(s.current)).font(.subheadline.weight(.semibold))
                            HStack(spacing: 12) {
                                Label(Fmt.signed(s.charged), systemImage: "arrow.up").foregroundStyle(Palette.rest)
                                Label(Fmt.signed(s.drained), systemImage: "arrow.down").foregroundStyle(Palette.high)
                            }
                            .font(.caption.weight(.semibold)).monospacedDigit()
                            DaySparkline(points: s.points).frame(height: 34)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func readinessCard(_ rep: TrainingReport) -> some View {
        Card {
            if let r = rep.readiness {
                VStack(spacing: 14) {
                    ScoreRing(score: Double(r.score), label: tr("готовность", "readiness"), color: Palette.level(Double(r.score)), size: 170)
                        .frame(maxWidth: .infinity)
                    Text(r.title).font(.title3.weight(.semibold))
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
        Card(title: tr("Ключевые показатели", "Key numbers")) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Stat(label: "HRV", value: rep.hrv.latest.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("мс", "ms"), color: Palette.sleep)
                    Stat(label: tr("Пульс покоя", "Resting HR"), value: rep.rhr.latest.map { "\(Int($0.rounded()))" } ?? "—", unit: tr("уд/мин", "bpm"), color: Palette.heart)
                }
                GridRow {
                    Stat(label: tr("Сон", "Sleep"), value: rep.sleep.latest.map { Fmt.one($0) } ?? "—", unit: tr("ч", "h"))
                    Stat(label: tr("Резерв", "Reserve"), value: model.currentLevel.map { "\(Int($0.rounded()))" } ?? "—",
                         color: model.currentLevel.map { Palette.level($0) } ?? .primary)
                }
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

    private var more: some View {
        Card {
            VStack(spacing: 0) {
                link(tr("Резерв энергии", "Energy reserve"), "bolt.fill", Palette.accent) { EnergyView() }
                Divider().padding(.leading, 44)
                link(tr("Сон", "Sleep"), "bed.double.fill", Palette.sleep) { SleepView() }
                Divider().padding(.leading, 44)
                link(tr("Пульс", "Heart"), "heart.fill", Palette.heart) { HeartView() }
            }
        }
    }

    private func link<D: View>(_ title: String, _ icon: String, _ c: Color, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { dest() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.white).frame(width: 32, height: 32).background(Circle().fill(c))
                Text(title).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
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
