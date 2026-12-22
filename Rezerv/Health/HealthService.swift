import Foundation
import HealthKit
import CoreLocation

/// Чтение Apple Health (HealthKit) и раскладка данных в модель движка.
final class HealthService {
    static let shared = HealthService()
    let store = HKHealthStore()

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Маршрут тренировки (GPS) для карты. На часах не нужен — там карту не показываем.
    var fetchRoutes = true

    // MARK: Типы данных

    let heartRate = HKQuantityType(.heartRate)
    let hrv = HKQuantityType(.heartRateVariabilitySDNN)
    let restingHR = HKQuantityType(.restingHeartRate)
    let steps = HKQuantityType(.stepCount)
    let respiratory = HKQuantityType(.respiratoryRate)
    let spo2 = HKQuantityType(.oxygenSaturation)
    let vo2max = HKQuantityType(.vo2Max)
    let distanceRun = HKQuantityType(.distanceWalkingRunning)
    let distanceBike = HKQuantityType(.distanceCycling)
    let distanceSwim = HKQuantityType(.distanceSwimming)
    let flights = HKQuantityType(.flightsClimbed)
    let bodyMass = HKQuantityType(.bodyMass)
    let activeEnergy = HKQuantityType(.activeEnergyBurned)
    let hrRecovery = HKQuantityType(.heartRateRecoveryOneMinute)
    let sleep = HKCategoryType(.sleepAnalysis)

