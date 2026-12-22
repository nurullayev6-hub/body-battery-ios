import Foundation

var hrZones: [(lo: Double, name: String, note: String)] { [
    (0.5, tr("Зона 1", "Zone 1"), tr("восстановление", "recovery")), (0.6, tr("Зона 2", "Zone 2"), tr("аэробная база", "aerobic base")),
    (0.7, tr("Зона 3", "Zone 3"), tr("темп", "tempo")), (0.8, tr("Зона 4", "Zone 4"), tr("порог", "threshold")),
    (0.9, tr("Зона 5", "Zone 5"), tr("максимум", "max")),
] }

/// Пульсовые зоны: автоматически (50/60/70/80/90% от макс. пульса) или свои границы, как в часах
enum HRZoneSettings {
    static var manual: Bool {
        get { UserDefaults.standard.bool(forKey: "zonesManual") }
        set { UserDefaults.standard.set(newValue, forKey: "zonesManual") }
    }
    /// Нижние границы зон 2–5, уд/мин
    static var bounds: [Int] {
        get { (UserDefaults.standard.array(forKey: "zoneBounds") as? [Int]).flatMap { $0.count == 4 ? $0 : nil } ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "zoneBounds") }
    }
    static var useManual: Bool {
        let b = bounds
        return manual && b.count == 4 && zip(b, b.dropFirst()).allSatisfy { $0 < $1 } && b[0] > 0
    }
    /// Нижние границы зон 1–5 в уд/мин; всё ниже зоны 2 считается зоной 1.
    /// «Авто» — как автоматические зоны Apple Watch: по резерву пульса (Карвонен),
    /// границы зон 2–5 = покой + 60/70/80/90% от (макс − покой).
    static func lowers(maxHR: Double, rest: Double) -> [Double] {
        if useManual { return [0] + bounds.map(Double.init) }
        let r = min(max(30, rest), maxHR - 20)
        return [0] + [0.6, 0.7, 0.8, 0.9].map { (r + $0 * (maxHR - r)).rounded() }
    }
    /// «<123», «123–140», «≥168»
    static func range(_ i: Int, maxHR: Double, rest: Double) -> String {
        let lo = lowers(maxHR: maxHR, rest: rest).map { Int($0) }
        if i == 0 { return "<\(lo[1])" }
        if i == 4 { return "≥\(lo[4])" }
        return "\(lo[i])–\(lo[i + 1] - 1)"
    }
}

func zoneIndex(_ hr: Double, maxHR: Double, rest: Double) -> Int {
    var z = -1
    for (i, lo) in HRZoneSettings.lowers(maxHR: maxHR, rest: rest).enumerated() where hr >= lo { z = i }
    return z
}

/// Keytel 2005, ккал/мин по пульсу (мужская формула, как в демо)
func kcalPerMin(_ hr: Double, _ P: Profile) -> Double {
    max(1.2, (-55.0969 + 0.6309 * hr + 0.1988 * P.weight + 0.2017 * Double(P.age)) / 4.184)
}

struct Split: Identifiable {
    var id: Double { km }
    var km: Double
    var sec: Double          // сек на км
    var hr: Int
    var partial: Bool
    var from: Int = 0        // минута начала отрезка
    var to: Int = 0          // минута конца (не включая)
    var cadence: Int = 0     // шаг/мин
    var elevGain: Int? = nil // набор высоты, м (если есть высота по маршруту)
    var gap: Double? = nil   // темп с учётом уклона, сек/км
    var meters: Double = 1000

    /// Точное время отрезка, сек
    var seconds: Double { sec * meters / 1000 }
}

/// Цена бега на уклоне относительно ровного места (Minetti et al., 2002).
/// grade — уклон в долях (0,05 = 5%), ограничен ±0,3.
func gradeCostFactor(_ grade: Double) -> Double {
    let i = max(-0.3, min(0.3, grade))
    let c = 155.4 * pow(i, 5) - 30.4 * pow(i, 4) - 43.3 * pow(i, 3) + 46.3 * i * i + 19.5 * i + 3.6
    return c / 3.6
}

