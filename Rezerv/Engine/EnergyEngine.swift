import Foundation

/// Резерв энергии: собственная приближённая модель (не алгоритм Garmin/Firstbeat).
/// Днём запас только расходуется, заряжает только сон. Недосып за неделю снижает потолок.
enum EnergyConfig {
    static let slotMin = 5
    /// Заряд сна, ед/ч при полном «свободном месте» (до множителей качества ночи)
    static let sleepRate: [SleepStage: Double] = [.deep: 15 * 1.15, .core: 10.5 * 1.15, .rem: 8.5 * 1.15, .awake: -1]
    /// Спокойное бодрствование, ед/ч
    static let baseDrain = 0.9
    /// Добавка за стресс к спокойному расходу, ед/ч
    static let stressDrain: [ActivityKind: Double] = [.low: 0.8, .med: 2.3, .high: 4.1]
    /// Неспешные шаги (по дому, по офису): повышенный пульс здесь — движение, а не стресс
    static let moveDrain = 1.8
    static let moveStepsPerSlot = 60.0
    static let activityK = 0.24
    static let activityMinDrain = 1.7
    /// С этого числа шагов за 5 минут расход считается по пульсу, как у нагрузки
    static let walkStepsPerSlot = 120.0
    /// Часы сняты дольше получаса — расход без пульса, ед/ч
    static let noWatchDrain = 1.2
    /// Доля резерва пульса, если пульс не записан: на тренировке и на ходьбе
    static let noHRWorkout = 0.55, noHRWalk = 0.25
    static let postWorkoutMin = 20, minWorkoutMin = 10
    static let headroomFull = 102.0, headroomSpan = 60.0
    /// Каждый час недосыпа за неделю снижает потолок на 0,5, но не больше чем на 12
    static let debtPerHour = 0.5, debtMax = 12.0
    static let sleepNeed = 480.0
    static let qHRV: ClosedRange<Double> = 0.55...1.25
    static let qHR: ClosedRange<Double> = 0.5...1.1
    static let bounds: ClosedRange<Double> = 5...100
    static let startLevel = 60.0

    static func ceiling(debtHours: Double) -> Double { headroomFull - clamp(debtHours * debtPerHour, 0, debtMax) }
}

/// Личные нормы для расчёта резерва: ночные HRV и пульс за месяц и сон по дням (для недосыпа за неделю).
/// Ночь сравнивается с обычной ночью, а не со средним за сутки.
struct EnergyNorms: Codable, Equatable {
    struct Sleep: Codable, Equatable { var date: Date; var minutes: Double }
    var hrvNight: Double? = nil
    var hrNight: Double? = nil
    var sleep: [Sleep] = []

    init() {}

    init(days: [DailyHealth]) {
        let last = days.suffix(30)
        let h = last.compactMap(\.hrv), n = last.compactMap(\.hrNight)
        if h.count >= 10 { hrvNight = mean(h) }
        if n.count >= 10 { hrNight = mean(n) }
        sleep = days.compactMap { d in d.sleepMin.map { Sleep(date: d.date, minutes: $0) } }
    }

    /// Сон по дням окна: номер дня от base (может быть отрицательным) → минуты
    func sleepByDay(base: Date) -> [Int: Double] {
        let cal = Calendar.current
        var out: [Int: Double] = [:]
        for s in sleep {
            if let k = cal.dateComponents([.day], from: base, to: cal.startOfDay(for: s.date)).day { out[k] = s.minutes }
        }
        return out
    }
}

@inline(__always) func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v)) }
@inline(__always) func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, v)) }
func mean(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }

/// Banister TRIMP за минуту, x — доля резерва пульса
func trimpPerMin(_ x: Double) -> Double { x * 0.64 * exp(1.92 * x) }

func stressFrom(hr: Double, hrvRatio: Double, profile P: Profile) -> Int {
    let sHR = (hr - P.restingHR - 4) / (0.4 * P.hrReserve) * 100
    let sHRV = (1.1 - hrvRatio) / 0.5 * 100
    return Int(clamp(0.75 * clamp(sHR, 0, 100) + 0.25 * clamp(sHRV, 0, 100), 0, 100).rounded())
}

func stressZone(_ s: Int) -> ActivityKind {
    s <= 25 ? .rest : s <= 50 ? .low : s <= 75 ? .med : .high
}

enum EnergyEngine {

    /// Потолок оценки по длительности: короткая ночь не может быть отличной, какими бы ни были стадии
    static func sleepCap(_ asleep: Int) -> Int { asleep < 300 ? 60 : asleep < 360 ? 75 : asleep < 420 ? 90 : 100 }

