import Foundation

/// Тренировочная аналитика на общеизвестных открытых моделях спортивной науки:
/// • TRIMP Банистера (1991) и hrTSS — нагрузка тренировки по пульсу;
/// • модель «импульс–отклик» (Banister, 1975; PMC Коггана): форма CTL (42 дня), усталость ATL (7 дней), свежесть TSB;
/// • ACWR — соотношение острой и хронической нагрузки (Gabbett, 2016);
/// • монотонность и напряжение (Foster, 1998);
/// • распределение интенсивности по трём зонам и индекс поляризации (Seiler, 2010; Treff, 2019);
/// • HRV в логарифмах относительно личной нормы (Plews, 2013);
/// • прогнозы на дистанции: VDOT Дэниелса и формула Ригеля (1981).
/// Собственная реализация, без чужого кода и закрытых алгоритмов.

// MARK: - Результаты

struct DayLoad: Identifiable {
    var id: Date { date }
    var date: Date
    var load: Double
    var ctl: Double
    var atl: Double
    var tsb: Double
}

struct WorkoutLoad: Identifiable {
    var id: UUID { w.id }
    var w: LoadWorkout
    var trimp: Double
    var load: Double          // hrTSS: 100 = час на пороге
    var avgHR: Int
    var zones3: [Double]      // минуты: легко / средне / тяжело
}

struct SportShare: Identifiable {
    var id: SportGroup { group }
    var group: SportGroup
    var load: Double
    var minutes: Int
    var count: Int
}

struct IntensityDistribution {
    var minutes: [Double]     // легко / средне / тяжело
    var total: Double { minutes.reduce(0, +) }
    var fractions: [Double] { total > 0 ? minutes.map { $0 / total } : [0, 0, 0] }
    var pi: Double?
    var model: String
    var advice: String
}

struct WeekLoad: Identifiable {
    var id: Date { start }
    var start: Date
    var load: Double
    var minutes: Int
}

struct MetricTrend {
    var series: [(date: Date, value: Double)]
    var latest: Double?
    var avg7: Double?
    var avg30: Double?
    var baseline: Double?
    var sd: Double?
    var higherIsBetter: Bool

    var change: Double? { avg7.flatMap { a in avg30.map { a - $0 } } }
    /// −1 хуже нормы, 0 в норме, +1 лучше
    var verdict: Int {
        guard let c = change, let s = sd, s > 0 else { return 0 }
        let z = c / s
        if abs(z) < 0.5 { return 0 }
        return (z > 0) == higherIsBetter ? 1 : -1
    }
}

struct ReadinessPart: Identifiable {
    var id: String { name }
    var name: String
    var score: Double
    var weight: Double
    var note: String
}

struct ReadinessSnapshot {
    var readiness: Readiness?
    var sleepMin: Double?
    var debt7: Double
    var rhr: Double?
    var rhrBase: Double?
    var tsb: Double
    var acwr: Double?
    var onsetSD: Double?
}

struct Readiness {
    var score: Int
    var parts: [ReadinessPart]
    var title: String
    var advice: String
    /// Утренняя оценка (после сна, до сегодняшних тренировок). nil — если сегодня нагрузки ещё не было.
    var morning: Int? = nil
    /// Сколько баллов сейчас отнимают тренировки после пробуждения (тают примерно за сутки)
    var todayPenalty: Double = 0
    /// Примерно через сколько часов нагрузка сегодняшних тренировок почти растает (< 3 баллов)
    var recoveryHours: Double? = nil
}

enum Severity: Int { case info, warn, alert }

struct Anomaly: Identifiable {
    var id: String { title }
    var severity: Severity
    var symbol: String
    var title: String
    var detail: String
}

struct EfficiencyPoint: Identifiable {
    var id: Date { date }
    var date: Date
    var ef: Double            // метров в минуту на удар пульса
    var decoupling: Double?   // %, дрейф пульса относительно темпа во второй половине
    var km: Double
}

struct RacePrediction: Identifiable {
    var id: Double { meters }
    var name: String
    var meters: Double
    var daniels: Double?      // мин, эквивалент Дэниелса по VDOT лучшей пробежки
    var riegel: Double?       // мин, по лучшей пробежке
}

struct BestEffort {
    var date: Date
    var meters: Double
    var minutes: Double
    var vdot: Double
    /// Отрезок внутри более длинной пробежки, а не вся пробежка
    var segment = false
}

struct TrainingReport {
    var pmc: [DayLoad]
    var workouts: [WorkoutLoad]
    var ctl: Double, atl: Double, tsb: Double, ramp: Double
    var acute7: Double, chronic28: Double
    var acwr: Double?
    var monotony: Double?
    var strain: Double
    var weeks: [WeekLoad]
    var sports: [SportShare]
    var intensity: IntensityDistribution
    var readiness: Readiness?
    var anomalies: [Anomaly]
    var hrv: MetricTrend, rhr: MetricTrend, sleep: MetricTrend, resp: MetricTrend
    var onsetMean: Double?, onsetSD: Double?
    var sleepDebt7: Double
    var efficiency: [EfficiencyPoint]
    var best: BestEffort?
    var races: [RacePrediction]
    /// Честный диапазон на марафон по длинной пробежке, мин (обе формулы обещают слишком быстро)
    var marathon: ClosedRange<Double>?
    var noHRCount: Int

