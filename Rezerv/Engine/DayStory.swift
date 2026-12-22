import Foundation

/// Один день для экрана «Сегодня»: всё, что можно перемотать пальцем по кривой.
/// Время внутри — номер 5-минутного слота от полуночи (0…287), `now` — последний слот с данными.
struct DayStory {
    struct Work: Identifiable {
        var id: UUID
        var type: String
        var symbol: String
        var isWalk: Bool
        var from: Int          // слот начала
        var to: Int            // слот конца
        var load: Double       // hrTSS
    }
    struct Walk { var from: Int; var to: Int; var steps: Double }
    /// Обычный диапазон за месяц: среднее ± отклонение
    struct Usual {
        var mean: Double, sd: Double
        var low: Double { mean - sd }
        var high: Double { mean + sd }

        init?(_ v: [Double]) {
            guard v.count >= 5 else { return nil }
            let m = v.reduce(0, +) / Double(v.count)
            mean = m
            sd = sqrt(v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count))
        }
    }

    var day: Int               // номер дня окна
    var date: Date
    var isToday: Bool
    var points: [EnergyPoint]
    var steps: [Double]        // 288 слотов
    var hourMeters: [Double]   // 24 часа
    var hourFlights: [Double]
    var night: Night?
    var asleepSlot: Int?       // засыпание и пробуждение; засыпание до полуночи — слот 0
    var wakeSlot: Int?
    var works: [Work]
    var morning: Int?          // утренняя готовность
    var current: Int?          // готовность сейчас (только сегодня)
    var hrvNight: Double?
    var rhr: Double?
    var resp: Double?
    var spo2: Double?
    var usualHRV: Usual?
    var usualRHR: Usual?
    var debtHours: Double
    var sleepByDay: [Int: Double]
    var alert: Anomaly?        // серьёзное отклонение, которое важнее обычного совета

    var now: Int { points.count - 1 }

    init?(raw: RawData, result: EnergyResult, day k: Int, isToday: Bool, norms: EnergyNorms, history: [DailyHealth],
          loads: [UUID: Double], morning: Int?, current: Int?, alert: Anomaly? = nil) {
        let pts = result.series.filter { $0.m / 1440 == k }
        guard !pts.isEmpty else { return nil }
        let cal = Calendar.current, t0 = k * 1440
        day = k
        date = raw.date(t0)
        self.isToday = isToday
        points = pts
        steps = (0..<288).map { let i = k * 288 + $0; return i < raw.steps.count ? raw.steps[i] : 0 }
        hourMeters = (0..<24).map { let i = k * 24 + $0; return i < raw.hourDistance.count ? raw.hourDistance[i] : 0 }
        hourFlights = (0..<24).map { let i = k * 24 + $0; return i < raw.hourFlights.count ? raw.hourFlights[i] : 0 }
        let n: Night? = k < result.nights.count ? result.nights[k] : nil
        night = n
        asleepSlot = n.map { min(287, max(0, ($0.fellAsleep - t0) / 5)) }
        wakeSlot = n.map { min(287, max(0, ($0.wokeUp - t0) / 5)) }
        let last = pts.count - 1
        works = raw.workouts
            .filter { $0.start / 1440 == k && $0.start >= t0 && $0.duration >= EnergyConfig.minWorkoutMin && ($0.start - t0) / 5 <= last }
            .map { Work(id: $0.id, type: $0.type, symbol: $0.symbol, isWalk: $0.isWalk,
                        from: ($0.start - t0) / 5, to: min(287, ($0.end - t0) / 5), load: loads[$0.id] ?? 0) }
            .sorted { $0.from < $1.from }
        self.morning = morning
        self.current = current
        self.alert = alert
        let d0 = cal.startOfDay(for: raw.date(t0))
        let before = history.filter { $0.date < d0 }.suffix(29)
        let own = history.last { cal.isDate($0.date, inSameDayAs: d0) }
        usualHRV = Usual(before.compactMap(\.hrv))
        usualRHR = Usual(before.compactMap(\.rhr))
        hrvNight = n?.hrvAvg ?? own?.hrv
        rhr = own?.rhr ?? (k < raw.restingHR.count ? raw.restingHR[k] : nil)
        resp = n?.resp ?? own?.resp
        let ox = raw.spo2.filter { $0.t >= t0 && $0.t < t0 + 1440 }.map(\.value)
        spo2 = ox.isEmpty ? nil : ox.reduce(0, +) / Double(ox.count)
        let sleep = EnergyEngine.sleepByDay(raw, norms: norms)
        sleepByDay = sleep
        debtHours = EnergyEngine.debtHours(sleep, day: k)
    }

    // MARK: Запас

    func level(_ t: Int) -> Double { points[min(now, max(0, t))].level }

    private func sum(_ a: Int, _ b: Int, _ f: (EnergyPoint) -> Double) -> Double {
        let lo = max(0, a), hi = min(b, now)
        guard lo <= hi else { return 0 }
        return points[lo...hi].reduce(0) { $0 + f($1) }
    }

    /// Что зарядило и что потратило к моменту t: сон, тренировки, остальной день
    func balance(_ t: Int) -> (sleep: Double, workouts: Double, rest: Double) {
        let s = sum(0, t) { $0.parts.sleep }
        let w = sum(0, t) { $0.workout ? $0.parts.activity : 0 }
        return (s, w, sum(0, t) { $0.parts.total } - s - w)
    }

    /// Сколько запаса забрала тренировка (вместе с 20 минутами после)
    func spent(_ w: Work, until t: Int) -> Double {
        sum(w.from - 1, min(t, w.to + 4)) { $0.workout ? $0.parts.activity : 0 }
    }

    /// Прогнозируем до 23:00: спокойный вечер тратит около 1,4 в час. Пусто, если уже поздно.
    var evening: [(slot: Int, level: Double)] {
        guard isToday, now < 276 else { return [] }
        let l = level(now)
        return stride(from: now, through: 276, by: 6).map { ($0, max(5, l - Double($0 - now) / 12 * 1.4)) }
    }

    func forecast(_ t: Int, hours: Int) -> Int {
        Int(EnergyEngine.morningForecast(level: level(t), minuteOfDay: t * 5, hours: Double(hours), sleepByDay: sleepByDay, day: day).rounded())
    }

    // MARK: Движение и пульс

    func stepsUntil(_ t: Int) -> Double { steps[0...min(287, max(0, t))].reduce(0, +) }

    /// Километры или этажи к моменту t: полные часы и доля текущего
    private func hourly(_ v: [Double], _ t: Int) -> Double {
        if t >= now { return v.reduce(0, +) }
        let h = t / 12
        return v[0..<h].reduce(0, +) + v[h] * Double(t % 12 + 1) / 12
    }
    func meters(_ t: Int) -> Double { hourly(hourMeters, t) }
    func flights(_ t: Int) -> Double { hourly(hourFlights, t) }

    /// Минуты в движении: от 300 шагов за 5 минут, как на экране «Шаги»
    func activeMinutes(_ t: Int) -> Int { steps[0...min(287, max(0, t))].filter { $0 >= 300 }.count * 5 }

    func hourSteps(_ t: Int) -> [Double] {
        (0..<24).map { h in (h * 12..<h * 12 + 12).reduce(0) { $0 + ($1 <= t ? steps[$1] : 0) } }
    }

    func heart(_ t: Int) -> [Double] { points[0...min(now, max(0, t))].compactMap(\.hr) }

    /// Прогулки: ходьба подряд от 1000 шагов вне тренировок
    func walks(_ t: Int) -> [Walk] {
        var out: [Walk] = [], start: Int? = nil, last = 0, n = 0.0
        let end = min(t, now)
        guard end >= 0 else { return [] }
        for i in 0...(end + 1) {
            let walking = i <= end && steps[i] >= EnergyConfig.walkStepsPerSlot && points[i].kind == .activity && !points[i].workout
            if walking {
                if start == nil { start = i; n = 0 }
                n += steps[i]; last = i
            } else if let s = start, i - last > 4 || i > end {
                if n >= 1000 { out.append(Walk(from: s, to: last, steps: n)) }
                start = nil
            }
        }
        return out
    }

    // MARK: Готовность

    struct Ready { var now: Int; var morning: Int; var penalty: Double; var hours: Double }

    /// Баллы, которые забирают тренировки дня к моменту t: растут по ходу тренировки и тают за сутки
    func penalty(_ t: Int) -> Double {
        let p = works.reduce(0.0) { s, w in
            let full = w.load / 100 * TrainingEngine.fatiguePer100
            if t <= w.from { return s }
            if t < w.to { return s + full * Double(t - w.from) / Double(max(1, w.to - w.from)) }
            return s + full * exp(-Double(t - w.to) / 12 / TrainingEngine.fatigueTau)
        }
        return min(p, 70)
    }

    func ready(_ t: Int) -> Ready? {
        guard let morning else { return nil }
        let p = penalty(t)
        // в последней точке — ровно то число, что на экране «Готовность»
        let v = t >= now ? current ?? max(0, morning - Int(p.rounded())) : max(0, morning - Int(p.rounded()))
        return Ready(now: v, morning: morning, penalty: p, hours: p > 3 ? TrainingEngine.fatigueTau * log(p / 3) : 0)
    }

    // MARK: Совет

    /// Что выбивается из вашей нормы
    var reasons: [String] {
        var out: [String] = []
        if let r = rhr, let u = usualRHR, r > u.high {
            out.append(tr("пульс покоя \(Int(r.rounded())) при обычных \(Int(u.mean.rounded()))", "resting HR \(Int(r.rounded())) vs usual \(Int(u.mean.rounded()))"))
        }
        if let h = hrvNight, let u = usualHRV, h < u.low { out.append(tr("HRV ниже обычной", "HRV below your usual")) }
        if let n = night, n.asleep < 360 { out.append(tr("сон всего \(Fmt.hm(n.asleep))", "only \(Fmt.hm(n.asleep)) of sleep")) }
        if debtHours > 7 { out.append(tr("недосып за неделю \(Int(debtHours.rounded())) ч", "weekly sleep debt \(Int(debtHours.rounded())) h")) }
        return out
    }

    private static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    private static func onWorkout(_ w: Work) -> String {
        let names: [String: String] = ["figure.run": "бег", "figure.walk": "ходьбу", "figure.hiking": "поход", "figure.outdoor.cycle": "велосипед",
                                       "figure.pool.swim": "плавание", "figure.soccer": "футбол", "figure.basketball": "баскетбол", "figure.tennis": "теннис"]
        return names[w.symbol] ?? "тренировку"
    }

    /// Главная строка дня и пояснение к ней
    func advice(_ t: Int) -> (title: String, detail: String) {
        if t >= now, let a = alert { return (a.title, a.detail) }
        if let on = asleepSlot, let off = wakeSlot, night != nil {
            if t >= on && t < off {
                return (tr("Вы спите, запас растёт", "You are asleep, the reserve is growing"),
                        tr("К пробуждению будет около \(Int(level(off).rounded())).", "About \(Int(level(off).rounded())) by the time you wake up."))
            }
            if t < on {
                return (tr("Поздний вечер, запас на исходе", "Late evening, the reserve is running out"),
                        tr("Чем раньше лечь, тем полнее будет заряд к утру.", "The earlier you go to bed, the fuller the morning charge."))
            }
        }
        if let a = works.first(where: { t >= $0.from && t < $0.to }) {
            return (tr("Идёт тренировка: \(a.type.lowercased())", "Workout in progress: \(a.type.lowercased())"),
                    tr("Запас тратится быстро. Итог появится после тренировки.", "The reserve drains fast. The total appears after the workout."))
        }
        let r = ready(t)
        if let w = works.last(where: { t >= $0.to && !$0.isWalk }) {
            let v = Int(abs(spent(w, until: t)).rounded())
            let next = w.load >= 50 ? tr("Завтра без интенсивности", "No intensity tomorrow") : tr("Нагрузка умеренная", "Moderate load")
            let h = Int((r?.hours ?? 0).rounded())
            return (tr("На \(Self.onWorkout(w)) ушло \(v). \(next)", "\(w.type) took \(v). \(next)"),
                    h > 0 ? tr("Восстановление займёт примерно \(h) ч. Лучшее, что можно сделать, лечь раньше.", "Recovery takes about \(h) h. The best thing you can do is go to bed early.")
                          : tr("Тело уже восстановилось.", "Your body has already recovered."))
        }
        let why = reasons
        let detail = why.isEmpty ? tr("HRV и пульс покоя в вашей норме.", "HRV and resting HR are within your usual range.")
                                 : Self.capitalized(why.joined(separator: ", ")) + "."
        guard let m = r?.now else { return (tr("День идёт", "The day goes on"), detail) }
        var head = ""
        if let off = wakeSlot, t < off + 60 {
            let c = Int(balance(t).sleep.rounded())
            if c > 0 { head = tr("Ночь зарядила на \(c). ", "The night charged \(c). ") }
        }
        let main = m >= 75 ? tr("Хороший день для тяжёлой тренировки", "A good day for a hard workout")
            : m >= 50 ? tr("Сегодня лучше лёгкая или средняя тренировка", "Better an easy or moderate workout today")
            : tr("Сегодня лучше отдохнуть", "Better rest today")
        return (head + main, detail)
    }
}
