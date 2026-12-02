import SwiftUI
import Charts

/// «Тренды»: HRV, пульс покоя, сон и дыхание за год относительно личной нормы
struct TrendsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let rep = model.report {
                    MetricCard(title: tr("Вариабельность пульса (HRV)", "Heart rate variability (HRV)"), unit: tr("мс", "ms"),
                               color: Palette.sleep, trend: rep.hrv, digits: 0, dayPoints: model.hrvToday)
                    MetricCard(title: tr("Пульс покоя", "Resting heart rate"), unit: tr("уд/мин", "bpm"),
                               color: Palette.heart, trend: rep.rhr, digits: 0)
                    MetricCard(title: tr("Сон", "Sleep"), unit: tr("ч", "h"), color: Palette.deep, trend: rep.sleep, digits: 1, goal: 8, style: .bar)
                    sleepSchedule(rep)
                    MetricCard(title: tr("Частота дыхания", "Respiratory rate"), unit: tr("вд/мин", "br/min"),
                               color: Palette.rest, trend: rep.resp, digits: 1)
                    Card(title: tr("Как читать", "How to read")) {
                        Text(tr("Переключайте период: Д — замеры за сегодня, Н и М — по дням, 6М — средние за неделю, Г — средние за месяц. Нажмите на график и ведите пальцем, чтобы увидеть значение и дату. Полоса — ваш обычный диапазон за 60 дней (среднее ± 1 стандартное отклонение): важны не отдельные дни, а долгий выход из полосы.",
                                "Switch the period: D is today's readings, W and M are daily, 6M shows weekly averages, Y monthly averages. Touch and drag on a chart to see the value and date. The band is your usual 60-day range (mean ± 1 standard deviation): single days matter less than a long stretch outside it."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Card {
                        HStack(spacing: 12) {
                            if model.historyLoading { ProgressView() }
                            Text(tr("Загружаю данные за год…", "Loading a year of data…")).foregroundStyle(.secondary)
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
        .refreshable { await model.refresh(force: true) }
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
    var style: PeriodChart.Style = .line
    var dayPoints: [SeriesPoint] = []

    private func f(_ v: Double?) -> String {
        guard let v else { return "—" }
        return digits == 0 ? "\(Int(v.rounded()))" : Fmt.one(v)
    }

    var body: some View {
        Card(title: title) {
            HStack {
                Stat(label: tr("Последнее", "Latest"), value: f(trend.latest), unit: unit, color: color)
                Stat(label: tr("7 дней", "7 days"), value: f(trend.avg7), unit: unit)
                Stat(label: tr("30 дней", "30 days"), value: f(trend.avg30), unit: unit)
            }
            PeriodChart(unit: unit, color: color, digits: digits, style: style, initial: .month,
                        daily: trend.points, dayPoints: dayPoints, band: trend.band, goal: goal)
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