struct WorkoutAnalysis {
    var stream: [WorkoutPoint]
    var dur: Int
    var dist: Double
    var run: Bool
    var bike: Bool
    var avgHR: Int
    var maxHR: Int
    var zones: [Int]
    var trimp: Double
    var kcal: Double
    var splits: [Split]
    var recovery1: Double?
    var effect: String
    var cadence: Int
    var elev: Int
    var pace: Double?      // сек/км
    var speedKmh: Double?
    var seconds: Double    // точная длительность, сек
    var route: [RoutePoint]
}

enum WorkoutEngine {
    static func analyze(_ w: WorkoutRecord, profile P: Profile) -> WorkoutAnalysis {
        let st = w.stream
        let pz = w.pauses ?? []
        /// Сколько секунд прошло «в движении» к моменту t (секунды от старта)
        func act(_ t: Double) -> Double {
            t - pz.reduce(0.0) { $0 + max(0, min(t, $1[1]) - $1[0]) }
        }
        // минута на паузе (больше половины минуты стоим) в пульс, зоны и нагрузку не идёт
        let paused = st.map { p in act(Double(p.t + 1) * 60) - act(Double(p.t) * 60) < 30 }
        let moving = st.indices.filter { !paused[$0] }.map { st[$0] }
        let hrs = moving.compactMap(\.hr)
        var zones = [0, 0, 0, 0, 0]
        var trimp = 0.0, kcal = 0.0
        for p in moving {
            guard let h = p.hr else { continue }
            let z = zoneIndex(h, maxHR: P.maxHR, rest: P.restingHR)
            if z >= 0 { zones[z] += 1 }
            trimp += trimpPerMin(clamp((h - P.restingHR) / P.hrReserve, 0, 1))
            kcal += kcalPerMin(h, P)
        }
        let dist = st.last?.distance ?? 0
        let run = w.isRun && dist > 300
        var splits: [Split] = []
        if run {
            let hasEle = st.contains { $0.ele != nil }
            let total = w.elapsed ?? w.seconds ?? Double(st.count * 60)
            /// Точная секунда, когда набралась дистанция d: внутри минуты считаем скорость ровной
            func timeAt(_ d: Double) -> Double {
                guard let i = st.firstIndex(where: { $0.distance >= d }) else { return total }
                let prev = i > 0 ? st[i - 1].distance : 0
                let inMin = st[i].distance - prev
                let f = inMin > 0 ? (d - prev) / inMin : 1
                return min(total, (Double(i) + f) * 60)
            }
            func make(_ a: Int, _ b: Int, km: Double, meters: Double, partial: Bool, t0: Double, t1: Double) -> Split {
                let seg = Array(st[a..<b])
                let live = seg.filter { $0.t < paused.count && !paused[$0.t] }
                let hr = (live.isEmpty ? seg : live).compactMap(\.hr)
                // время отрезка без пауз (как в «Фитнесе»)
                var sp = Split(km: km, sec: max(1, act(t1) - act(t0)) * 1000 / max(1, meters), hr: hr.isEmpty ? 0 : Int(mean(hr).rounded()), partial: partial)
                sp.from = a; sp.to = b; sp.meters = meters
                let cad = (live.isEmpty ? seg : live).map(\.cadence).filter { $0 > 0 }
                sp.cadence = cad.isEmpty ? 0 : Int(mean(cad).rounded())
                let g0 = a > 0 ? st[a - 1].elevGain : 0
                if hasEle {
                    sp.elevGain = Int((seg.last!.elevGain - g0).rounded())
                    // во сколько раз «ровная» дистанция больше реальной: каждая минута с её уклоном
                    var flat = 0.0, real = 0.0, prev = a > 0 ? st[a - 1].ele : seg.first?.ele
                    for q in seg {
                        let d = q.speed * 60
                        let grade = (d > 5 && q.ele != nil && prev != nil) ? (q.ele! - prev!) / d : 0
                        flat += d * gradeCostFactor(grade); real += d
                        if q.ele != nil { prev = q.ele }
                    }
                    if flat > 0 && real > 0 { sp.gap = sp.sec * real / flat }
                } else {
                    sp.gap = sp.sec
                }
                return sp
            }
            var next = 1000.0, lastT = 0, lastSec = 0.0
            for p in st where p.distance >= next {
                let t = timeAt(next)
                splits.append(make(lastT, p.t + 1, km: next / 1000, meters: 1000, partial: false, t0: lastSec, t1: t))
                lastT = p.t + 1; lastSec = t; next += 1000
            }
            let rest = dist - (next - 1000)
            if rest > 150 && lastT < st.count {
                splits.append(make(lastT, st.count, km: (dist / 10).rounded() / 100, meters: rest, partial: true, t0: lastSec, t1: total))
            }
        }
        if let k = w.kcal { kcal = k }
        let effect = trimp < 25 ? tr("Восстановительная", "Recovery") : trimp < 55 ? tr("Поддерживающая", "Maintaining")
            : trimp < 100 ? tr("Развивающая", "Improving") : tr("Высокая нагрузка", "Highly demanding")
        let cad: Double
        if !w.isBike { cad = moving.reduce(0) { $0 + $1.cadence } / Double(max(1, moving.count)) }
        else { let c = moving.map(\.cadence).filter { $0 > 0 }; cad = mean(c) }
        let secs = w.seconds ?? Double(moving.count * 60)
        let dur = max(1, Int((secs / 60).rounded()))
        return WorkoutAnalysis(
            stream: st, dur: dur, dist: dist, run: run, bike: w.isBike,
            avgHR: Int(mean(hrs).rounded()), maxHR: Int(hrs.max() ?? 0), zones: zones, trimp: trimp, kcal: kcal,
            splits: splits, recovery1: w.recovery1, effect: effect, cadence: Int(cad.rounded()),
            elev: Int((st.last?.elevGain ?? 0).rounded()),
            pace: run && dist > 0 ? secs / (dist / 1000) : nil,
            speedKmh: w.isBike && secs > 0 ? dist / 1000 / (secs / 3600) : nil,
            seconds: secs, route: w.route ?? [])
    }
}