    var readTypes: Set<HKObjectType> {
        [heartRate, hrv, restingHR, steps, respiratory, spo2, vo2max, distanceRun, distanceBike, distanceSwim, bodyMass,
         activeEnergy, hrRecovery, sleep, flights, HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
         HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)]
    }

    private let bpm = HKUnit.count().unitDivided(by: .minute())
    private let ms = HKUnit.secondUnit(with: .milli)

    // MARK: Доступ

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: readTypes)
        UserDefaults.standard.set(Self.authVersion, forKey: "authVersion")
    }

    /// Номер набора типов данных. Когда добавляем новый тип (например, этажи), увеличиваем —
    /// и приложение один раз заново спросит доступ к новому пункту.
    static let authVersion = 3
    var needsNewAuthorization: Bool { UserDefaults.standard.integer(forKey: "authVersion") < Self.authVersion }

    /// Фоновая доставка: iOS будит приложение, когда в Здоровье появляются новые данные.
    /// Пульс сюда не входит: часы пишут его каждые несколько минут, и приложение просыпалось бы слишком часто.
    func startBackgroundObservers(onUpdate: @escaping @Sendable (_ urgent: Bool) async -> Void) {
        store.disableBackgroundDelivery(for: heartRate) { _, _ in }
        let types: [(HKSampleType, HKUpdateFrequency)] = [
            (HKObjectType.workoutType(), .immediate), (sleep, .immediate),
            (hrv, .hourly), (restingHR, .hourly),
        ]
        for (type, freq) in types {
            let q = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else { completion(); return }
                Task {
                    await onUpdate(freq == .immediate)
                    completion()
                }
            }
            store.execute(q)
            store.enableBackgroundDelivery(for: type, frequency: freq) { _, _ in }
        }
    }

    // MARK: Базовые запросы

    private func predicate(_ a: Date, _ b: Date) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: a, end: b, options: [])
    }

    func quantitySamples(_ type: HKQuantityType, _ a: Date, _ b: Date) async throws -> [HKQuantitySample] {
        let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: predicate(a, b))],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        return try await d.result(for: store)
    }

    func categorySamples(_ type: HKCategoryType, _ a: Date, _ b: Date) async throws -> [HKCategorySample] {
        let d = HKSampleQueryDescriptor(predicates: [.categorySample(type: type, predicate: predicate(a, b))],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        return try await d.result(for: store)
    }

    /// Тренировки без дублей и «мусора» сторонних приложений
    func workouts(_ a: Date, _ b: Date) async throws -> [HKWorkout] {
        let d = HKSampleQueryDescriptor(predicates: [.workout(predicate(a, b))],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        return Self.clean(try await d.result(for: store))
    }

    static func isApple(_ w: HKWorkout) -> Bool {
        w.sourceRevision.source.bundleIdentifier.lowercased().hasPrefix("com.apple")
    }

    /// 1) Записи сторонних приложений без дистанции и калорий (например, DJI Fly пишет «бег» на время полёта дрона) отбрасываем.
    /// 2) Если две тренировки перекрываются больше чем на половину более длинной (Strava копирует тренировку часов),
    ///    оставляем одну: сначала записанную самими Apple Watch, затем более длинную.
    static func clean(_ list: [HKWorkout]) -> [HKWorkout] {
        let energy = HKQuantityType(.activeEnergyBurned)
        let distTypes = [HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming)]
        func hasData(_ w: HKWorkout) -> Bool {
            if (w.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0) > 1 { return true }
            return distTypes.contains { (w.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) ?? 0) > 50 }
        }
        let real = list.filter { w in w.duration >= 3 * 60 && (isApple(w) || hasData(w)) }
        let ranked = real.sorted { x, y in
            if isApple(x) != isApple(y) { return isApple(x) }
            return x.duration > y.duration
        }
        var kept: [HKWorkout] = []
        for w in ranked {
            let dup = kept.contains { k in
                let o = min(w.endDate, k.endDate).timeIntervalSince(max(w.startDate, k.startDate))
                return o > 0.5 * max(w.duration, k.duration)
            }
            if !dup { kept.append(w) }
        }
        return kept.sorted { $0.startDate < $1.startDate }
    }

    /// Дистанция тренировки, которую показывают «Фитнес» и «Здоровье», м
    static func officialDistance(_ w: HKWorkout) -> Double? {
        let types: [HKQuantityType] = [HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming)]
        for t in types {
            if let v = w.statistics(for: t)?.sumQuantity()?.doubleValue(for: .meter()), v > 0 { return v }
        }
        return w.totalDistance?.doubleValue(for: .meter())
    }

    /// Паузы тренировки (ручные и автопаузы), секунды от старта: [[начало, конец], …]
    static func pauses(_ w: HKWorkout) -> [[Double]] {
        let a = w.startDate, total = w.endDate.timeIntervalSince(a)
        var out: [[Double]] = [], open: Double? = nil
        for e in (w.workoutEvents ?? []).sorted(by: { $0.dateInterval.start < $1.dateInterval.start }) {
            let t = e.dateInterval.start.timeIntervalSince(a)
            switch e.type {
            case .pause, .motionPaused: if open == nil { open = max(0, t) }
            case .resume, .motionResumed:
                if let o = open { if t > o { out.append([o, min(total, t)]) }; open = nil }
            default: break
            }
        }
        if let o = open, total > o { out.append([o, total]) }
        return out
    }

    /// Секунда «времени в движении» для секунды от старта; nil — момент внутри паузы
    static func activeSeconds(_ t: Double, pauses: [[Double]]) -> Double? {
        var paused = 0.0
        for p in pauses where p.count == 2 {
            if t >= p[1] { paused += p[1] - p[0] }
            else if t > p[0] { return nil }
        }
        return t - paused
    }

    /// Образцы одного источника: дистанцию и шаги пишут и iPhone, и часы, сумма двух источников удваивает скорость.
    /// Берём источник самой тренировки, а если у него нет образцов — источник с наибольшим количеством.
    static func oneSource(_ samples: [HKQuantitySample], prefer: HKSource) -> [HKQuantitySample] {
        let groups = Dictionary(grouping: samples) { $0.sourceRevision.source.bundleIdentifier }
        if let own = groups[prefer.bundleIdentifier], !own.isEmpty { return own }
        return groups.values.max { $0.count < $1.count } ?? []
    }

    /// Замеры HRV (SDNN, мс). HealthKit иногда отдаёт пустой список, хотя замеры есть,
    /// поэтому: повтор запроса, затем почасовые средние, и всё прочитанное хранится на телефоне,
    /// чтобы HRV не пропадал после очередного обновления.
    func hrvValues(_ a: Date, _ b: Date) async -> [(date: Date, value: Double)] {
        var got = (try? await quantitySamples(hrv, a, b)) ?? []
        if got.isEmpty {
            try? await Task.sleep(nanoseconds: 700_000_000)
            got = (try? await quantitySamples(hrv, a, b)) ?? []
        }
        var vals: [(date: Date, value: Double)] = got.map { (date: $0.startDate, value: $0.quantity.doubleValue(for: ms)) }
        if vals.isEmpty, let st = try? await statistics(hrv, a, b, every: DateComponents(hour: 1), options: .discreteAverage) {
            vals = st.compactMap { x in x.averageQuantity().map { (date: x.startDate, value: $0.doubleValue(for: ms)) } }
        }
        HRVStore.shared.merge(vals)
        HRVStore.shared.lastFresh = vals.count
        return HRVStore.shared.values(a, b)
    }

    /// Шаги по 5 минут. HealthKit иногда отдаёт пустой ответ за день, где шаги были,
    /// поэтому: повтор запроса, а хороший день, прочитанный раньше, пустым не затираем.
    private func stepValues(base: Date, slots: Int, now: Date) async -> [Double] {
        func read() async -> [Double] {
            var out = [Double](repeating: 0, count: slots)
            for s in (try? await statistics(steps, base, now, every: DateComponents(minute: 5), options: .cumulativeSum)) ?? [] {
                let i = Int((s.startDate.timeIntervalSince(base) / 300).rounded(.down))
                if i >= 0 && i < slots { out[i] = s.sumQuantity()?.doubleValue(for: .count()) ?? 0 }
            }
            return out
        }
        var v = await read()
        let store = StepStore.shared
        if store.isPoorer(v, base: base) || !v.contains(where: { $0 > 0 }) {
            try? await Task.sleep(nanoseconds: 700_000_000)
            let again = await read()
            if again.reduce(0, +) > v.reduce(0, +) { v = again }
        }
        return store.merge(v, base: base)
    }

    func statistics(_ type: HKQuantityType, _ a: Date, _ b: Date, every: DateComponents,
                    options: HKStatisticsOptions) async throws -> [HKStatistics] {
        let d = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate(a, b)),
            options: options, anchorDate: a, intervalComponents: every)
        let c = try await d.result(for: store)
        var out: [HKStatistics] = []
        c.enumerateStatistics(from: a, to: b) { s, _ in out.append(s) }
        return out
    }

    // MARK: Профиль

    func loadProfile(now: Date) async -> Profile {
        await loadProfileChecked(now: now) ?? Profile()
    }

    /// Профиль или nil, если Здоровье ничего не отдало (телефон заблокирован, фоновое обновление).
    /// Раньше в таком случае возвращались значения по умолчанию (32 года, 78 кг, пульс покоя 56),
    /// и весь день резерв, нагрузка и зоны считались по чужому профилю.
    func loadProfileChecked(now: Date) async -> Profile? {
        var P = Profile()
        var got = 0
        let cal = Calendar.current
        if let dob = try? store.dateOfBirthComponents(), let d = cal.date(from: dob) {
            P.age = cal.dateComponents([.year], from: d, to: now).year ?? P.age
        }
        if let sex = try? store.biologicalSex().biologicalSex { P.female = sex == .female }
        let tanaka = (208 - 0.7 * Double(P.age)).rounded()
        P.maxHR = tanaka
        if let w = try? await quantitySamples(bodyMass, now.addingTimeInterval(-365 * 86400), now).last {
            P.weight = w.quantity.doubleValue(for: .gramUnit(with: .kilo))
            got += 1
        }
        let d30 = now.addingTimeInterval(-30 * 86400)
        if let r = try? await quantitySamples(restingHR, d30, now), !r.isEmpty {
            let v = r.map { $0.quantity.doubleValue(for: bpm) }.sorted()
            P.restingHR = v[v.count / 2].rounded()
            got += 1
        }
        let h = await hrvValues(d30, now)
        if !h.isEmpty {
            P.hrvBaseline = (mean(h.map(\.value)) * 10).rounded() / 10
            got += 1
        }
        // Макс. пульс: третий по величине дневной максимум за 180 дней (единичные выбросы датчика отбрасываем)
        if let s = try? await statistics(heartRate, now.addingTimeInterval(-180 * 86400), now,
                                         every: DateComponents(day: 1), options: .discreteMax) {
            let peaks = s.compactMap { $0.maximumQuantity()?.doubleValue(for: bpm) }.sorted(by: >)
            if peaks.count >= 3, peaks[2] >= tanaka - 15, peaks[2] <= 220 { P.maxHR = peaks[2].rounded() }
            if !peaks.isEmpty { got += 1 }
        }
        return got > 0 ? P : nil
    }

    // MARK: Неделя для движка

    /// Загружает 8 дней: день 0 — разгонный (для непрерывности уровня), 1…7 — отображаемая неделя, 7 — сегодня.
    /// Часы берут 2 дня (вчера и сегодня) и без пробежек за 90 дней.
    /// `archive` — прошлая неделя для просмотра: кэш пульса текущей недели не трогаем.
    func loadWeek(now: Date, cache: WorkoutCache, days: Int = 8, withRuns: Bool = true, archive: Bool = false) async throws -> RawData {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: now))!
        let slots = days * 288
        func minute(_ d: Date) -> Int { Int((d.timeIntervalSince(base) / 60).rounded(.down)) }

        // Пульс: старые дни берём из кэша, из Здоровья читаем только то, чего в кэше нет
        let hrCache = HRSlotCache.shared
        let hrFrom = archive ? base : hrCache.readFrom(base: base)
        async let hrS = quantitySamples(heartRate, hrFrom, now)
        async let stepS = stepValues(base: base, slots: slots, now: now)
        async let hrvS = hrvValues(base.addingTimeInterval(-43200), now)
        async let sleepS = categorySamples(sleep, base.addingTimeInterval(-43200), now)
        async let respS = quantitySamples(respiratory, base, now)
        async let spoS = quantitySamples(spo2, base, now)
        async let rhrStats = statistics(restingHR, base, now, every: DateComponents(day: 1), options: .discreteAverage)
        async let vo2S = quantitySamples(vo2max, base.addingTimeInterval(withRuns ? -90 * 86400 : 0), now)
        async let distStats = statistics(distanceRun, base, now, every: DateComponents(hour: 1), options: .cumulativeSum)
        async let flightStats = statistics(flights, base, now, every: DateComponents(hour: 1), options: .cumulativeSum)

        // Пульс по 5-мин слотам
        let hrSamples = try await hrS
        var hrSum = [Double](repeating: 0, count: slots), hrCnt = [Double](repeating: 0, count: slots)
        for s in hrSamples {
            let i = minute(s.startDate) / 5
            guard i >= 0 && i < slots else { continue }
            hrSum[i] += s.quantity.doubleValue(for: bpm); hrCnt[i] += 1
        }
        var hrSlots: [Double?] = (0..<slots).map { hrCnt[$0] > 0 ? (hrSum[$0] / hrCnt[$0]).rounded() : nil }
        let firstFresh = max(0, minute(hrFrom) / 5)
        for i in 0..<min(firstFresh, slots) {
            hrSlots[i] = hrCache.value(at: base.addingTimeInterval(TimeInterval(i * 300)))
        }
        if !archive { hrCache.store(base: base, slots: hrSlots, stableUntil: now.addingTimeInterval(-HRSlotCache.settle)) }

        let stepSlots = await stepS

        var hourDist = [Double](repeating: 0, count: days * 24), hourFl = [Double](repeating: 0, count: days * 24)
        for s in (try? await distStats) ?? [] {
            let i = minute(s.startDate) / 60
            if i >= 0 && i < hourDist.count { hourDist[i] = s.sumQuantity()?.doubleValue(for: .meter()) ?? 0 }
        }
        for s in (try? await flightStats) ?? [] {
            let i = minute(s.startDate) / 60
            if i >= 0 && i < hourFl.count { hourFl[i] = s.sumQuantity()?.doubleValue(for: .count()) ?? 0 }
        }

        let hrvVals = await hrvS.map { TimedValue(t: minute($0.date), value: $0.value) }
        let respVals = try await respS.map { TimedValue(t: minute($0.startDate), value: $0.quantity.doubleValue(for: bpm)) }
        let spoVals = try await spoS.map { TimedValue(t: minute($0.startDate), value: $0.quantity.doubleValue(for: .percent()) * 100) }
        let vo2Unit = HKUnit(from: "ml/kg*min")
        let vo2Vals = try await vo2S.map { TimedValue(t: minute($0.startDate), value: $0.quantity.doubleValue(for: vo2Unit)) }

        var rhr = [Double?](repeating: nil, count: days)
        for s in try await rhrStats {
            let k = minute(s.startDate) / 1440
            if k >= 0 && k < days { rhr[k] = s.averageQuantity()?.doubleValue(for: bpm) }
        }

        // Сон
        let (sleepSlots, windows) = buildSleep(try await sleepS, base: base, minute: minute, slots: slots, days: days)

        // Тренировки недели (пульс берём из уже загруженных образцов)
        let weekWorkouts = try await workouts(base, now)
        var week: [WorkoutRecord] = []
        for w in weekWorkouts where w.duration >= 180 {
            // пульс из общей выборки подходит, только если она покрывает всю тренировку
            week.append(try await record(for: w, minute: minute, cache: cache, hrSamples: w.startDate >= hrFrom ? hrSamples : nil))
        }
        // Пробежки за 90 дней для VO2max
        let longAgo = base.addingTimeInterval(-83 * 86400)
        let runs = withRuns ? try await workouts(longAgo, now).filter { $0.workoutActivityType == .running && $0.duration >= 15 * 60 } : []
        var all: [WorkoutRecord] = []
        for w in runs {
            if let r = week.first(where: { $0.id == w.uuid }) { all.append(r); continue }
            all.append(try await record(for: w, minute: minute, cache: cache, hrSamples: nil))
        }
        cache.save()

        return RawData(base: base, days: days, heartRate: hrSlots, steps: stepSlots, hrv: hrvVals, sleep: sleepSlots,
                       respiratory: respVals, spo2: spoVals, restingHR: rhr, sleepWindows: windows,
                       workouts: week, allWorkouts: all, vo2Apple: vo2Vals,
                       hourDistance: hourDist, hourFlights: hourFl)
    }

    // MARK: История для аналитики нагрузки

    /// Год тренировок (поминутный пульс) и дневных показателей.
    func loadHistory(now: Date, cache: LoadCache, healthDays: Int = TrainingHistory.healthDays,
                     workoutDays: Int = TrainingHistory.workoutDays) async throws -> TrainingHistory {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let wStart = cal.date(byAdding: .day, value: -(workoutDays - 1), to: today)!
        let dStart = cal.date(byAdding: .day, value: -(healthDays - 1), to: today)!
        let n = healthDays
        func dayIndex(_ d: Date) -> Int { cal.dateComponents([.day], from: dStart, to: cal.startOfDay(for: d)).day ?? -1 }

        async let rhrStats = statistics(restingHR, dStart, now, every: DateComponents(day: 1), options: .discreteAverage)
        async let respStats = statistics(respiratory, dStart, now, every: DateComponents(day: 1), options: .discreteAverage)
        async let hrvS = hrvValues(dStart.addingTimeInterval(-6 * 3600), now)
        async let sleepS = categorySamples(sleep, dStart.addingTimeInterval(-6 * 3600), now)
        async let woS = workouts(wStart, now)
        async let stepDay = statistics(steps, dStart, now, every: DateComponents(day: 1), options: .cumulativeSum)
        async let distDay = statistics(distanceRun, dStart, now, every: DateComponents(day: 1), options: .cumulativeSum)
        async let flDay = statistics(flights, dStart, now, every: DateComponents(day: 1), options: .cumulativeSum)

        var days = (0..<n).map { DailyHealth(date: cal.date(byAdding: .day, value: $0, to: dStart)!) }
        for s in try await rhrStats {
            let k = dayIndex(s.startDate)
            if k >= 0 && k < n { days[k].rhr = s.averageQuantity()?.doubleValue(for: bpm) }
        }
        for s in try await respStats {
            let k = dayIndex(s.startDate)
            if k >= 0 && k < n { days[k].resp = s.averageQuantity()?.doubleValue(for: bpm) }
        }

        // Шаги, дистанция ходьбы и бега, этажи (Здоровье само убирает дубли iPhone и часов)
        for s in (try? await stepDay) ?? [] {
            let k = dayIndex(s.startDate)
            if k >= 0 && k < n, let v = s.sumQuantity()?.doubleValue(for: .count()) { days[k].steps = v }
        }
        for s in (try? await distDay) ?? [] {
            let k = dayIndex(s.startDate)
            if k >= 0 && k < n, let v = s.sumQuantity()?.doubleValue(for: .meter()) { days[k].distance = v }
        }
        for s in (try? await flDay) ?? [] {
            let k = dayIndex(s.startDate)
            if k >= 0 && k < n, let v = s.sumQuantity()?.doubleValue(for: .count()) { days[k].flights = v }
        }

        // Сон: та же очистка и те же ночи, что и на экране сна (ночь относится к дню пробуждения)
        var nightSpan: [Int: (Date, Date)] = [:]
        let sessions = Self.sleepSessions(Self.cleanSleep(try await sleepS))
        for (day, main) in Self.mainSleepByDay(sessions) {
            let k = dayIndex(day)
            guard k >= 0 && k < n, main.asleepMin >= 60 else { continue }
            days[k].sleepMin = Double(main.asleepMin)
            let ref = cal.date(byAdding: .hour, value: -6, to: days[k].date)!  // 18:00 накануне
            days[k].sleepOnset = main.start.timeIntervalSince(ref) / 60
            days[k].sleepWake = main.end.timeIntervalSince(ref) / 60
            nightSpan[k] = (main.start, main.end)
        }

        // HRV: среднее за ночь, если были замеры во сне, иначе среднее утренних замеров
        var hrvNight: [Int: [Double]] = [:], hrvDay: [Int: [Double]] = [:]
        for s in await hrvS {
            let v = s.value
            let k = dayIndex(s.date.addingTimeInterval(3 * 3600))
            guard k >= 0 && k < n else { continue }
            if let sp = nightSpan[k], s.date >= sp.0, s.date <= sp.1 { hrvNight[k, default: []].append(v) }
            // запасной вариант без ночных замеров — только утренние (до 10:00): дневные HRV скачут от кофе, работы и тренировок
            let kd = dayIndex(s.date)
            if kd >= 0 && kd < n, cal.component(.hour, from: s.date) < 10 { hrvDay[kd, default: []].append(v) }
        }
        for k in 0..<n {
            if let a = hrvNight[k], !a.isEmpty { days[k].hrv = mean(a) }
            else if let a = hrvDay[k], !a.isEmpty { days[k].hrv = mean(a) }
        }

        // Средний пульс за ночь (по целым часам сна) за последние недели — норма для качества сна и проверка пульса покоя
        let hrStart = max(dStart, cal.date(byAdding: .day, value: -45, to: today)!).addingTimeInterval(-6 * 3600)
        var nightHR: [Int: [Double]] = [:]
        for s in (try? await statistics(heartRate, hrStart, now, every: DateComponents(hour: 1), options: .discreteAverage)) ?? [] {
            guard let v = s.averageQuantity()?.doubleValue(for: bpm) else { continue }
            let k = dayIndex(s.startDate.addingTimeInterval(3 * 3600))
            if let sp = nightSpan[k], s.startDate >= sp.0, s.endDate <= sp.1 { nightHR[k, default: []].append(v) }
        }
        for (k, v) in nightHR where v.count >= 2 { days[k].hrNight = mean(v) }

        // Тренировки: поминутный пульс, кэшируются
        var loads: [LoadWorkout] = []
        for w in try await woS where w.duration >= 10 * 60 {
            if let c = cache.get(w.uuid) { loads.append(c); continue }
            let info = WorkoutTypeInfo.of(w.workoutActivityType)
            let dur = max(1, Int((w.duration / 60).rounded()))
            let hrs = (try? await quantitySamples(heartRate, w.startDate, w.endDate)) ?? []
            var sum = [Double](repeating: 0, count: dur), cnt = [Double](repeating: 0, count: dur)
            // минуты считаем по времени в движении: пульс во время пауз пропускаем, иначе конец тренировки обрезался
            let pz = Self.pauses(w)
            for s in hrs {
                guard let t = Self.activeSeconds(s.startDate.timeIntervalSince(w.startDate), pauses: pz) else { continue }
                let i = Int(t / 60)
                if i >= 0 && i < dur { sum[i] += s.quantity.doubleValue(for: bpm); cnt[i] += 1 }
            }
            var perMin = (0..<dur).map { cnt[$0] > 0 ? Int((sum[$0] / cnt[$0]).rounded()) : 0 }
            // короткие пропуски датчика заполняем последним значением
            var last = 0, gap = 0
            for i in perMin.indices {
                if perMin[i] > 0 { last = perMin[i]; gap = 0 }
                else if last > 0 && gap < 5 { perMin[i] = last; gap += 1 }
            }
            let hasDistance = info.isRun || info.isWalk || info.isBike || w.workoutActivityType == .swimming
            let dist = hasDistance ? (Self.officialDistance(w) ?? 0) : 0
            let kcal = w.statistics(for: activeEnergy)?.sumQuantity()?.doubleValue(for: .kilocalorie())
            let r = LoadWorkout(id: w.uuid, start: w.startDate, minutes: dur, activity: w.workoutActivityType.rawValue,
                                group: info.group, hr: perMin, distance: dist, kcal: kcal)
            loads.append(r)
            if w.endDate < now.addingTimeInterval(-3600) { cache.put(r) }
        }
        cache.save()
        return TrainingHistory(today: today, workouts: loads.sorted { $0.start < $1.start }, days: days)
    }

    // MARK: Сон

    struct SleepSeg { var s: Date; var e: Date; var st: SleepStage }

    struct SleepSession {
        var start: Date
        var end: Date
        var segs: [SleepSeg]
        /// Минуты по стадиям, округлённые как в «Здоровье»
        var stages: [SleepStage: Int] {
            var sec: [SleepStage: Double] = [:]
            for g in segs { sec[g.st, default: 0] += g.e.timeIntervalSince(g.s) }
            var out: [SleepStage: Int] = [.deep: 0, .core: 0, .rem: 0, .awake: 0]
            for (k, v) in sec { out[k] = Int((v / 60).rounded()) }
            return out
        }
        var asleepMin: Int { let st = stages; return (st[.deep] ?? 0) + (st[.core] ?? 0) + (st[.rem] ?? 0) }
        var firstAsleep: Date? { segs.first { $0.st != .awake }?.s }
    }

    static func sleepStage(_ v: Int) -> SleepStage? {
        switch HKCategoryValueSleepAnalysis(rawValue: v) {
        case .asleepDeep: return .deep
        case .asleepCore, .asleepUnspecified: return .core
        case .asleepREM: return .rem
        case .awake: return .awake
        default: return nil // inBed не используем
        }
    }

    /// Сегменты сна без перекрытий.
    /// Сон пишут несколько источников (Apple Watch, iPhone, сторонние приложения), и их записи накладываются.
    /// Берём лучший источник (со стадиями — Apple Watch), а записи других источников — только в те ночи,
    /// где лучшего источника нет. Так сон не удваивается и «просто сон» не смешивается со стадиями.
    static func cleanSleep(_ samples: [HKCategorySample]) -> [SleepSeg] {
        let stagedRaw = Set([HKCategoryValueSleepAnalysis.asleepDeep, .asleepCore, .asleepREM].map(\.rawValue))
        let usable = samples.filter { sleepStage($0.value) != nil && $0.endDate > $0.startDate }
        let bySource = Dictionary(grouping: usable) { $0.sourceRevision.source.bundleIdentifier }
        func rank(_ k: String) -> (Int, Double) {
            let list = bySource[k] ?? []
            return (list.filter { stagedRaw.contains($0.value) }.count,
                    list.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) })
        }
        let order = bySource.keys.sorted { rank($0) > rank($1) }
        var out: [SleepSeg] = []
        var spans: [(Date, Date)] = []   // ночи, уже покрытые лучшими источниками (с запасом в час)
        for k in order {
            let list = (bySource[k] ?? []).sorted { $0.startDate < $1.startDate }
            var mine: [SleepSeg] = []
            for x in list {
                guard let st = sleepStage(x.value) else { continue }
                if spans.contains(where: { x.startDate < $0.1 && x.endDate > $0.0 }) { continue }
                var s = x.startDate
                if let l = mine.last, s < l.e { s = l.e }   // перекрытие внутри одного источника
                if x.endDate > s { mine.append(SleepSeg(s: s, e: x.endDate, st: st)) }
            }
            out += mine
            spans = sleepSessions(out.sorted { $0.s < $1.s })
                .map { ($0.start.addingTimeInterval(-3600), $0.end.addingTimeInterval(3600)) }
        }
        return out.sorted { $0.s < $1.s }
    }

    /// Сессии сна: сегменты с разрывом не больше 90 минут
    static func sleepSessions(_ segs: [SleepSeg]) -> [SleepSession] {
        var out: [SleepSession] = []
        for g in segs {
            if var l = out.last, g.s.timeIntervalSince(l.end) <= 90 * 60 {
                l.end = max(l.end, g.e); l.segs.append(g)
                out[out.count - 1] = l
            } else {
                out.append(SleepSession(start: g.s, end: g.e, segs: [g]))
            }
        }
        // сессии, где одно бодрствование, сном не считаем
        return out.filter { x in x.segs.contains { $0.st != .awake } }
    }

    /// Главный сон каждого дня: сессия, закончившаяся с 21:00 накануне до 21:00 этого дня, с наибольшим сном.
    /// Рваная ночь (уснул в 21:30, проснулся, снова уснул в 01:20) — это одна ночь: к главной сессии
    /// присоединяются куски сна, закончившиеся не раньше чем за 4 ч до её начала и начавшиеся не позже 2 ч после конца.
    /// Раньше брался только самый длинный кусок, и сон занижался (например, 4:40 вместо 6:15).
    static func mainSleepByDay(_ sessions: [SleepSession]) -> [(day: Date, session: SleepSession)] {
        let cal = Calendar.current
        var groups: [Date: [SleepSession]] = [:]
        for x in sessions {
            groups[cal.startOfDay(for: x.end.addingTimeInterval(3 * 3600)), default: []].append(x)
        }
        var out: [(day: Date, session: SleepSession)] = []
        for (day, list) in groups {
            guard let iMain = list.indices.max(by: { list[$0].asleepMin < list[$1].asleepMin }) else { continue }
            var main = list[iMain]
            let lo = main.start.addingTimeInterval(-4 * 3600), hi = main.end.addingTimeInterval(2 * 3600)
            for (i, x) in list.enumerated() where i != iMain && x.end > lo && x.start < hi {
                main.start = min(main.start, x.start)
                main.end = max(main.end, x.end)
                main.segs.append(contentsOf: x.segs)
            }
            main.segs.sort { $0.s < $1.s }
            out.append((day: day, session: main))
        }
        return out.sorted { $0.day < $1.day }
    }

    private func buildSleep(_ samples: [HKCategorySample], base: Date, minute: (Date) -> Int, slots: Int, days: Int)
        -> ([SleepStage?], [SleepWindow?]) {
        let clean = Self.cleanSleep(samples)
        let segs: [(s: Int, e: Int, st: SleepStage)] = clean.map { (minute($0.s), minute($0.e), $0.st) }

        // стадия слота — с наибольшим перекрытием
        var out = [SleepStage?](repeating: nil, count: slots)
        for g in segs {
            let a = max(0, g.s / 5), b = min(slots - 1, g.e / 5)
            guard a <= b else { continue }
            for i in a...b {
                let o = min(i * 5 + 5, g.e) - max(i * 5, g.s)
                guard o > 0 else { continue }
                if o >= 3 || out[i] == nil { out[i] = g.st }
            }
        }
        let cal = Calendar.current
        var windows = [SleepWindow?](repeating: nil, count: days)
        for (day, c) in Self.mainSleepByDay(Self.sleepSessions(clean)) {
            guard let k = cal.dateComponents([.day], from: base, to: day).day, k >= 0, k < days, c.asleepMin >= 30 else { continue }
            let s0 = c.start.timeIntervalSince(base) / 60, e0 = c.end.timeIntervalSince(base) / 60
            let st = Int((s0 / 5).rounded(.down)) * 5, en = Int((e0 / 5).rounded(.up)) * 5
            let lat = c.firstAsleep.map { Int(($0.timeIntervalSince(c.start) / 60).rounded()) } ?? 0
            windows[k] = SleepWindow(start: st, end: en, latency: lat, asleep: c.asleepMin,
                                     inBed: Int((e0 - s0).rounded()), stages: c.stages,
                                     from: Int(s0.rounded()), to: Int(e0.rounded()))
        }
        return (out, windows)
    }

    // MARK: Тренировка → поминутный поток

    /// Точки маршрута тренировки (если часы писали GPS)
    func routeLocations(_ w: HKWorkout) async -> [CLLocation] {
        let d = HKSampleQueryDescriptor(predicates: [.sample(type: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: w))],
                                        sortDescriptors: [])
        guard let routes = try? await d.result(for: store) else { return [] }
        var out: [CLLocation] = []
        for case let r as HKWorkoutRoute in routes {
            let q = HKWorkoutRouteQueryDescriptor(r)
            do {
                for try await l in q.results(for: store) { out.append(l) }
            } catch { continue }
        }
        return out.sorted { $0.timestamp < $1.timestamp }
    }

    private func record(for w: HKWorkout, minute: (Date) -> Int, cache: WorkoutCache, hrSamples: [HKQuantitySample]?) async throws -> WorkoutRecord {
        let startM = minute(w.startDate), endM = minute(w.endDate)
        if var cached = cache.get(w.uuid) {
            // смещение минут меняется каждый день — пересчитываем
            cached.start = startM; cached.end = endM
            cached.type = WorkoutTypeInfo.of(w.workoutActivityType).name
            return cached
        }
        let info = WorkoutTypeInfo.of(w.workoutActivityType)
        let a = w.startDate, b = w.endDate
        // Поток идёт по настоящему времени от старта до финиша, с паузами.
        // Раньше длина бралась по времени в движении, и после пауз конец тренировки (и её километры) обрезался.
        let dur = max(1, Int((b.timeIntervalSince(a) / 60).rounded(.up)))
        let pauses = Self.pauses(w)

        let hrs: [HKQuantitySample]
        if let hrSamples {
            hrs = hrSamples.filter { $0.startDate >= a && $0.startDate <= b }
        } else {
            hrs = try await quantitySamples(heartRate, a, b)
        }
        var hrSum = [Double](repeating: 0, count: dur), hrCnt = [Double](repeating: 0, count: dur)
        for s in hrs {
            let i = Int(s.startDate.timeIntervalSince(a) / 60)
            if i >= 0 && i < dur { hrSum[i] += s.quantity.doubleValue(for: bpm); hrCnt[i] += 1 }
        }

        // распределяем количество образца равномерно по минутам, которые он покрывает
        func perMinute(_ samples: [HKQuantitySample], unit: HKUnit) -> [Double] {
            var v = [Double](repeating: 0, count: dur)
            for s in samples {
                let q = s.quantity.doubleValue(for: unit)
                let s0 = max(0, s.startDate.timeIntervalSince(a)), s1 = min(Double(dur) * 60, s.endDate.timeIntervalSince(a))
                let len = max(1, s1 - s0)
                var t = s0
                while t < s1 {
                    let i = Int(t / 60), next = min(s1, Double(i + 1) * 60)
                    if i >= 0 && i < dur { v[i] += q * (next - t) / len }
                    t = next
                }
                if s1 <= s0 {
                    let i = Int(s0 / 60)
                    if i >= 0 && i < dur { v[i] += q }
                }
            }
            return v
        }
        var dist = [Double](repeating: 0, count: dur), cad = [Double](repeating: 0, count: dur)
        if info.isRun || info.isWalk {
            let src = w.sourceRevision.source
            dist = perMinute(Self.oneSource(try await quantitySamples(distanceRun, a, b), prefer: src), unit: .meter())
            cad = perMinute(Self.oneSource(try await quantitySamples(steps, a, b), prefer: src), unit: .count())
        } else if info.isBike {
            dist = perMinute(Self.oneSource(try await quantitySamples(distanceBike, a, b), prefer: w.sourceRevision.source), unit: .meter())
        } else if w.workoutActivityType == .swimming {
            dist = perMinute(Self.oneSource(try await quantitySamples(distanceSwim, a, b), prefer: w.sourceRevision.source), unit: .meter())
        }
        // Итог дистанции — как в «Фитнесе»/«Здоровье»: подгоняем поток под дистанцию самой тренировки
        let hasDistance = info.isRun || info.isWalk || info.isBike || w.workoutActivityType == .swimming
        if hasDistance, let official = Self.officialDistance(w), official > 0 {
            let sum = dist.reduce(0, +)
            if sum > 0 {
                let k = official / sum
                for i in dist.indices { dist[i] *= k }
            } else {
                // образцов нет (например, дорожка без часов): распределяем ровно по минутам без пауз
                let active = (0..<dur).filter { i in !pauses.contains { $0[0] <= Double(i) * 60 && $0[1] >= Double(i + 1) * 60 } }
                for i in active { dist[i] = official / Double(max(1, active.count)) }
            }
        }

        let elevTotal = (w.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter()) ?? 0
        let totalDist = dist.reduce(0, +)
        // Высота по маршруту часов (GPS + барометр): средняя за каждую минуту
        var ele = [Double?](repeating: nil, count: dur)
        var route: [RoutePoint]? = nil
        if fetchRoutes && (info.isRun || info.isWalk || info.isBike) {
            let locs = await routeLocations(w)
            // эскиз маршрута для карты: только точные точки, не больше ~400
            let good = locs.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 50 }
            if good.count > 1 {
                let step = max(1, good.count / 400)
                var pts = stride(from: 0, to: good.count, by: step).map { good[$0] }
                if pts.last != good.last { pts.append(good.last!) }
                route = pts.map { RoutePoint(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude, t: $0.timestamp.timeIntervalSince(a)) }
            }
            var eSum = [Double](repeating: 0, count: dur), eCnt = [Double](repeating: 0, count: dur)
            for l in locs where l.verticalAccuracy >= 0 {
                let i = Int(l.timestamp.timeIntervalSince(a) / 60)
                if i >= 0 && i < dur { eSum[i] += l.altitude; eCnt[i] += 1 }
            }
            for i in 0..<dur where eCnt[i] > 0 { ele[i] = eSum[i] / eCnt[i] }
        }
        // Набор высоты: сумма подъёмов между минутами, подогнанная под итог Apple, если он есть
        var gainCum = [Double](repeating: 0, count: dur)
        if ele.contains(where: { $0 != nil }) {
            // подъёмы меньше 2 м между точками отсчёта считаем шумом GPS
            var g = 0.0, ref: Double? = nil
            for i in 0..<dur {
                if let e = ele[i] {
                    if let r = ref {
                        if e - r >= 2 { g += e - r; ref = e } else if e < r { ref = e }
                    } else { ref = e }
                }
                gainCum[i] = g
            }
            if elevTotal > 0 && g > 0 { for i in 0..<dur { gainCum[i] *= elevTotal / g } }
        } else if totalDist > 0 {
            var c = 0.0
            for i in 0..<dur { c += dist[i]; gainCum[i] = elevTotal * c / totalDist }
        }
        var stream: [WorkoutPoint] = []
        var lastHR: Double? = nil, cum = 0.0
        for i in 0..<dur {
            let h: Double? = hrCnt[i] > 0 ? (hrSum[i] / hrCnt[i]).rounded() : lastHR
            lastHR = h ?? lastHR
            cum += dist[i]
            stream.append(WorkoutPoint(t: i, hr: h, speed: dist[i] / 60, cadence: cad[i], distance: cum,
                                       elevGain: gainCum[i], ele: ele[i]))
        }
        // первые минуты без пульса заполняем первым известным
        if let first = stream.first(where: { $0.hr != nil })?.hr {
            for i in stream.indices where stream[i].hr == nil { stream[i].hr = first }
        }

        let kcal = w.statistics(for: activeEnergy)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let rec = try? await quantitySamples(hrRecovery, b.addingTimeInterval(-60), b.addingTimeInterval(15 * 60)).first?
            .quantity.doubleValue(for: bpm)

        let r = WorkoutRecord(id: w.uuid, type: info.name, symbol: info.symbol, isRun: info.isRun, isBike: info.isBike,
                              start: startM, end: endM, startDate: a, kcal: kcal, recovery1: rec, stream: stream,
                              seconds: w.duration, route: route,
                              tempC: (w.metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity)?.doubleValue(for: .degreeCelsius()),
                              humidity: ((w.metadata?[HKMetadataKeyWeatherHumidity] as? HKQuantity)?.doubleValue(for: .percent())).map { $0 <= 1 ? $0 * 100 : $0 },
                              elapsed: b.timeIntervalSince(a), pauses: pauses.isEmpty ? nil : pauses)
        // кэшируем только завершённые тренировки старше часа
        if b < Date().addingTimeInterval(-3600) { cache.put(r) }
        return r
    }
}

