import Foundation
import HealthKit

/// Доступ к Здоровью на самих часах
enum WatchHealth {
    static let store = HKHealthStore()

    static var readTypes: Set<HKObjectType> {
        [HKQuantityType(.heartRate), HKQuantityType(.stepCount), HKQuantityType(.heartRateVariabilitySDNN),
         HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
    }

    static func authorize() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(toShare: [], read: readTypes)
    }

    static func samples(_ type: HKSampleType, from: Date, to: Date) async -> [HKSample] {
        await withCheckedContinuation { c in
            let p = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
            let q = HKSampleQuery(sampleType: type, predicate: p, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, _ in
                c.resume(returning: s ?? [])
            }
            store.execute(q)
        }
    }
}

/// Резерв на часах без телефона.
/// Берёт последнюю точку, посчитанную телефоном, и продолжает её по замерам часов
/// (пульс, шаги, тренировки, сон, ВСР) с шагом 5 минут — теми же формулами, что EnergyEngine на телефоне.
/// Когда телефон снова рядом, он присылает свой полный расчёт, и часы считают уже от него.
enum WatchEngine {
    // Те же коэффициенты, что EnergyConfig в приложении на телефоне
    private static let sleepRate: [String: Double] = ["deep": 15, "core": 10.5, "rem": 8.5, "awake": -1]
    private static let restCharge = 2.5
    private static let baseDrain = 1.5
    private static let stressDrain: [Int: Double] = [1: 1.0, 2: 2.5, 3: 4.0]
    private static let activityK = 0.24
    private static let activityMinDrain = 1.5
    private static let walkStepsPerSlot = 300.0
    private static let postWorkoutMin = 20.0
    private static let headroomFull = 102.0, headroomSpan = 60.0, headroomMin = 0.15
    private static let lo = 5.0, hi = 100.0
    private static let slot: TimeInterval = 300