// MARK: - VO2max (метод «пульс–скорость»)

/// Кислородная стоимость бега по ровному, мл/кг/мин; v в м/мин (ACSM). На спокойном темпе точнее уравнения Дэниелса,
/// которое занижало VO2max по лёгким пробежкам.
func acsmRunningVO2(_ v: Double) -> Double { 0.2 * v + 3.5 }

/// Кислородная стоимость бега в забеге, мл/кг/мин; v в м/мин (Daniels & Gilbert, 1979) — для прогнозов и VDOT
func vo2ForSpeed(_ v: Double) -> Double { -4.60 + 0.182258 * v + 0.000104 * v * v }

struct VO2Point {
    var t: Int, hr: Double, x: Double, speed: Double, vo2: Double, ok: Bool, est: Double?
}

struct VO2Estimate {
    var points: [VO2Point]
    var valid: Int
    var value: Double?
    var reason: String?
    var median: Double?
    var regression: Double?
    var r2: Double?
    var useRegression = false
}

enum VO2Engine {
    static let skipStartMin = 10, skipEndMin = 5, speedWindowMin = 3
    static let maxCV = 0.06, minHRR = 0.55, maxHRR = 0.95, minSpeed = 1.8
    static let minValidMin = 8, minR2 = 0.6, minHRSpan = 8.0