struct WorkoutTypeInfo {
    var name: String, symbol: String, isRun = false, isBike = false, isWalk = false, group: SportGroup = .other

    static func of(raw: UInt) -> WorkoutTypeInfo { of(HKWorkoutActivityType(rawValue: raw) ?? .other) }

    static func of(_ t: HKWorkoutActivityType) -> WorkoutTypeInfo {
        switch t {
        case .running: return .init(name: tr("Бег", "Run"), symbol: "figure.run", isRun: true, group: .run)
        case .walking: return .init(name: tr("Ходьба", "Walk"), symbol: "figure.walk", isWalk: true, group: .walk)
        case .hiking: return .init(name: tr("Хайкинг", "Hike"), symbol: "figure.hiking", isWalk: true, group: .walk)
        case .cycling: return .init(name: tr("Велосипед", "Ride"), symbol: "figure.outdoor.cycle", isBike: true, group: .ride)
        case .swimming: return .init(name: tr("Плавание", "Swim"), symbol: "figure.pool.swim", group: .swim)
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            return .init(name: tr("Силовая", "Strength"), symbol: "dumbbell.fill", group: .strength)
        case .highIntensityIntervalTraining: return .init(name: tr("ВИИТ", "HIIT"), symbol: "bolt.heart.fill", group: .strength)
        case .yoga: return .init(name: tr("Йога", "Yoga"), symbol: "figure.yoga")
        case .rowing: return .init(name: tr("Гребля", "Rowing"), symbol: "figure.rower")
        case .elliptical: return .init(name: tr("Эллипс", "Elliptical"), symbol: "figure.elliptical")
        case .soccer: return .init(name: tr("Футбол", "Soccer"), symbol: "figure.soccer", group: .team)
        case .basketball: return .init(name: tr("Баскетбол", "Basketball"), symbol: "figure.basketball", group: .team)
        case .tennis: return .init(name: tr("Теннис", "Tennis"), symbol: "figure.tennis", group: .team)
        case .boxing, .martialArts: return .init(name: tr("Единоборства", "Martial arts"), symbol: "figure.boxing", group: .strength)
        case .coreTraining: return .init(name: tr("Кор", "Core"), symbol: "figure.core.training", group: .strength)
        case .mixedCardio: return .init(name: tr("Кардио", "Cardio"), symbol: "heart.fill")
        case .cooldown: return .init(name: tr("Заминка", "Cooldown"), symbol: "figure.cooldown")
        default: return .init(name: tr("Тренировка", "Workout"), symbol: "figure.mixed.cardio")
        }
    }
}

