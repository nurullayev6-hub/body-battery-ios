import SwiftUI
import Charts

/// «Тренды»: HRV, пульс покоя, сон и дыхание за 90 дней относительно личной нормы
struct TrendsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let rep = model.report {
                    MetricCard(title: tr("Вариабельность пульса (HRV)", "Heart rate variability (HRV)"), unit: tr("мс", "ms"),
                               color: Palette.sleep, trend: rep.hrv, digits: 0)
                    MetricCard(title: tr("Пульс покоя", "Resting heart rate"), unit: tr("уд/мин", "bpm"),
                               color: Palette.heart, trend: rep.rhr, digits: 0)
                    MetricCard(title: tr("Сон", "Sleep"), unit: tr("ч", "h"), color: Palette.deep, trend: rep.sleep, digits: 1, goal: 8)
                    sleepSchedule(rep)
                    MetricCard(title: tr("Частота дыхания", "Respiratory rate"), unit: tr("вд/мин", "br/min"),
                               color: Palette.rest, trend: rep.resp, digits: 1)
                    Card(title: tr("Как читать", "How to read")) {
                        Text(tr("Полоса — ваш обычный диапазон за 60 дней (среднее ± 1 стандартное отклонение). Линия — среднее за 7 дней. Важны не отдельные дни, а выход недельной линии из полосы.",
                                "The band is your usual 60-day range (mean ± 1 standard deviation). The line is the 7-day average. Single days matter less than the weekly line leaving the band."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Card {
                        HStack(spacing: 12) {
                            if model.historyLoading { ProgressView() }
                            Text(tr("Загружаю данные за 90 дней…", "Loading 90 days of data…")).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("Тренды", "Trends"))
        .toolbar { SettingsButton() }
        .refreshable { await model.refresh() }
    }

    private func sleepSchedule(_ rep: TrainingReport) -> some View {
        Card(title: tr("Режим сна, 14 дней", "Sleep schedule, 14 days")) {
            HStack {
                Stat(label: tr("Засыпание в среднем", "Average bedtime"), value: rep.onsetMean.map { clock(fromSixPM: $0) } ?? "—")
                Stat(label: tr("Разброс", "Variation"), value: rep.onsetSD.map { "±" + Fmt.hm(Int($0.rounded())) } ?? "—")
                Stat(label: tr("Недосып за 7 дней", "7-day sleep debt"), value: Fmt.hm(Int(rep.sleepDebt7.rounded())),
                     color: rep.sleepDebt7 > 420 ? Palette.high : .primary)
            }
            Text(tr("Недосып — сколько не хватило до 8 часов за последнюю неделю.", "Sleep debt is how far short of 8 hours a night you were last week."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func clock(fromSixPM m: Double) -> String {
        let t = (Int(m.rounded()) + 18 * 60) % (24 * 60)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct MetricCard: View {
    var title: String
    var unit: String
    var color: Color
    var trend: MetricTrend
    var digits: Int
    var goal: Double? = nil

    private func f(_ v: Double?) -> String {
        guard let v else { return "—" }
        return digits == 0 ? "\(Int(v.rounded()))" : Fmt.one(v)
    }

    private var rolling: [(date: Date, value: Double)] {
        let s = trend.series
        return s.indices.map { i -> (date: Date, value: Double) in
            let from = s[i].date.addingTimeInterval(-6.5 * 86400)
            let w = s[...i].filter { $0.date >= from }.map(\.value)
            return (date: s[i].date, value: mean(w))
        }
    }

    var body: some View {
        Card(title: title) {
            HStack {
                Stat(label: tr("Последнее", "Latest"), value: f(trend.latest), unit: unit, color: color)
                Stat(label: tr("7 дней", "7 days"), value: f(trend.avg7), unit: unit)
                Stat(label: tr("30 дней", "30 days"), value: f(trend.avg30), unit: unit)
            }
            if trend.series.count >= 3 {
                Chart {
                    if let b = trend.baseline, let sd = trend.sd, let first = trend.series.first?.date, let last = trend.series.last?.date {
                        RectangleMark(xStart: .value("с", first), xEnd: .value("по", last),
                                      yStart: .value("н", b - sd), yEnd: .value("в", b + sd))
                            .foregroundStyle(color.opacity(0.12))
                    }
                    ForEach(trend.series, id: \.date) { p in
                        PointMark(x: .value("Дата", p.date, unit: .day), y: .value("Значение", p.value))
                            .symbolSize(14)
                            .foregroundStyle(color.opacity(0.45))
                    }
                    ForEach(rolling, id: \.date) { p in
                        LineMark(x: .value("Дата", p.date, unit: .day), y: .value("Среднее", p.value))
                            .foregroundStyle(color)
                            .interpolationMethod(.monotone)
                    }
                    if let goal {
                        RuleMark(y: .value("Цель", goal)).lineStyle(StrokeStyle(dash: [4])).foregroundStyle(.secondary)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 170)
            }
            Text(verdictText).font(.caption).foregroundStyle(trend.verdict < 0 ? Palette.high : .secondary)
        }
    }

    private var verdictText: String {
        guard let c = trend.change else { return tr("Мало данных для сравнения.", "Not enough data to compare.") }
        let delta = (c >= 0 ? "+" : "−") + f(abs(c)) + " " + unit
        switch trend.verdict {
        case 1: return tr("Неделя лучше месяца: ", "Week better than month: ") + delta
        case -1: return tr("Неделя хуже месяца: ", "Week worse than month: ") + delta
        default: return tr("Стабильно: ", "Stable: ") + delta + tr(" к среднему за 30 дней", " vs 30-day average")
        }
    }
}