    static func estimate(_ st: [WorkoutPoint], profile P: Profile) -> VO2Estimate {
        let hrmax = P.maxHR, hrr = max(20, hrmax - P.restingHR)
        var pts: [VO2Point] = []
        if st.count > skipStartMin {
            for t in skipStartMin..<st.count {
                if st.count > 25 && t >= st.count - skipEndMin { continue }
                guard let hr = st[t].hr else { continue }
                let ws = Array(st[(t - speedWindowMin)..<t])
                let win = ws.map(\.speed)
                let prev = t - speedWindowMin - 1 >= 0 ? st[t - speedWindowMin - 1] : ws[0]
                let dd = ws.last!.distance - prev.distance
                var grade = 0.0
                if dd > 50, let e1 = ws.last!.ele, let e0 = prev.ele { grade = clamp((e1 - e0) / dd, -0.1, 0.15) }
                let sp = mean(win)
                guard sp > 0 else { continue }
                let cv = sqrt(mean(win.map { ($0 - sp) * ($0 - sp) })) / sp
                let x = (hr - P.restingHR) / hrr
                let ok = cv < maxCV && x >= minHRR && x <= maxHRR && sp >= minSpeed
                let vo2 = acsmRunningVO2(sp * 60) + 0.9 * sp * 60 * (grade > 0 ? grade : grade * 0.5)
                pts.append(VO2Point(t: t, hr: hr, x: x, speed: sp, vo2: vo2, ok: ok, est: ok ? (vo2 - 3.5) / x + 3.5 : nil))
            }
        }
        let v = pts.filter(\.ok)
        var res = VO2Estimate(points: pts, valid: v.count)
        guard v.count >= minValidMin else {
            res.reason = tr("мало устойчивых минут (\(v.count) из \(minValidMin))", "too few steady minutes (\(v.count) of \(minValidMin))")
            return res
        }
        let ests = v.compactMap(\.est).sorted()
        let med = ests[ests.count / 2]
        let mx = mean(v.map(\.hr)), my = mean(v.map(\.vo2))
        let sxx = v.reduce(0) { $0 + ($1.hr - mx) * ($1.hr - mx) }
        let sxy = v.reduce(0) { $0 + ($1.hr - mx) * ($1.vo2 - my) }
        let slope = sxx != 0 ? sxy / sxx : 0, icpt = my - slope * mx
        let ssr = v.reduce(0) { $0 + pow($1.vo2 - (icpt + slope * $1.hr), 2) }
        let sst = v.reduce(0) { $0 + pow($1.vo2 - my, 2) }
        let r2 = sst != 0 ? 1 - ssr / sst : 0
        let span = (v.map(\.hr).max() ?? 0) - (v.map(\.hr).min() ?? 0)
        let reg = icpt + slope * hrmax
        let useReg = r2 >= minR2 && span >= minHRSpan && slope > 0
        res.median = med; res.regression = reg; res.r2 = r2; res.useRegression = useReg
        let value = useReg ? 0.5 * reg + 0.5 * med : med
        // Защита от ошибочных данных: у людей VO2max практически не бывает ниже 20 и выше 80
        guard (20...80).contains(value) else {
            res.reason = tr("неправдоподобный результат \(Int(value.rounded())), пробежка пропущена", "implausible result \(Int(value.rounded())), run skipped")
            return res
        }
        res.value = value
        return res
    }

    /// Взвешенное среднее за 30 дней: свежие пробежки весят больше
    static func smoothed(_ list: [(start: Int, est: VO2Estimate)], at: Int) -> Double? {
        let use = list.filter { $0.est.value != nil && $0.start <= at && at - $0.start <= 30 * 1440 }
        guard !use.isEmpty else { return nil }
        var sw = 0.0, s = 0.0
        for r in use {
            let age = Double(at - r.start) / 1440
            let w = exp(-age / 12) * min(1, Double(r.est.valid) / 20)
            sw += w; s += w * r.est.value!
        }
        return sw > 0 ? s / sw : nil
    }

    /// Прогноз времени на дистанции по Дэниелсу (VDOT ≈ VO2max), минуты
    static func raceTime(vo2max: Double, meters: Double) -> Double {
        func f(_ t: Double) -> Double {
            let v = meters / t, vo2 = vo2ForSpeed(v)
            let pct = 0.8 + 0.1894393 * exp(-0.012778 * t) + 0.2989558 * exp(-0.1932605 * t)
            return vo2 / pct - vo2max
        }
        var lo = 5.0, hi = 600.0
        for _ in 0..<60 { let mid = (lo + hi) / 2; if f(mid) > 0 { lo = mid } else { hi = mid } }
        return (lo + hi) / 2
    }

    static func category(_ v: Double, age: Int) -> String {
        // нормы для мужчин 30–39 (ACSM), как в демо
        let norms: [(Double, String)] = [(0, tr("Низкий", "Poor")), (35, tr("Ниже среднего", "Below average")), (40, tr("Средний", "Average")),
                                         (44, tr("Хороший", "Good")), (49, tr("Отличный", "Excellent")), (54, tr("Превосходный", "Superior"))]
        var c = norms[0].1
        for (lo, n) in norms where v >= lo { c = n }
        return c
    }
}