    var formState: (title: String, note: String) { TrainingEngine.formState(tsb) }
}

// MARK: - Расчёт

enum TrainingEngine {
    static let ctlDays = 42.0, atlDays = 7.0
    static let sleepNeed = 480.0

    /// TRIMP Банистера за минуту: x — доля резерва пульса
    static func banister(_ x: Double, female: Bool) -> Double {
        female ? x * 0.86 * exp(1.67 * x) : x * 0.64 * exp(1.92 * x)
    }

    /// Три зоны из пульсовых зон Фрила от порога: легко — Z1–Z2 (< 89% LTHR), средне — Z3 (89–94%), тяжело — Z4+ (> 94%)
    static func zone3(_ hr: Double, threshold: Double) -> Int {
        hr < 0.89 * threshold ? 0 : hr <= 0.94 * threshold ? 1 : 2
    }

    static func workoutLoad(_ w: LoadWorkout, profile P: Profile) -> WorkoutLoad {
        var trimp = 0.0, hrs: [Double] = []
        var z = [0.0, 0.0, 0.0]
        for h in w.hr where h > 0 {
            let v = Double(h)
            hrs.append(v)
            trimp += banister(clamp((v - P.restingHR) / P.hrReserve, 0, 1), female: P.female)
            z[zone3(v, threshold: P.thresholdHR)] += 1
        }
        // часы не записали пульс: нагрузка по длительности со средней интенсивностью (раньше такая тренировка считалась нулевой)
        if hrs.isEmpty {
            let x = w.group == .walk ? EnergyConfig.noHRWalk : EnergyConfig.noHRWorkout
            trimp = Double(w.minutes) * banister(x, female: P.female)
        }
        let xLT = clamp((P.thresholdHR - P.restingHR) / P.hrReserve, 0.3, 1)
        let hourAtLT = 60 * banister(xLT, female: P.female)
        return WorkoutLoad(w: w, trimp: trimp, load: hourAtLT > 0 ? trimp / hourAtLT * 100 : 0,
                           avgHR: Int(mean(hrs).rounded()), zones3: z)
    }

    static func danielsPct(_ t: Double) -> Double {
        0.8 + 0.1894393 * exp(-0.012778 * t) + 0.2989558 * exp(-0.1932605 * t)
    }

    static func vdot(meters: Double, minutes: Double) -> Double {
        vo2ForSpeed(meters / minutes) / danielsPct(minutes)
    }

    /// Самое быстрое прохождение дистанции внутри пробежки, мин. Время идёт по часам, с паузами.
    static func bestSegment(_ st: [WorkoutPoint], meters: Double) -> Double? {
        guard let total = st.last?.distance, total >= meters else { return nil }
        var best: Double? = nil, i = 0
        for j in st.indices {
            // самое позднее начало, при котором до конца минуты j набирается вся дистанция
            while i < j && st[j].distance - st[i].distance >= meters { i += 1 }
            let before = i > 0 ? st[i - 1].distance : 0
            let covered = st[j].distance - before
            guard covered >= meters else { continue }
            let first = st[i].distance - before
            let extra = first > 0 ? min(1, (covered - meters) / first) : 0
            let t = Double(j - i + 1) - extra
            if best == nil || t < best! { best = t }
        }
        return best
    }

    static func formState(_ tsb: Double) -> (title: String, note: String) {
        if tsb > 25 { return (tr("Детренированность", "Detraining"), tr("Нагрузки давно мало, форма снижается.", "Load has been low for a while, fitness is fading.")) }
        if tsb > 5 { return (tr("Свежесть", "Fresh"), tr("Хорошее состояние для старта или теста.", "Good state for a race or a test.")) }
        if tsb >= -10 { return (tr("Нейтрально", "Neutral"), tr("Нагрузка и восстановление в равновесии.", "Load and recovery are balanced.")) }
        if tsb >= -30 { return (tr("Продуктивная нагрузка", "Productive"), tr("Форма растёт. Следите за сном и самочувствием.", "Fitness is building. Watch sleep and how you feel.")) }
        return (tr("Перегрузка", "Overreaching"), tr("Усталость сильно выше формы. Нужны лёгкие дни.", "Fatigue is far above fitness. Take easy days."))
    }