/// Кэш пульса по 5-минутным слотам за прошедшие дни.
/// Часы досылают пульс на телефон с задержкой, поэтому в кэш попадает только то, что старше `settle`.
final class HRSlotCache {
    static let shared = HRSlotCache()
    static let settle: TimeInterval = 26 * 3600

    private struct Stored: Codable {
        var from: Int = 0        // первый слот, который покрыт (номер 5-мин слота от 1970)
        var until: Int = 0       // слот, с которого данных в кэше нет
        var values: [Int: Double] = [:]
    }
    private var data = Stored()
    private let lock = NSLock()
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hr-slots-v1.json")
    }()

    init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(Stored.self, from: d) { data = v }
    }

    private static func slot(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / 300).rounded(.down)) }
    private static func date(_ s: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(s * 300)) }

    /// С какого момента читать пульс из Здоровья
    func readFrom(base: Date) -> Date {
        lock.lock(); defer { lock.unlock() }
        let b = Self.slot(base)
        guard data.from <= b, data.until > b else { return base }
        return Self.date(data.until)
    }

    func value(at d: Date) -> Double? {
        lock.lock(); defer { lock.unlock() }
        return data.values[Self.slot(d)]
    }

    /// Запоминает слоты недели, которые уже не изменятся
    func store(base: Date, slots: [Double?], stableUntil: Date) {
        lock.lock()
        let b = Self.slot(base), limit = Self.slot(stableUntil)
        guard limit > b else { lock.unlock(); return }
        var v = data.values.filter { $0.key >= b && $0.key < limit }
        for (i, x) in slots.enumerated() {
            let s = b + i
            guard s < limit else { break }
            if let x { v[s] = x } else { v.removeValue(forKey: s) }
        }
        let changed = data.from != b || data.until != limit || v != data.values
        data = Stored(from: b, until: limit, values: v)
        let enc = changed ? try? JSONEncoder().encode(data) : nil
        lock.unlock()
        if let enc { try? enc.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
}

/// Кэш поминутных потоков тренировок, чтобы не перечитывать 90 дней пробежек при каждой синхронизации
final class WorkoutCache {
    private var items: [UUID: WorkoutRecord] = [:]
    private var dirty = false
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("workouts-v6.json")
    }()

    init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode([UUID: WorkoutRecord].self, from: d) { items = v }
    }
    func get(_ id: UUID) -> WorkoutRecord? { items[id] }
    func put(_ r: WorkoutRecord) { items[r.id] = r; dirty = true }
    func save() {
        guard dirty else { return }
        let cutoff = Date().addingTimeInterval(-100 * 86400)
        items = items.filter { $0.value.startDate > cutoff }
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        dirty = false
    }
}