    static func sleepScore(_ n: Night, profile P: Profile, hrvBase: Double) -> (Int, [SleepScoreComponent]) {
        func lin(_ v: Double, _ a: Double, _ b: Double) -> Double { clamp((v - a) / (b - a), 0, 1) }
        let deep = Double(n.stages[.deep] ?? 0), core = Double(n.stages[.core] ?? 0), rem = Double(n.stages[.rem] ?? 0)
        let asleep = max(1, deep + core + rem)
        let a = Int(asleep)
        let cap = sleepCap(a)
        let capNote = cap < 100 ? tr(", при таком сне оценка не выше \(cap)", ", the score is capped at \(cap) for this length") : ""
        var comp: [(String, Int, Double, String)] = [
            (tr("Длительность", "Duration"), 30, lin(asleep, 240, 480), tr("\(a / 60) ч \(a % 60) мин из 8 ч", "\(a / 60) h \(a % 60) min of 8 h") + capNote),
            (tr("Глубокий сон", "Deep sleep"), 15, lin(deep / asleep, 0.08, 0.2), tr("\(Int((deep / asleep * 100).rounded()))% (норма 13–23%)", "\(Int((deep / asleep * 100).rounded()))% (normal 13–23%)")),
            ("REM", 15, lin(rem / asleep, 0.12, 0.24), tr("\(Int((rem / asleep * 100).rounded()))% (норма 20–25%)", "\(Int((rem / asleep * 100).rounded()))% (normal 20–25%)")),
            (tr("Эффективность", "Efficiency"), 15, lin(n.efficiency, 0.75, 0.92), tr("\(Int((n.efficiency * 100).rounded()))% времени в постели", "\(Int((n.efficiency * 100).rounded()))% of time in bed")),
        ]
        if let h = n.hrvAvg {
            comp.append((tr("Восстановление (HRV)", "Recovery (HRV)"), 15, lin(h / hrvBase, 0.6, 1.0),
                         tr("\(Int(h.rounded())) мс, \(Int((h / hrvBase * 100).rounded()))% нормы", "\(Int(h.rounded())) ms, \(Int((h / hrvBase * 100).rounded()))% of baseline")))
        } else {
            comp.append((tr("Восстановление (HRV)", "Recovery (HRV)"), 15, 0.5, tr("нет замеров HRV за ночь, засчитано 50%", "no overnight HRV, counted as 50%")))
        }
        comp.append((tr("Пульс во сне", "Sleeping HR"), 10, lin(-(n.hrAvg - P.restingHR), -10, 0),
                     tr("\(Int(n.hrAvg.rounded())) уд/мин при пульсе покоя \(Int(P.restingHR))", "\(Int(n.hrAvg.rounded())) bpm vs resting \(Int(P.restingHR))")))
        let parts = comp.map { SleepScoreComponent(name: $0.0, max: $0.1, pts: Int((Double($0.1) * $0.2).rounded()), note: $0.3) }
        return (min(cap, parts.reduce(0) { $0 + $1.pts }), parts)
    }

    static func nights(_ raw: RawData, profile P: Profile, norms: EnergyNorms = EnergyNorms()) -> [Night?] {
        let hrvBase = norms.hrvNight ?? P.hrvBaseline, hrBase = norms.hrNight ?? P.restingHR
        return raw.sleepWindows.map { w -> Night? in
            guard let w else { return nil }
            let a = max(0, w.start / 5), b = min(raw.slotCount, w.end / 5)
            guard b > a else { return nil }
            let hv = raw.hrv.filter { $0.t >= w.start && $0.t < w.end }.map(\.value)
            var hrs: [Double] = []
            var hrMin: Double? = nil, hrMinAt: Int? = nil
            var stages: [SleepStage: Int] = [.deep: 0, .core: 0, .rem: 0, .awake: 0]
            var segs: [(m: Int, stage: SleepStage)] = []
            for i in a..<b {
                if let h = raw.heartRate[i] {
                    hrs.append(h)
                    if hrMin == nil || h < hrMin! { hrMin = h; hrMinAt = i * 5 }
                }
                if let st = raw.sleep[i] { stages[st, default: 0] += 5; segs.append((i * 5, st)) }
            }
            let hrvAvg: Double? = hv.isEmpty ? nil : mean(hv)
            let hrAvg = hrs.isEmpty ? P.restingHR : mean(hrs)
            let qHRV = hrvAvg.map { clamp($0 / hrvBase, EnergyConfig.qHRV) } ?? 1
            let qHR = hrs.isEmpty ? 1 : clamp(1 - (hrAvg - hrBase) / 20, EnergyConfig.qHR)
            var awakenings = 0
            for i in segs.indices where i > 0 {
                if segs[i].stage == .awake && segs[i - 1].stage != .awake && segs[i].m >= w.start + w.latency { awakenings += 1 }
            }
            // точные минуты из записей Здоровья, если есть (5-мин слоты завышали сон на 5–15 минут)
            if !w.stages.isEmpty { stages = w.stages.merging([.deep: 0, .core: 0, .rem: 0, .awake: 0]) { a, _ in a } }
            let inBed = w.inBed > 0 ? w.inBed : w.end - w.start
            // спим только в слотах со стадией сна; пропуски без записи сном не считаем
            let asleep = (stages[.deep] ?? 0) + (stages[.core] ?? 0) + (stages[.rem] ?? 0)
            let rr = raw.respiratory.filter { $0.t >= w.start && $0.t < w.end }.map(\.value)
            var n = Night(window: w, hrvAvg: hrvAvg, hrAvg: hrAvg, qHRV: qHRV, qHR: qHR, stages: stages,
                          awakenings: awakenings, inBed: inBed, asleep: asleep,
                          efficiency: Double(asleep) / Double(max(1, inBed)),
                          resp: rr.isEmpty ? nil : mean(rr), hrMin: hrMin, hrMinAt: hrMinAt, segments: segs)
            let (score, parts) = sleepScore(n, profile: P, hrvBase: hrvBase)
            n.score = score; n.scoreParts = parts
            return n
        }
    }