    private static func stats(_ v: [Double]) -> (mean: Double, sd: Double)? {
        guard v.count >= 2 else { return nil }
        let m = mean(v)
        let sd = sqrt(v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1))
        return (m, sd)
    }

    private static func trend(_ days: [DailyHealth], _ get: (DailyHealth) -> Double?, higherIsBetter: Bool) -> MetricTrend {
        let vals: [Double?] = days.map { get($0) }
        var series: [(date: Date, value: Double)] = []
        for (d, v) in zip(days, vals) { if let v { series.append((date: d.date, value: v)) } }
        let n = days.count
        func avg(_ r: Range<Int>) -> Double? {
            let v = vals[max(0, r.lowerBound)..<min(n, r.upperBound)].compactMap { $0 }
            return v.isEmpty ? nil : mean(v)
        }
        let base = vals.suffix(61).dropLast().compactMap { $0 }
        let st = base.count >= 10 ? stats(base) : nil
        return MetricTrend(series: series, latest: series.last?.value, avg7: avg((n - 7)..<n), avg30: avg((n - 30)..<n),
                           baseline: st?.mean, sd: st?.sd, higherIsBetter: higherIsBetter)
    }

    static func compute(_ h: TrainingHistory, runs: [WorkoutRecord], profile P: Profile, vo2: Double?, now: Date = Date()) -> TrainingReport {
        let cal = Calendar.current
        let nW = TrainingHistory.workoutDays
        let start = cal.date(byAdding: .day, value: -(nW - 1), to: h.today)!
        func idx(_ d: Date) -> Int { cal.dateComponents([.day], from: start, to: cal.startOfDay(for: d)).day ?? -1 }

        let wl = h.workouts.map { workoutLoad($0, profile: P) }
        var daily = [Double](repeating: 0, count: nW)
        for x in wl { let k = idx(x.w.start); if k >= 0 && k < nW { daily[k] += x.load } }

        // PMC
        var pmc: [DayLoad] = []
        var ctl = 0.0, atl = 0.0
        let kc = 1 - exp(-1 / ctlDays), ka = 1 - exp(-1 / atlDays)
        for k in 0..<nW {
            let tsb = ctl - atl
            ctl += (daily[k] - ctl) * kc
            atl += (daily[k] - atl) * ka
            pmc.append(DayLoad(date: cal.date(byAdding: .day, value: k, to: start)!, load: daily[k], ctl: ctl, atl: atl, tsb: tsb))
        }
        let last = pmc[nW - 1]
        let ramp = last.ctl - pmc[nW - 8].ctl

        // ACWR, монотонность
        let l7 = Array(daily.suffix(7)), l28 = Array(daily.suffix(28))
        let acute = mean(l7), chronic = mean(l28)
        let acwr: Double? = chronic >= 5 ? acute / chronic : nil
        var monotony: Double? = nil
        if let s = stats(l7), s.sd > 0, s.mean > 0 { monotony = s.mean / s.sd }
        let strain = l7.reduce(0, +) * (monotony ?? 1)

        // Недели (скользящие блоки по 7 дней, последний кончается сегодня)
        var weeks: [WeekLoad] = []
        for i in (0..<12).reversed() {
            let hi = nW - 7 * i, lo = hi - 7
            guard lo >= 0 else { continue }
            let from = pmc[lo].date, to = cal.date(byAdding: .day, value: 7, to: from)!
            let mins = wl.filter { $0.w.start >= from && $0.w.start < to }.reduce(0) { $0 + $1.w.minutes }
            weeks.append(WeekLoad(start: from, load: daily[lo..<hi].reduce(0, +), minutes: mins))
        }

        // Вид спорта и интенсивность за 28 дней
        let from28 = cal.date(byAdding: .day, value: -27, to: h.today)!
        let recent = wl.filter { $0.w.start >= from28 }
        var sportMap: [SportGroup: SportShare] = [:]
        for x in recent {
            var s = sportMap[x.w.group] ?? SportShare(group: x.w.group, load: 0, minutes: 0, count: 0)
            s.load += x.load; s.minutes += x.w.minutes; s.count += 1
            sportMap[x.w.group] = s
        }
        let sports = sportMap.values.sorted { $0.load > $1.load }
        var z3 = [0.0, 0.0, 0.0]
        for x in recent where x.w.group != .walk { for i in 0..<3 { z3[i] += x.zones3[i] } }
        let intensity = distribution(z3)

        // Показатели здоровья
        let days = settled(h.days, now: now)
        let hrv = trend(days, { $0.hrv }, higherIsBetter: true)
        let rhr = trend(days, { $0.rhr }, higherIsBetter: false)
        let sleep = trend(days, { $0.sleepMin.map { $0 / 60 } }, higherIsBetter: true)
        let resp = trend(days, { $0.resp }, higherIsBetter: false)

        let onsets = days.suffix(14).compactMap(\.sleepOnset)
        let onsetSt = onsets.count >= 5 ? stats(onsets) : nil
        let sl7 = days.suffix(7).compactMap(\.sleepMin)
        let debt7 = sl7.isEmpty ? 0 : mean(sl7.map { max(0, sleepNeed - $0) }) * 7

        // готовность «сейчас»: утренняя оценка минус свежая нагрузка сегодняшних тренировок
        let readiness = self.readinessNow(days: days, pmc: pmc, workouts: wl, now: now)
        let anomalies = self.anomalies(days: days, tsb: last.tsb, acwr: acwr, chronic: chronic, ramp: ramp,
                                       monotony: monotony, debt7: debt7, onsetSD: onsetSt?.sd)

        // Аэробная эффективность по пробежкам (поток скорости есть у пробежек за 90 дней)
        var eff: [EfficiencyPoint] = []
        for r in runs {
            let st = r.stream.dropFirst(10).filter { ($0.hr ?? 0) > 0 && $0.speed > 1.5 }
            guard st.count >= 15 else { continue }
            func ef(_ s: ArraySlice<WorkoutPoint>) -> Double {
                let hr = mean(s.compactMap(\.hr)), sp = mean(s.map(\.speed)) * 60
                return hr > 0 ? sp / hr : 0
            }
            let all = ArraySlice(st), half = st.count / 2
            let e1 = ef(all.prefix(half)), e2 = ef(all.suffix(st.count - half))
            eff.append(EfficiencyPoint(date: r.startDate, ef: ef(all),
                                       decoupling: e1 > 0 ? (e1 - e2) / e1 * 100 : nil,
                                       km: (r.stream.last?.distance ?? 0) / 1000))
        }
        eff.sort { $0.date < $1.date }

        // Лучший результат за 90 дней (по VDOT): целые пробежки и лучшие отрезки 5 и 10 км внутри них
        let from90 = cal.date(byAdding: .day, value: -89, to: h.today)!
        var best: BestEffort? = nil, long: BestEffort? = nil
        func consider(_ e: BestEffort) {
            guard e.vdot > 20 && e.vdot < 85 else { return }
            if best == nil || e.vdot > best!.vdot { best = e }
            if !e.segment && e.meters >= 15000 && (long == nil || e.vdot > long!.vdot) { long = e }
        }
        for x in h.workouts where x.group == .run && x.start >= from90 && x.distance >= 3000 {
            let m = Double(x.minutes)
            consider(BestEffort(date: x.start, meters: x.distance, minutes: m, vdot: vdot(meters: x.distance, minutes: m)))
        }
        for r in runs where r.startDate >= from90 {
            for d in [5000.0, 10000.0] {
                guard let m = bestSegment(r.stream, meters: d) else { continue }
                consider(BestEffort(date: r.startDate, meters: d, minutes: m, vdot: vdot(meters: d, minutes: m), segment: true))
            }
        }
        let half = 21097.5
        let races: [RacePrediction] = [(5000.0, tr("5 км", "5 km")), (10000, tr("10 км", "10 km")),
                                       (half, tr("Полумарафон", "Half marathon")), (42195, tr("Марафон", "Marathon"))].map { d in
            // полумарафон и марафон — по настоящему длинному забегу, если он есть, а не по отрезку на 5 км
            let e = d.0 >= half ? long ?? best : best
            return RacePrediction(name: d.1, meters: d.0,
                                  daniels: e.map { VO2Engine.raceTime(vo2max: $0.vdot, meters: d.0) },
                                  riegel: e.map { $0.minutes * pow(d.0 / $0.meters, 1.06) })
        }
        let marathon: ClosedRange<Double>? = long.map {
            let t = $0.minutes * pow(half / $0.meters, 1.06) * 2.0849
            return t...(t + 12)
        }

        return TrainingReport(pmc: pmc, workouts: Array(wl.reversed()), ctl: last.ctl, atl: last.atl, tsb: last.tsb, ramp: ramp,
                              acute7: acute, chronic28: chronic, acwr: acwr, monotony: monotony, strain: strain,
                              weeks: weeks, sports: sports, intensity: intensity, readiness: readiness, anomalies: anomalies,
                              hrv: hrv, rhr: rhr, sleep: sleep, resp: resp,
                              onsetMean: onsetSt?.mean, onsetSD: onsetSt?.sd, sleepDebt7: debt7,
                              efficiency: eff, best: best, races: races, marathon: marathon,
                              noHRCount: h.workouts.filter { !$0.hasHR && $0.start >= from28 }.count)
    }

    // MARK: Интенсивность

    static func distribution(_ z: [Double]) -> IntensityDistribution {
        let total = z.reduce(0, +)
        guard total >= 30 else {
            return IntensityDistribution(minutes: z, pi: nil, model: tr("Мало данных", "Not enough data"),
                                         advice: tr("Нужно хотя бы 30 минут тренировок с пульсом за 4 недели.", "Needs at least 30 minutes of workouts with heart rate in 4 weeks."))
        }
        let f = z.map { $0 / total }
        let pi: Double? = f[2] > 0 ? log10(f[0] / max(f[1], 0.01) * f[2] * 100) : nil
        let model: String, advice: String
        if f[0] >= 0.9 {
            model = tr("Базовая", "Base")
            advice = tr("Почти всё легко. Для роста VO2max добавьте 1 интервальную тренировку в неделю.", "Almost everything is easy. Add one interval session a week to raise VO2max.")
        } else if let p = pi, p > 2, f[2] > f[1], f[0] > f[2] {
            model = tr("Поляризованная", "Polarized")
            advice = tr("Классическая схема выносливости: много легко, немного тяжело, мало «середины».", "Classic endurance pattern: lots of easy, some hard, little in between.")
        } else if f[0] > f[1] && f[1] >= f[2] {
            model = tr("Пирамидальная", "Pyramidal")
            advice = tr("Рабочая схема. Чтобы сместить к поляризованной, часть темповых заменить на лёгкие и интервалы.", "Solid pattern. To polarize, swap some tempo work for easy runs and intervals.")
        } else if f[1] >= f[0] || f[1] > 0.35 {
            model = tr("Пороговая", "Threshold")
            advice = tr("Слишком много средней интенсивности. Легкие дни делайте по-настоящему лёгкими.", "Too much moderate intensity. Keep easy days truly easy.")
        } else {
            model = tr("Высокоинтенсивная", "High intensity")
            advice = tr("Много тяжёлой работы. Добавьте лёгкий объём, чтобы восстанавливаться.", "Lots of hard work. Add easy volume to recover.")
        }
        return IntensityDistribution(minutes: z, pi: pi, model: model, advice: advice)
    }

    // MARK: Готовность

    /// Apple уточняет пульс покоя в течение дня, и утренняя цифра бывает сырой (59 при ночном пульсе 51).
    /// До конца дня: если дневной замер выше ночного больше чем на 4, а ночь была в вашей норме, берём ночной.
    static func settled(_ days: [DailyHealth], now: Date) -> [DailyHealth] {
        guard let d = days.last, Calendar.current.isDate(d.date, inSameDayAs: now),
              let r = d.rhr, let n = d.hrNight, r > n + 4 else { return days }
        let base = days.dropLast().suffix(30).compactMap(\.rhr)
        guard base.count >= 10, let st = stats(base), n <= st.mean + st.sd else { return days }
        var out = days
        out[out.count - 1].rhr = n
        return out
    }

    /// Последнее значение не старше 2 дней и база из предыдущих 60 дней
    private static func latestAndBase(_ days: [DailyHealth], _ get: (DailyHealth) -> Double?) -> (Double, [Double])? {
        let n = days.count
        guard let i = (max(0, n - 2)..<n).reversed().first(where: { get(days[$0]) != nil }) else { return nil }
        var base: [Double] = []
        for d in days[max(0, i - 60)..<i] { if let v = get(d) { base.append(v) } }
        return (get(days[i])!, base)
    }

    /// Готовность и её входные данные на выбранный день (для просмотра прошлых дней)
    static func snapshot(at date: Date, days raw: [DailyHealth], pmc: [DayLoad], now: Date = Date()) -> ReadinessSnapshot? {
        let cal = Calendar.current
        let days = settled(raw, now: now)
        let d0 = cal.startOfDay(for: date)
        let slice = days.filter { cal.startOfDay(for: $0.date) <= d0 }
        guard let lastDay = slice.last, cal.dateComponents([.day], from: cal.startOfDay(for: lastDay.date), to: d0).day ?? 99 <= 1 else { return nil }
        let pm = pmc.filter { cal.startOfDay(for: $0.date) <= d0 }
        let tsb = pm.last?.tsb ?? 0
        let loads = pm.map(\.load)
        let acute = mean(Array(loads.suffix(7))), chronic = mean(Array(loads.suffix(28)))
        let acwr: Double? = chronic >= 5 ? acute / chronic : nil
        let sl7 = slice.suffix(7).compactMap(\.sleepMin)
        let debt7 = sl7.isEmpty ? 0 : mean(sl7.map { max(0, sleepNeed - $0) }) * 7
        let onsets = slice.suffix(14).compactMap(\.sleepOnset)
        let onsetSD = onsets.count >= 5 ? stats(onsets)?.sd : nil
        let rhrBase = slice.dropLast().suffix(60).compactMap(\.rhr)
        return ReadinessSnapshot(readiness: readiness(days: slice, tsb: tsb, acwr: acwr, debt7: debt7),
                                 sleepMin: lastDay.sleepMin, debt7: debt7,
                                 rhr: lastDay.rhr, rhrBase: rhrBase.count >= 10 ? mean(rhrBase) : nil,
                                 tsb: tsb, acwr: acwr, onsetSD: onsetSD)
    }

    // MARK: Готовность «сейчас» (меняется в течение дня)

    /// Постоянная времени «таяния» нагрузки тренировки, ч: через сутки остаётся ~30%
    static let fatigueTau = 20.0
    /// Сколько баллов готовности сразу после тренировки отнимает 100 hrTSS (час на пороге)
    static let fatiguePer100 = 30.0

    /// Готовность с учётом тренировок после пробуждения. Утренняя оценка (сон, HRV, пульс покоя, свежесть)
    /// уменьшается на нагрузку сегодняшних тренировок, которая тает экспоненциально (как «время восстановления» у Garmin).
    /// После полуночи, пока нет нового сна, базой остаётся вчерашнее утро — вечерняя тренировка продолжает «таять» ночью.
    /// Вчерашние тренировки в штраф не входят: после нового сна они уже учтены в свежести (TSB).
    static func readinessNow(days raw: [DailyHealth], pmc: [DayLoad], workouts: [WorkoutLoad], now: Date) -> Readiness? {
        let cal = Calendar.current
        let days = settled(raw, now: now)
        guard !days.isEmpty else { return nil }
        // сегодня ещё нет сна (ночь не закончилась) — база: последний день со сном
        var baseDays = days
        if days.last?.sleepMin == nil, days.count > 1, days[days.count - 2].sleepMin != nil { baseDays.removeLast() }
        guard let baseDay = baseDays.last else { return nil }
        let d0 = cal.startOfDay(for: baseDay.date)
        let pm = pmc.filter { cal.startOfDay(for: $0.date) <= d0 }
        // свежесть на утро дня-базы (TSB в pmc — до нагрузки этого дня)
        let tsb = pm.last?.tsb ?? 0
        let loads = pm.dropLast().map(\.load)
        let acute = mean(Array(loads.suffix(7))), chronic = mean(Array(loads.suffix(28)))
        let acwr: Double? = chronic >= 5 ? acute / chronic : nil
        let sl7 = baseDays.suffix(7).compactMap(\.sleepMin)
        let debt7 = sl7.isEmpty ? 0 : mean(sl7.map { max(0, sleepNeed - $0) }) * 7
        guard var r = readiness(days: baseDays, tsb: tsb, acwr: acwr, debt7: debt7) else { return nil }

        // пробуждение в день-базу; если неизвестно — 6:00
        let wake: Date = baseDay.sleepWake.map { cal.date(byAdding: .hour, value: -6, to: d0)!.addingTimeInterval($0 * 60) }
            ?? d0.addingTimeInterval(6 * 3600)
        var penalty = 0.0, todayLoad = 0.0
        for x in workouts {
            let end = x.w.start.addingTimeInterval(Double(x.w.minutes) * 60)
            guard x.w.start >= wake.addingTimeInterval(-30 * 60), x.w.start <= now else { continue }
            let h = max(0, now.timeIntervalSince(min(end, now)) / 3600)
            penalty += fatiguePer100 * x.load / 100 * exp(-h / fatigueTau)
            todayLoad += x.load
        }
        penalty = min(penalty, 70)
        guard penalty >= 1 else { return r }
        let morning = r.score
        r.morning = morning
        r.todayPenalty = penalty
        r.recoveryHours = penalty > 3 ? fatigueTau * log(penalty / 3) : 0
        r.score = max(0, Int((Double(morning) - penalty).rounded()))
        let ta = titleAdvice(r.score)
        r.title = ta.0
        r.advice = ta.1
        let hrs = Int((r.recoveryHours ?? 0).rounded())
        r.parts.append(ReadinessPart(name: tr("Нагрузка сегодня", "Today's load"), score: max(0, 100 - penalty * 100 / 70), weight: 0,
            note: tr("−\(Int(penalty.rounded())) от утренних \(morning): тренировки после пробуждения (hrTSS \(Int(todayLoad.rounded()))), почти восстановишься через ~\(hrs) ч",
                     "−\(Int(penalty.rounded())) from this morning's \(morning): workouts since waking (hrTSS \(Int(todayLoad.rounded()))), mostly recovered in ~\(hrs) h")))
        return r
    }

    static func titleAdvice(_ s: Int) -> (String, String) {
        switch s {
        case 80...: return (tr("Высокая готовность", "High readiness"), tr("Подходящий день для интервалов, темпа или длинной тренировки.", "A good day for intervals, tempo or a long session."))
        case 65..<80: return (tr("Хорошая готовность", "Good readiness"), tr("Тренировка по плану. Интенсивность — по самочувствию.", "Train as planned. Adjust intensity to how you feel."))
        case 50..<65: return (tr("Умеренная готовность", "Moderate readiness"), tr("Лёгкая или средняя тренировка: аэробная зона, техника.", "Easy to moderate session: aerobic zone, technique."))
        case 35..<50: return (tr("Сниженная готовность", "Low readiness"), tr("Восстановление: прогулка, очень лёгкий бег, мобильность.", "Recovery: walk, very easy jog, mobility."))
        default: return (tr("Нужен отдых", "Rest needed"), tr("День отдыха и ранний сон. Тяжёлая тренировка сегодня повышает риск перегрузки.", "Rest day and an early night. A hard session today raises the risk of overreaching."))
        }
    }

    static func readiness(days: [DailyHealth], tsb: Double, acwr: Double?, debt7: Double) -> Readiness? {
        var parts: [ReadinessPart] = []
        if case let (v, base)? = latestAndBase(days, { $0.hrv }), base.count >= 10, let st = stats(base.map { log($0) }), st.sd > 0 {
            // одна ночь (60%) + среднее за 7 дней (40%), как «статус HRV»: одиночный замер SDNN сильно шумит
            let zDay = (log(v) - st.mean) / st.sd
            let last7 = days.suffix(7).compactMap(\.hrv)
            let z7: Double? = last7.count >= 3 ? (mean(last7.map { log($0) }) - st.mean) / st.sd : nil
            let z = z7.map { 0.6 * zDay + 0.4 * $0 } ?? zDay
            let week = last7.count >= 3 ? tr(", за 7 дней \(Int(exp(mean(last7.map { log($0) })).rounded())) мс", ", 7-day \(Int(exp(mean(last7.map { log($0) })).rounded())) ms") : ""
            parts.append(ReadinessPart(name: "HRV", score: clamp(75 + 25 * z, 0, 100), weight: 0.35,
                note: tr("\(Int(v.rounded())) мс, обычно \(Int(exp(st.mean - st.sd).rounded()))–\(Int(exp(st.mean + st.sd).rounded()))",
                         "\(Int(v.rounded())) ms, usual \(Int(exp(st.mean - st.sd).rounded()))–\(Int(exp(st.mean + st.sd).rounded()))") + week))
        }
        if case let (v, base)? = latestAndBase(days, { $0.rhr }), base.count >= 10 {
            let d = v - mean(base)
            parts.append(ReadinessPart(name: tr("Пульс покоя", "Resting HR"), score: clamp(80 - 8 * d, 0, 100), weight: 0.20,
                note: tr("\(Int(v.rounded())) уд/мин, норма \(Int(mean(base).rounded()))", "\(Int(v.rounded())) bpm, baseline \(Int(mean(base).rounded()))")))
        }
        if let m = days.last?.sleepMin {
            func sc(_ x: Double) -> Double { clamp((x - 240) / (450 - 240), 0, 1) * 100 }
            let lastS = sc(m)
            // три последние ночи: одна короткая ночь после нормальных бьёт меньше, чем серия коротких
            let n3 = days.suffix(3).compactMap(\.sleepMin)
            let s3 = n3.count >= 2 ? mean(n3.map(sc)) : lastS
            let debtS = clamp(1 - debt7 / 600, 0, 1) * 100
            parts.append(ReadinessPart(name: tr("Сон", "Sleep"), score: 0.5 * lastS + 0.2 * s3 + 0.3 * debtS, weight: 0.30,
                note: tr("\(Fmt.hm(Int(m))) за ночь, недосып за неделю \(Fmt.hm(Int(debt7)))",
                         "\(Fmt.hm(Int(m))) last night, weekly sleep debt \(Fmt.hm(Int(debt7)))")))
        }
        var loadS = clamp(80 + 2 * tsb, 0, 100)
        if let a = acwr { loadS -= a > 1.5 ? 20 : a > 1.3 ? 10 : 0 }
        parts.append(ReadinessPart(name: tr("Нагрузка", "Training load"), score: max(0, loadS), weight: 0.15,
            note: tr("свежесть \(Fmt.signed(tsb))", "form \(Fmt.signed(tsb))") + (acwr.map { ", ACWR " + Fmt.two($0) } ?? "")))
        guard parts.count >= 2 else { return nil }
        let w = parts.reduce(0) { $0 + $1.weight }
        var raw = parts.reduce(0) { $0 + $1.score * $1.weight } / w
        // учащённое дыхание во сне (частый ранний признак болезни) — штраф до 15 баллов
        if case let (v, base)? = latestAndBase(days, { $0.resp }), base.count >= 14, let st = stats(base), st.sd > 0 {
            let z = (v - st.mean) / st.sd
            if z >= 1.5, v - st.mean >= 0.7 {
                let pen = min(15, 5 * (z - 0.5))
                raw -= pen
                parts.append(ReadinessPart(name: tr("Дыхание", "Breathing"), score: max(0, 100 - pen * 100 / 15), weight: 0,
                    note: tr("\(Fmt.one(v)) вдохов/мин при норме \(Fmt.one(st.mean)): −\(Int(pen.rounded()))", "\(Fmt.one(v)) breaths/min vs \(Fmt.one(st.mean)): −\(Int(pen.rounded()))")))
            }
        }
        let s = Int(clamp(raw, 0, 100).rounded())
        let ta = titleAdvice(s)
        return Readiness(score: s, parts: parts, title: ta.0, advice: ta.1)
    }

    // MARK: Аномалии

    static func anomalies(days: [DailyHealth], tsb: Double, acwr: Double?, chronic: Double, ramp: Double,
                          monotony: Double?, debt7: Double, onsetSD: Double?) -> [Anomaly] {
        var out: [Anomaly] = []
        var rhrUp = 0.0, hrvZ = 0.0, respUp = 0.0

        if case let (v, base)? = latestAndBase(days, { $0.rhr }), base.count >= 14, let st = stats(base) {
            let d = v - st.mean; rhrUp = d
            if d >= max(2 * st.sd, 4) {
                out.append(Anomaly(severity: d >= max(3 * st.sd, 7) ? .alert : .warn, symbol: "heart.fill",
                    title: tr("Пульс покоя выше нормы", "Resting HR above baseline"),
                    detail: tr("\(Int(v.rounded())) уд/мин при норме \(Int(st.mean.rounded())) (+\(Int(d.rounded()))). Частые причины: недосып, стресс, алкоголь, начало болезни.",
                               "\(Int(v.rounded())) bpm vs \(Int(st.mean.rounded())) baseline (+\(Int(d.rounded()))). Common causes: poor sleep, stress, alcohol, getting sick.")))
            }
        }
        if case let (v, base)? = latestAndBase(days, { $0.hrv }), base.count >= 14, let st = stats(base.map { log($0) }), st.sd > 0 {
            let z = (log(v) - st.mean) / st.sd; hrvZ = z
            if z <= -2 {
                out.append(Anomaly(severity: z <= -3 ? .alert : .warn, symbol: "waveform.path.ecg",
                    title: tr("HRV заметно ниже нормы", "HRV well below baseline"),
                    detail: tr("\(Int(v.rounded())) мс при обычных \(Int(exp(st.mean).rounded())) мс. Организм ещё восстанавливается.",
                               "\(Int(v.rounded())) ms vs usual \(Int(exp(st.mean).rounded())) ms. Your body is still recovering.")))
            }
            let w7 = days.suffix(7).compactMap(\.hrv)
            if w7.count >= 4, mean(w7.map { log($0) }) < st.mean - 0.5 * st.sd {
                out.append(Anomaly(severity: .info, symbol: "chart.line.downtrend.xyaxis",
                    title: tr("HRV неделю ниже обычного", "HRV low for a week"),
                    detail: tr("Среднее за 7 дней ниже вашего диапазона. Похоже на накопленную усталость.", "The 7-day average is below your usual range. Looks like accumulated fatigue.")))
            }
        }
        if case let (v, base)? = latestAndBase(days, { $0.resp }), base.count >= 14, let st = stats(base) {
            let d = v - st.mean; respUp = d
            if d >= max(2 * st.sd, 1.0) {
                out.append(Anomaly(severity: .warn, symbol: "lungs.fill",
                    title: tr("Дыхание чаще обычного", "Breathing rate elevated"),
                    detail: tr("\(Fmt.one(v)) вдохов/мин при норме \(Fmt.one(st.mean)). Бывает при болезни, жаре или перетренированности.",
                               "\(Fmt.one(v)) breaths/min vs \(Fmt.one(st.mean)). Seen with illness, heat or overtraining.")))
            }
        }
        if rhrUp >= 3 && hrvZ <= -1 && respUp >= 0.5 {
            out.insert(Anomaly(severity: .alert, symbol: "thermometer.medium",
                title: tr("Похоже на начало болезни", "Possible early illness"),
                detail: tr("Одновременно выше пульс покоя и дыхание, ниже HRV. Лучше отдохнуть, пока показатели не вернутся.",
                           "Resting HR and breathing are up while HRV is down. Rest until they return to normal.")), at: 0)
        }
        if let m = days.last?.sleepMin, m < 330 {
            out.append(Anomaly(severity: m < 270 ? .alert : .warn, symbol: "bed.double.fill",
                title: tr("Короткий сон", "Short sleep"),
                detail: tr("За ночь \(Fmt.hm(Int(m))). Сегодня лучше без высокой интенсивности.", "\(Fmt.hm(Int(m))) last night. Better skip high intensity today.")))
        }
        if debt7 >= 420 {
            out.append(Anomaly(severity: .warn, symbol: "moon.zzz.fill",
                title: tr("Недосып за неделю", "Weekly sleep debt"),
                detail: tr("Не хватает \(Fmt.hm(Int(debt7))) до 8 часов в сутки. Недосып снижает HRV и VO2max.", "\(Fmt.hm(Int(debt7))) short of 8 hours a night. Sleep debt lowers HRV and VO2max.")))
        }
        if let sd = onsetSD, sd > 60 {
            out.append(Anomaly(severity: .info, symbol: "clock.badge.exclamationmark",
                title: tr("Нерегулярный режим сна", "Irregular bedtime"),
                detail: tr("Время засыпания гуляет в среднем на \(Fmt.hm(Int(sd))). Ровный режим улучшает восстановление.", "Bedtime varies by about \(Fmt.hm(Int(sd))). A steady schedule helps recovery.")))
        }
        if let a = acwr {
            if a > 1.5 {
                out.append(Anomaly(severity: .alert, symbol: "exclamationmark.triangle.fill",
                    title: tr("Резкий рост нагрузки", "Load spike"),
                    detail: tr("ACWR \(Fmt.two(a)): неделя на \(Int(((a - 1) * 100).rounded()))% тяжелее среднего за месяц. Риск травмы растёт.", "ACWR \(Fmt.two(a)): this week is \(Int(((a - 1) * 100).rounded()))% above your monthly average. Injury risk rises.")))
            } else if a > 1.3 {
                out.append(Anomaly(severity: .warn, symbol: "arrow.up.right",
                    title: tr("Нагрузка растёт быстро", "Load rising fast"),
                    detail: tr("ACWR \(Fmt.two(a)). Безопасная зона 0,8–1,3.", "ACWR \(Fmt.two(a)). The safe range is 0.8–1.3.")))
            } else if a < 0.8 && chronic >= 10 {
                out.append(Anomaly(severity: .info, symbol: "arrow.down.right",
                    title: tr("Нагрузка снижается", "Load dropping"),
                    detail: tr("ACWR \(Fmt.two(a)). Если это не плановая разгрузка, форма начнёт падать.", "ACWR \(Fmt.two(a)). Unless it is a planned taper, fitness will start to drop.")))
            }
        }
        if tsb < -20 {
            out.append(Anomaly(severity: tsb < -30 ? .alert : .warn, symbol: "battery.25percent",
                title: tr("Высокая усталость", "High fatigue"),
                detail: tr("Свежесть \(Fmt.signed(tsb)). Запланируйте 1–2 лёгких дня.", "Form \(Fmt.signed(tsb)). Plan 1–2 easy days.")))
        }
        if ramp > 8 {
            out.append(Anomaly(severity: .warn, symbol: "chart.line.uptrend.xyaxis",
                title: tr("Форма растёт слишком быстро", "Fitness ramping too fast"),
                detail: tr("CTL +\(Fmt.one(ramp)) за неделю. Обычно безопасно до 5–8.", "CTL +\(Fmt.one(ramp)) in a week. Usually safe up to 5–8.")))
        }
        if let m = monotony, m > 2 {
            out.append(Anomaly(severity: .info, symbol: "equal.square",
                title: tr("Однообразная нагрузка", "Monotonous training"),
                detail: tr("Монотонность \(Fmt.one(m)) (выше 2 — мало чередования лёгких и тяжёлых дней).", "Monotony \(Fmt.one(m)) (above 2 means too little variation between hard and easy days).")))
        }
        return out.sorted { $0.severity.rawValue > $1.severity.rawValue }
    }
}