/// Кэш тренировок для нагрузки (поминутный пульс), 200 дней
final class LoadCache {
    private var items: [UUID: LoadWorkout] = [:]
    private var dirty = false
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("loads-v3.json")
    }()

    init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode([UUID: LoadWorkout].self, from: d) { items = v }
    }
    func get(_ id: UUID) -> LoadWorkout? { items[id] }
    func put(_ r: LoadWorkout) { items[r.id] = r; dirty = true }
    func save() {
        guard dirty else { return }
        let cutoff = Date().addingTimeInterval(-400 * 86400)
        items = items.filter { $0.value.start > cutoff }
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        dirty = false
    }
}

/// Шаги по 5 минут за последние две недели — на случай пустого ответа HealthKit
final class StepStore {
    static let shared = StepStore()
    private static let keepDays = 14
    private var days: [Int: [Double]] = [:]   // полночь (секунды Unix) → 288 слотов
    private let lock = NSLock()
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("steps-v1.json")
    }()

    init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode([Int: [Double]].self, from: d) { days = v }
    }

    private static func key(_ base: Date, _ k: Int) -> Int { Int(base.timeIntervalSince1970) + k * 86400 }
    /// Новый ответ заметно беднее сохранённого: меньше половины шагов. Небольшое уменьшение — нормальная чистка дублей.
    private static func poorer(_ new: [Double], than old: [Double]) -> Bool {
        let o = old.reduce(0, +)
        return o >= 200 && new.reduce(0, +) < 0.5 * o
    }

    func isPoorer(_ v: [Double], base: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (0..<(v.count / 288)).contains { k in
            days[Self.key(base, k)].map { Self.poorer(Array(v[(k * 288)..<(k * 288 + 288)]), than: $0) } ?? false
        }
    }

    /// Запоминает прочитанные дни и возвращает ряд, где пустые дни заменены сохранёнными
    func merge(_ v: [Double], base: Date) -> [Double] {
        lock.lock()
        var out = v
        let cutoff = Int(Date().timeIntervalSince1970) - Self.keepDays * 86400
        let before = days
        for k in 0..<(v.count / 288) {
            let r = (k * 288)..<(k * 288 + 288), key = Self.key(base, k), fresh = Array(v[r])
            if let old = days[key], Self.poorer(fresh, than: old) { out.replaceSubrange(r, with: old) }
            else if key > cutoff, fresh.contains(where: { $0 > 0 }) { days[key] = fresh }
        }
        days = days.filter { $0.key > cutoff }
        let data = days == before ? nil : try? JSONEncoder().encode(days)
        lock.unlock()
        if let data { try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        return out
    }
}