    /// Недосып за 7 дней к дню k, часы (средний за известные ночи × 7)
    static func debtHours(_ sleep: [Int: Double], day k: Int) -> Double {
        let v = ((k - 6)...k).compactMap { sleep[$0] }.filter { $0 > 60 }
        return v.isEmpty ? 0 : mean(v.map { max(0, EnergyConfig.sleepNeed - $0) }) * 7 / 60
    }

    /// Сон по дням: история + точные ночи окна
    static func sleepByDay(_ raw: RawData, norms: EnergyNorms) -> [Int: Double] {
        var out = norms.sleepByDay(base: raw.base)
        for (k, w) in raw.sleepWindows.enumerated() { if let w, w.asleep > 0 { out[k] = Double(w.asleep) } }
        return out
    }

    /// Прогноз запаса на утро: лечь сейчас (или в 23:00, если ещё рано) и проспать hours часов.
    /// Проверка на 84 днях: средняя ошибка ±7.
    static func morningForecast(level: Double, minuteOfDay: Int, hours: Double, sleepByDay: [Int: Double], day k: Int) -> Double {
        let bed = 23 * 60
        var l = level
        if minuteOfDay < bed { l = max(EnergyConfig.bounds.lowerBound, l - Double(bed - minuteOfDay) / 60 * 1.4) }
        let six = ((k - 5)...k).compactMap { sleepByDay[$0] }.filter { $0 > 60 }
        let debt = six.reduce(0) { $0 + max(0, EnergyConfig.sleepNeed - $1) } / 60 + max(0, 8 - hours)
        let top = EnergyConfig.ceiling(debtHours: debt)
        for _ in 0..<Int(hours * 12) { l += 10.6 * clamp((top - l) / EnergyConfig.headroomSpan, 0, 1) / 12 }
        return l
    }