    private static func clampV(_ v: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, v)) }

    static func extend(_ base: WatchSnapshot, now: Date = Date()) async -> WatchSnapshot {
        guard let asOf = base.asOf, let level0 = base.level, let rest = base.profRest,
              let hrr = base.profReserve, let hrvBase = base.hrvBase, HKHealthStore.isHealthDataAvailable() else { return base }
        let start = max(asOf, now.addingTimeInterval(-24 * 3600))
        let n = Int(now.timeIntervalSince(start) / slot)
        guard n >= 1 else { return base }
        let end = start.addingTimeInterval(Double(n) * slot)

        async let hrQ = WatchHealth.samples(HKQuantityType(.heartRate), from: start, to: end)
        async let stQ = WatchHealth.samples(HKQuantityType(.stepCount), from: start, to: end)
        async let hvQ = WatchHealth.samples(HKQuantityType(.heartRateVariabilitySDNN), from: start.addingTimeInterval(-12 * 3600), to: end)
        async let slQ = WatchHealth.samples(HKCategoryType(.sleepAnalysis), from: start, to: end)
        async let woQ = WatchHealth.samples(HKObjectType.workoutType(), from: start.addingTimeInterval(-3 * 3600), to: end)
        let (hrS, stS, hvS, slS, woS) = await (hrQ, stQ, hvQ, slQ, woQ)

        func idx(_ d: Date) -> Int { Int((d.timeIntervalSince(start) / slot).rounded(.down)) }

        // Пульс: средний за слот
        var hrSum = [Double](repeating: 0, count: n), hrCnt = [Int](repeating: 0, count: n)
        let bpm = HKUnit.count().unitDivided(by: .minute())
        for case let s as HKQuantitySample in hrS {
            let i = idx(s.startDate)
            guard i >= 0, i < n else { continue }
            hrSum[i] += s.quantity.doubleValue(for: bpm); hrCnt[i] += 1
        }

        // Шаги: делим каждый замер по слотам пропорционально времени
        var steps = [Double](repeating: 0, count: n)
        for case let s as HKQuantitySample in stS {
            let v = s.quantity.doubleValue(for: .count())
            let a = max(s.startDate, start), b = min(s.endDate, end)
            let total = max(1, s.endDate.timeIntervalSince(s.startDate))
            if b <= a { let i = idx(s.startDate); if i >= 0, i < n { steps[i] += v }; continue }
            var t = a
            while t < b {
                let i = idx(t)
                let slotEnd = start.addingTimeInterval(Double(i + 1) * slot)
                let e = min(b, slotEnd)
                if i >= 0, i < n { steps[i] += v * e.timeIntervalSince(t) / total }
                t = e
            }
        }

        // Сон: стадия в слоте (по середине слота); стадии важнее «просто сна»
        var stage = [String?](repeating: nil, count: n)
        var staged = [Bool](repeating: false, count: n)
        for case let s as HKCategorySample in slS {
            let name: String?
            var isStaged = true
            switch HKCategoryValueSleepAnalysis(rawValue: s.value) {
            case .asleepDeep: name = "deep"
            case .asleepCore: name = "core"
            case .asleepUnspecified: name = "core"; isStaged = false
            case .asleepREM: name = "rem"
            case .awake: name = "awake"
            default: name = nil
            }
            let a = max(0, idx(s.startDate)), b = min(n, idx(s.endDate) + 1)
            guard let name, a < b else { continue }
            for i in a..<b {
                let mid = start.addingTimeInterval((Double(i) + 0.5) * slot)
                guard mid >= s.startDate, mid < s.endDate else { continue }
                if staged[i] && !isStaged { continue }
                stage[i] = name; staged[i] = isStaged
            }
        }

        // Тренировки + 20 минут после
        let workouts: [(Date, Date)] = woS.map { ($0.startDate, $0.endDate.addingTimeInterval(postWorkoutMin * 60)) }

        // ВСР: последний замер на момент слота
        let ms = HKUnit.secondUnit(with: .milli)
        let hrv = hvS.compactMap { $0 as? HKQuantitySample }.map { ($0.startDate, $0.quantity.doubleValue(for: ms)) }.sorted { $0.0 < $1.0 }
        var hvI = 0
        var lastHRV = base.lastHRV ?? hrvBase

        // Сегодняшние итоги от телефона
        var out = base
        let cal = Calendar.current
        var day = cal.startOfDay(for: base.generated)
        let names = (sleep: base.t("Сон", "Sleep"), rest: base.t("Отдых", "Rest"), base: base.t("Фон", "Baseline"),
                     stress: base.t("Стресс", "Stress"), act: base.t("Активность", "Activity"))
        var cats: [String: Double] = [:]
        for it in base.gained { cats[it.name, default: 0] += it.value }
        for it in base.lost { cats[it.name, default: 0] -= it.value }
        var stepsToday = Double(base.steps ?? 0)

        var L = level0
        var lastHR: (Int, Date)?
        for i in 0..<n {
            let t = start.addingTimeInterval(Double(i) * slot)
            if cal.startOfDay(for: t) != day {
                // новый день: итоги дня с нуля
                day = cal.startOfDay(for: t)
                cats = [:]; stepsToday = 0
                out.hourly = [Double](repeating: 0, count: 24); out.hoursDone = 0
                out.hrDay = [Double?](repeating: nil, count: 144)
                out.hrMax = nil; out.hrMaxAt = nil; out.hrMin = nil; out.hrMinAt = nil
            }
            while hvI < hrv.count, hrv[hvI].0 <= t { lastHRV = hrv[hvI].1; hvI += 1 }
            let hr: Double? = hrCnt[i] > 0 ? hrSum[i] / Double(hrCnt[i]) : nil
            let st = stage[i], stp = steps[i]
            stepsToday += stp

            let minuteOfDay = Int(t.timeIntervalSince(day) / 60)
            if let hr {
                lastHR = (Int(hr.rounded()), t)
                let j = min(143, max(0, minuteOfDay / 10))
                if out.hrDay.count == 144 {
                    out.hrDay[j] = out.hrDay[j].map { ($0 + hr) / 2 } ?? hr
                }
                if out.hrMax == nil || Int(hr.rounded()) > out.hrMax! { out.hrMax = Int(hr.rounded()); out.hrMaxAt = t }
                if out.hrMin == nil || Int(hr.rounded()) < out.hrMin! { out.hrMin = Int(hr.rounded()); out.hrMinAt = t }
            }
            if st == nil && hr == nil { continue } // нет данных — уровень не меняется

            let dt = slot / 3600
            let head = clampV((headroomFull - L) / headroomSpan, headroomMin, 1)
            var pSleep = 0.0, pRest = 0.0, pBase = 0.0, pStress = 0.0, pAct = 0.0
            let inWo = workouts.contains { t >= $0.0 && t < $0.1 }
            if let st {
                pSleep = st == "awake" ? sleepRate["awake"]! * dt : sleepRate[st]! * head * dt
            } else if inWo || stp >= walkStepsPerSlot {
                let x = clampV(((hr ?? rest) - rest) / hrr, 0, 1)
                let trimp = x * 0.64 * exp(1.92 * x)
                pAct = -max(activityMinDrain, activityK * trimp * 60) * dt
            } else if let hr {
                let sHR = (hr - rest - 4) / (0.4 * hrr) * 100
                let sHRV = (1.1 - lastHRV / hrvBase) / 0.5 * 100
                let stress = clampV(0.75 * clampV(sHR, 0, 100) + 0.25 * clampV(sHRV, 0, 100), 0, 100).rounded()
                let zone = stress <= 25 ? 0 : stress <= 50 ? 1 : stress <= 75 ? 2 : 3
                pBase = -baseDrain * dt
                if zone == 0 { pRest = restCharge * head * dt } else { pStress = -(stressDrain[zone] ?? 0) * dt }
            }
            let total = pSleep + pRest + pBase + pStress + pAct
            let nL = clampV(L + total, lo, hi), actual = nL - L
            if abs(actual - total) > 1e-9 {
                // упёрлись в границу: урезаем вклад, как на телефоне
                let pos = [pSleep, pRest].filter { $0 > 0 }.reduce(0, +)
                let neg = [pSleep, pBase, pStress, pAct].filter { $0 < 0 }.reduce(0, +)
                if actual >= neg && pos > 0 {
                    let k = (actual - neg) / pos
                    if pSleep > 0 { pSleep *= k }
                    if pRest > 0 { pRest *= k }
                } else {
                    if pSleep > 0 { pSleep = 0 }
                    if pRest > 0 { pRest = 0 }
                    let k = neg != 0 ? actual / neg : 0
                    if pSleep < 0 { pSleep *= k }
                    pBase *= k; pStress *= k; pAct *= k
                }
            }
            cats[names.sleep, default: 0] += pSleep
            cats[names.rest, default: 0] += pRest
            cats[names.base, default: 0] += pBase
            cats[names.stress, default: 0] += pStress
            cats[names.act, default: 0] += pAct
            let h = min(23, max(0, minuteOfDay / 60))
            if out.hourly.count == 24 { out.hourly[h] += actual }
            out.hoursDone = max(out.hoursDone, h + 1)
            L = nL
        }

        let order = [names.sleep, names.rest, names.base, names.stress, names.act]
        out.gained = order.compactMap { k in cats[k].flatMap { $0 >= 0.5 ? WatchSnapshot.Item(name: k, value: $0.rounded()) : nil } }
        out.lost = order.compactMap { k in cats[k].flatMap { $0 <= -0.5 ? WatchSnapshot.Item(name: k, value: (-$0).rounded()) : nil } }
        out.charged = Int(cats.values.filter { $0 > 0 }.reduce(0, +).rounded())
        out.spent = Int((-cats.values.filter { $0 < 0 }.reduce(0, +)).rounded())
        out.reserve = Int(L.rounded())
        out.steps = Int(stepsToday.rounded())
        if let lastHR, lastHR.1 >= (out.hrNowAt ?? .distantPast) { out.hrNow = lastHR.0; out.hrNowAt = lastHR.1 }
        out.watchUntil = end
        return out
    }
}