/// Все замеры HRV, которые приложение когда-либо прочитало (за 400 дней), — на случай пустого ответа HealthKit
final class HRVStore {
    static let shared = HRVStore()
    private var items: [Int: Double] = [:]   // секунды Unix → мс
    private let lock = NSLock()
    /// Сколько замеров HRV вернул HealthKit при последнем запросе (для проверки в настройках)
    var lastFresh = 0
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hrv-v1.json")
    }()

    init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode([Int: Double].self, from: d) { items = v }
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return items.count }

    func merge(_ v: [(date: Date, value: Double)]) {
        guard !v.isEmpty else { return }
        lock.lock()
        for x in v where x.value > 0 && x.value < 400 { items[Int(x.date.timeIntervalSince1970)] = x.value }
        let cutoff = Int(Date().timeIntervalSince1970) - 400 * 86400
        items = items.filter { $0.key > cutoff }
        let data = try? JSONEncoder().encode(items)
        lock.unlock()
        if let data { try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    func values(_ a: Date, _ b: Date) -> [(date: Date, value: Double)] {
        let lo = Int(a.timeIntervalSince1970), hi = Int(b.timeIntervalSince1970)
        lock.lock(); defer { lock.unlock() }
        return items.filter { $0.key >= lo && $0.key <= hi }
            .map { (date: Date(timeIntervalSince1970: TimeInterval($0.key)), value: $0.value) }
            .sorted { $0.date < $1.date }
    }
}