    /// Основной расчёт уровня резерва с шагом 5 минут.
    static func compute(_ raw: RawData, profile P: Profile, norms: EnergyNorms = EnergyNorms(),
                        startLevel: Double = EnergyConfig.startLevel, endMinute: Int) -> EnergyResult {
        let dt = Double(EnergyConfig.slotMin) / 60
        let hrvBase = norms.hrvNight ?? P.hrvBaseline
        var hrvAt: [Int: Double] = [:]
        for h in raw.hrv { hrvAt[(h.t / 5) * 5] = h.value }
        var nights = Self.nights(raw, profile: P, norms: norms)
        let sleepDays = sleepByDay(raw, norms: norms)
        let ceilings = (0..<max(1, raw.days)).map { EnergyConfig.ceiling(debtHours: debtHours(sleepDays, day: $0)) }
        // слоты тренировок (вместе с 20 минутами после); прогулки считаются по шагам и пульсу
        var inWorkout = [Bool](repeating: false, count: raw.slotCount)
        for w in raw.workouts where w.drainsAsWorkout {
            let a = max(0, w.start / 5), b = min(raw.slotCount, (w.end + EnergyConfig.postWorkoutMin + 4) / 5)
            if a < b { for i in a..<b { inWorkout[i] = true } }
        }
        var L = startLevel, lastHRV = hrvBase, seen = -99
        var out: [EnergyPoint] = []
        out.reserveCapacity(raw.slotCount)

        for i in 0..<raw.slotCount {
            let m = i * 5
            if m >= endMinute { break }
            let hr = raw.heartRate[i], steps = raw.steps[i]
            if hr != nil { seen = i }
            let stage = raw.sleep[i]
            let day = min(ceilings.count - 1, m / 1440)
            let head = clamp((ceilings[day] - L) / EnergyConfig.headroomSpan, 0, 1)
            // у нижней границы запас тратится медленнее
            let soft = clamp((L - 5) / 25, 0.2, 1)
            var parts = EnergyParts()
            var kind: ActivityKind
            var stress: Int? = nil
            let ni = stage == nil ? nil : nights.firstIndex { n in n.map { m >= $0.start && m < $0.end } ?? false }
            if let stage {
                kind = .sleep
                if let ni, let n = nights[ni] {
                    if let h = n.hrvAvg { lastHRV = h }
                }
                // дневной сон заряжает с качеством ночи того же дня
                let q = nights[min(nights.count - 1, (m + 180) / 1440)]?.q ?? 1
                parts.sleep = stage == .awake
                    ? EnergyConfig.sleepRate[.awake]! * soft * dt
                    : EnergyConfig.sleepRate[stage]! * q * head * dt
            } else if inWorkout[i] || steps >= EnergyConfig.walkStepsPerSlot {
                kind = .activity
                let x = hr.map { clamp(($0 - P.restingHR) / P.hrReserve, 0, 1) }
                    ?? (inWorkout[i] ? EnergyConfig.noHRWorkout : EnergyConfig.noHRWalk)
                parts.activity = -max(EnergyConfig.activityMinDrain, EnergyConfig.activityK * trimpPerMin(x) * 60) * soft * dt
            } else if let hr {
                let s = stressFrom(hr: hr, hrvRatio: lastHRV / hrvBase, profile: P)
                kind = stressZone(s)
                let moving = raw.steps[max(0, i - 2)...i].contains { $0 >= EnergyConfig.moveStepsPerSlot }
                if kind != .rest && moving {
                    kind = .activity
                    parts.activity = -EnergyConfig.moveDrain * soft * dt
                } else {
                    stress = s
                    parts.base = -EnergyConfig.baseDrain * soft * dt
                    parts.stress = -(EnergyConfig.stressDrain[kind] ?? 0) * soft * dt
                }
            } else {
                kind = .nodata
                parts.base = -(i - seen > 6 ? EnergyConfig.noWatchDrain : EnergyConfig.baseDrain) * soft * dt
            }
            let total = parts.total
            let nL = clamp(L + total, EnergyConfig.bounds), actual = nL - L
            if abs(actual - total) > 1e-9 {
                // упёрлись в границу: пропорционально урезаем вклад
                let k = total != 0 ? actual / total : 0
                parts.sleep *= k; parts.base *= k; parts.stress *= k; parts.activity *= k
            }
            if let ni { nights[ni]?.charge += parts.sleep }
            L = nL
            out.append(EnergyPoint(m: m, hr: hr, steps: steps, hrv: hrvAt[m], stage: stage, kind: kind, stress: stress, level: L, parts: parts, workout: inWorkout[i]))
        }
        return EnergyResult(series: out, nights: nights)
    }
}

/// Сводка одного дня (для экрана «Резерв»)
struct DaySummary {
    var day: Int
    var points: [EnergyPoint]
    var current: Double
    var high: Double
    var low: Double
    var charged: Double
    var drained: Double
    var bySource: [(String, Double)]
    var minutesByKind: [ActivityKind: Int]
    var avgStress: Int?

    static func make(_ series: [EnergyPoint], day k: Int) -> DaySummary? {
        let s = series.filter { $0.m / 1440 == k }
        guard let last = s.last else { return nil }
        var sum = (sleep: 0.0, base: 0.0, stress: 0.0, walk: 0.0, workout: 0.0)
        var mins: [ActivityKind: Int] = [:]
        var stress: [Int] = []
        for p in s {
            sum.sleep += p.parts.sleep; sum.base += p.parts.base; sum.stress += p.parts.stress
            if p.workout { sum.workout += p.parts.activity } else { sum.walk += p.parts.activity }
            mins[p.kind, default: 0] += 5
            if let st = p.stress { stress.append(st) }
        }
        let levels = s.map(\.level)
        let charged = max(0, sum.sleep)
        let drained = [sum.sleep, sum.base, sum.stress, sum.walk, sum.workout].filter { $0 < 0 }.reduce(0, +)
        return DaySummary(day: k, points: s, current: last.level, high: levels.max() ?? 0, low: levels.min() ?? 0,
                          charged: charged, drained: drained,
                          bySource: [(tr("Сон", "Sleep"), sum.sleep), (tr("Фон", "Baseline"), sum.base), (tr("Стресс", "Stress"), sum.stress),
                                     (tr("Ходьба", "Walking"), sum.walk), (tr("Тренировки", "Workouts"), sum.workout)],
                          minutesByKind: mins,
                          avgStress: stress.isEmpty ? nil : stress.reduce(0, +) / stress.count)
    }
}
