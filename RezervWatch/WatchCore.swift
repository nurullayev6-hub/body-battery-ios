import Foundation

/// Главный расчёт на часах: резерв за вчера и сегодня, сон с оценкой, готовность и расход за день.
/// Код расчёта общий с телефоном (EnergyEngine, TrainingEngine, HealthService), данные — из Здоровья на часах.
/// С телефона приходит только база (WatchBasis): профиль, нормы за 1–2 месяца, нагрузка и уровень на полночь.
enum WatchCore {
    private static let cache = WorkoutCache()
    private static let loadCache = LoadCache()
    private static let levelsKey = "watchLevels"
    private static let profileKey = "watchProfile"

    static func run(basis: WatchBasis?, now: Date = Date()) async -> WatchSnapshot? {
        guard HealthService.isAvailable else { return nil }
        let hs = HealthService.shared
        hs.fetchRoutes = false
        if let basis { Lang.isEnglish = basis.english }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)

        // Профиль: с телефона, иначе свой (раз в день)
        let profile: Profile
        if let p = basis?.profile {
            profile = p
        } else if let d = UserDefaults.standard.data(forKey: profileKey), let p = try? JSONDecoder().decode(Profile.self, from: d),
                  UserDefaults.standard.object(forKey: profileKey + "Day") as? Date == today {
            profile = p
        } else if let p = await hs.loadProfileChecked(now: now) {
            if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: profileKey) }
            UserDefaults.standard.set(today, forKey: profileKey + "Day")
            profile = p
        } else if let d = UserDefaults.standard.data(forKey: profileKey), let p = try? JSONDecoder().decode(Profile.self, from: d) {
            // Здоровье закрыто — вчерашний настоящий профиль лучше значений по умолчанию
            profile = p
        } else {
            profile = Profile()
        }

        // Резерв: вчера + сегодня по 5 минут, от уровня на вчерашнюю полночь
        guard let raw = try? await hs.loadWeek(now: now, cache: cache, days: 2, withRuns: false) else { return nil }
        let endMinute = raw.minute(now)
        let start = startLevel(at: raw.base, basis: basis)
        let res = EnergyEngine.compute(raw, profile: profile, norms: EnergyNorms(days: basis?.days ?? []), startLevel: start, endMinute: endMinute)
        // запоминаем уровень на сегодняшнюю полночь — завтра считаем от него, даже без телефона
        if res.series.count >= 288 { remember(level: res.series[287].level, at: raw.date(1440)) }

        let readiness = await readiness(now: now, raw: raw, result: res, profile: profile, basis: basis)
        return WatchSnapshot.make(raw: raw, result: res, endMinute: endMinute, readiness: readiness)
    }

    // MARK: Уровень на полночь

    private static func startLevel(at day: Date, basis: WatchBasis?) -> Double {
        let cal = Calendar.current
        if let m = basis?.levels.last(where: { cal.isDate($0.date, inSameDayAs: day) }) { return m.level }
        if let own = ownLevels()[key(day)] { return own }
        // давно не было телефона и нет своей отметки — берём ближайшую из прошлого
        let past = (basis?.levels ?? []).filter { $0.date < day }.last?.level
        return past ?? ownLevels().sorted { $0.key < $1.key }.last?.value ?? EnergyConfig.startLevel
    }

    private static func key(_ d: Date) -> String { String(Int(Calendar.current.startOfDay(for: d).timeIntervalSince1970)) }

    private static func ownLevels() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: levelsKey) as? [String: Double] ?? [:]
    }

    private static func remember(level: Double, at d: Date) {
        var m = ownLevels()
        m[key(d)] = level
        if m.count > 14 { for k in m.keys.sorted().prefix(m.count - 14) { m[k] = nil } }
        UserDefaults.standard.set(m, forKey: levelsKey)
    }

    // MARK: Готовность

    /// Нормы за 1–2 месяца — из базы телефона, последние дни (сон, ВСР, пульс покоя, тренировки) — с часов.
    private static func readiness(now: Date, raw: RawData, result: EnergyResult, profile: Profile, basis: WatchBasis?) async -> Readiness? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let lastPMC = basis?.pmc.last.map { cal.startOfDay(for: $0.date) }
        let gap = lastPMC.map { cal.dateComponents([.day], from: $0, to: today).day ?? 7 } ?? 7
        let span = min(7, max(2, gap + 1))
        guard var hist = try? await HealthService.shared.loadHistory(now: now, cache: loadCache, healthDays: 7, workoutDays: span) else { return nil }

        // сегодняшний день: ночные значения из расчёта сна, как на телефоне
        if let i = hist.days.lastIndex(where: { cal.isDate($0.date, inSameDayAs: today) }) {
            let k = raw.days - 1
            let n: Night? = k < result.nights.count ? result.nights[k] : nil
            if hist.days[i].hrv == nil {
                let dayVals = raw.hrv.filter { $0.t >= k * 1440 && $0.t < (k + 1) * 1440 }.map(\.value)
                hist.days[i].hrv = n?.hrvAvg ?? (dayVals.isEmpty ? nil : mean(dayVals))
            }
            if hist.days[i].rhr == nil, k < raw.restingHR.count { hist.days[i].rhr = raw.restingHR[k] }
            if hist.days[i].sleepMin == nil, let n, n.asleep >= 60 { hist.days[i].sleepMin = Double(n.asleep) }
            if let n, n.hrMin != nil { hist.days[i].hrNight = n.hrAvg }
        }

        // дни: база телефона + свои последние; свои важнее за вчера и сегодня
        var days = basis?.days ?? []
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        for d in hist.days {
            if let i = days.firstIndex(where: { cal.isDate($0.date, inSameDayAs: d.date) }) {
                if d.date >= yesterday { days[i] = merged(d, over: days[i]) }
            } else {
                days.append(d)
            }
        }
        days.sort { $0.date < $1.date }

        // нагрузка: продолжаем кривую телефона своими тренировками до сегодня
        var loadByDay: [Date: Double] = [:]
        for w in hist.workouts {
            loadByDay[cal.startOfDay(for: w.start), default: 0] += TrainingEngine.workoutLoad(w, profile: profile).load
        }
        var pmc: [DayLoad] = (basis?.pmc ?? []).map {
            DayLoad(date: $0.date, load: $0.load, ctl: $0.ctl, atl: $0.atl, tsb: 0)
        }
        var ctl = pmc.last?.ctl ?? 0, atl = pmc.last?.atl ?? 0
        let kc = 1 - exp(-1 / TrainingEngine.ctlDays), ka = 1 - exp(-1 / TrainingEngine.atlDays)
        var d = lastPMC.flatMap { cal.date(byAdding: .day, value: 1, to: $0) } ?? cal.date(byAdding: .day, value: -(span - 1), to: today)!
        while d <= today {
            let load = loadByDay[d] ?? 0
            let tsb = ctl - atl
            ctl += (load - ctl) * kc
            atl += (load - atl) * ka
            pmc.append(DayLoad(date: d, load: load, ctl: ctl, atl: atl, tsb: tsb))
            d = cal.date(byAdding: .day, value: 1, to: d)!
        }
        // как на телефоне: утренняя оценка минус свежая нагрузка тренировок после пробуждения
        let loads = hist.workouts.map { TrainingEngine.workoutLoad($0, profile: profile) }
        return TrainingEngine.readinessNow(days: days.filter { cal.startOfDay(for: $0.date) <= today }, pmc: pmc, workouts: loads, now: now)
    }

    private static func merged(_ a: DailyHealth, over b: DailyHealth) -> DailyHealth {
        var x = b
        x.rhr = a.rhr ?? b.rhr
        x.hrv = a.hrv ?? b.hrv
        x.sleepMin = a.sleepMin ?? b.sleepMin
        x.sleepOnset = a.sleepOnset ?? b.sleepOnset
        x.sleepWake = a.sleepWake ?? b.sleepWake
        x.resp = a.resp ?? b.resp
        x.steps = a.steps ?? b.steps
        x.hrNight = a.hrNight ?? b.hrNight
        return x
    }
}
