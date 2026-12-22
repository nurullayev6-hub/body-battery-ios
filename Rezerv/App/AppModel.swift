import Foundation
import SwiftUI
import UserNotifications

enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { self == .system ? tr("Как в системе", "System") : self == .light ? tr("Светлая", "Light") : tr("Тёмная", "Dark") }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

struct RunVO2: Identifiable {
    var id: UUID { workout.id }
    var workout: WorkoutRecord
    var analysis: WorkoutAnalysis
    var estimate: VO2Estimate
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    enum State: Equatable { case idle, needsAccess, loading, ready, failed(String) }

    @Published var state: State = .idle
    @Published var raw: RawData?
    @Published var profile = Profile()
    @Published var autoProfile = Profile()
    @Published var result: EnergyResult?
    @Published var workouts: [(WorkoutRecord, WorkoutAnalysis)] = []
    @Published var runs: [RunVO2] = []
    @Published var selectedDay = 7
    @Published var lastSync: Date?
    @Published var endMinute = 0
    @Published var history: TrainingHistory?
    @Published var report: TrainingReport?
    @Published var historyLoading = false

    @Published var language: AppLanguage = Lang.choice {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Lang.key)
            Lang.isEnglish = Lang.resolve()
            recompute()
        }
    }
    @Published var overrideLTHR = UserDefaults.standard.double(forKey: "overrideLTHR") {
        didSet { UserDefaults.standard.set(overrideLTHR, forKey: "overrideLTHR") }
    }

    @Published var theme: ThemeChoice = ThemeChoice(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .light {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    @Published var authorized = UserDefaults.standard.bool(forKey: "authorized") {
        didSet { UserDefaults.standard.set(authorized, forKey: "authorized") }
    }
    @Published var overrideMaxHR = UserDefaults.standard.double(forKey: "overrideMaxHR") {
        didSet { UserDefaults.standard.set(overrideMaxHR, forKey: "overrideMaxHR") }
    }
    @Published var overrideRestingHR = UserDefaults.standard.double(forKey: "overrideRestingHR") {
        didSet { UserDefaults.standard.set(overrideRestingHR, forKey: "overrideRestingHR") }
    }
    @Published var lowAlert = (UserDefaults.standard.object(forKey: "lowAlert") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(lowAlert, forKey: "lowAlert") }
    }
    /// Порог уведомления о низком резерве, выбирает пользователь (10–60)
    @Published var lowAlertLevel = (UserDefaults.standard.object(forKey: "lowAlertLevel") as? Int) ?? 25 {
        didSet { UserDefaults.standard.set(lowAlertLevel, forKey: "lowAlertLevel") }
    }

    private let cache = WorkoutCache()
    private let loadCache = LoadCache()
    private var refreshing = false
    /// День, за который загружен профиль, и «ключ» загруженной истории (день + тренировки недели)
    private var profileDay: Date?
    private var historyKey: String?
    /// В фоне обновляемся не чаще, чем раз в это время
    static let backgroundInterval: TimeInterval = 50 * 60
    private static let lastRefreshKey = "lastRefreshAt"

    init() {
        if !authorized { state = .needsAccess }
    }

    // MARK: Личные нормы

    /// Ночные HRV и пульс за месяц и сон по дням — для запаса. Хранятся на телефоне, чтобы число не прыгало,
    /// пока годовая история ещё загружается.
    private(set) var norms = EnergyNorms()
    private static let normsKey = "energyNorms"

    private func updateNorms(_ h: TrainingHistory) -> Bool {
        let n = EnergyNorms(days: patched(h).days)
        guard n != norms else { return false }
        norms = n
        if let d = try? JSONEncoder().encode(n) { UserDefaults.standard.set(d, forKey: Self.normsKey) }
        return true
    }

    /// Самый высокий пульс, подтверждённый двумя пробежками за год
    private static let runMaxKey = "runMaxHR"
    private var runMaxHR: Double {
        get { UserDefaults.standard.double(forKey: Self.runMaxKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.runMaxKey) }
    }

    // MARK: Прошлые недели

    /// Отдельная модель прошлой недели: те же экраны открываются с данными того дня
    private(set) var isArchive = false
    private var archives: [Date: AppModel] = [:]

    /// Модель и номер дня для даты: текущая неделя или уже загруженная прошлая
    func source(for date: Date) -> (model: AppModel, day: Int)? {
        let cal = Calendar.current
        for m in [self] + Array(archives.values) {
            guard let base = m.raw?.base, let k = cal.dateComponents([.day], from: base, to: cal.startOfDay(for: date)).day else { continue }
            if (1...7).contains(k) { return (m, k) }
        }
        return nil
    }

    /// Загружает неделю, которая заканчивается этой датой
    func openArchive(_ date: Date) async -> Bool {
        if source(for: date) != nil { return true }
        let cal = Calendar.current
        let d0 = cal.startOfDay(for: date)
        guard let next = cal.date(byAdding: .day, value: 1, to: d0) else { return false }
        let end = next.addingTimeInterval(-1)
        guard let r = try? await HealthService.shared.loadWeek(now: end, cache: cache, withRuns: false, archive: true),
              r.heartRate.contains(where: { $0 != nil }) || r.steps.contains(where: { $0 > 0 }) else { return false }
        let m = AppModel()
        m.isArchive = true
        m.state = .ready
        m.autoProfile = autoProfile
        m.profile = profile
        m.norms = norms
        m.raw = r
        m.endMinute = r.days * 1440
        if var h = history {
            h.days = h.days.filter { $0.date <= d0 }
            h.workouts = h.workouts.filter { $0.start < next }
            h.today = d0
            m.history = h
        }
        m.recompute()
        if archives.count >= 4 { archives.removeAll() }
        archives[d0] = m
        return true
    }

    /// Всё для экрана «Сегодня» за день k этой модели
    func story(day k: Int) -> DayStory? {
        guard let raw, let result else { return nil }
        let today = k == raw.days - 1 && !isArchive
        let h = patchedHistory
        let days = h.map { TrainingEngine.settled($0.days, now: Date()) } ?? []
        var loads: [UUID: Double] = [:]
        for w in report?.workouts ?? [] { loads[w.id] = w.load }
        let rd = report?.readiness
        let morning = today ? rd.map { $0.morning ?? $0.score }
            : report.flatMap { TrainingEngine.snapshot(at: dayDate(k), days: days, pmc: $0.pmc)?.readiness?.score }
        return DayStory(raw: raw, result: result, day: k, isToday: today, norms: norms, history: days, loads: loads,
                        morning: morning, current: today ? rd?.score : nil,
                        alert: today ? report?.anomalies.first { $0.severity == .alert && $0.symbol == "thermometer.medium" } : nil)
    }

    /// Последний день окна — настоящее «сегодня»
    func isToday(_ k: Int) -> Bool { k == 7 && !isArchive }

    func connect() async {
        guard HealthService.isAvailable else { state = .failed(tr("Apple Health недоступно на этом устройстве", "Apple Health is not available on this device")); return }
        do {
            try await HealthService.shared.requestAuthorization()
            if !authorized {
                HealthService.shared.startBackgroundObservers { urgent in await AppModel.shared.refresh(background: true, urgent: urgent) }
            }
            authorized = true
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge])
            await refresh()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func applyOverrides() {
        var p = autoProfile
        if overrideMaxHR > 0 { p.maxHR = overrideMaxHR }
        if overrideRestingHR > 0 { p.restingHR = overrideRestingHR }
        if overrideLTHR > 0 { p.lthr = overrideLTHR }
        profile = p
        recompute()
    }

    /// `force` — ручное обновление (потянуть экран вниз): перечитать всё, включая историю и профиль.
    /// `urgent` — новая тренировка или сон: обновиться сразу, даже если недавно уже обновлялись.
    func refresh(background: Bool = false, force: Bool = false, urgent: Bool = false) async {
        guard authorized, !refreshing, !isArchive else { return }
        let now = Date()
        if background, !force, !urgent, let last = UserDefaults.standard.object(forKey: Self.lastRefreshKey) as? Date,
           now.timeIntervalSince(last) < Self.backgroundInterval { return }
        refreshing = true
        defer { refreshing = false }
        if raw == nil {
            state = .loading
            if let d = UserDefaults.standard.data(forKey: Self.normsKey), let n = try? JSONDecoder().decode(EnergyNorms.self, from: d) { norms = n }
        }
        let today = Calendar.current.startOfDay(for: now)
        do {
            let hs = HealthService.shared
            if hs.needsNewAuthorization && !background { try? await hs.requestAuthorization() }
            // Профиль (возраст, вес, пульс покоя, макс. пульс) меняется медленно — раз в день достаточно
            if force || profileDay != today {
                if var p = await hs.loadProfileChecked(now: now) {
                    p.lthr = autoProfile.lthr   // оценка порога по тренировкам считается ниже, по истории
                    p.maxHR = max(p.maxHR, runMaxHR)
                    autoProfile = p
                    profileDay = today
                    Self.saveProfile(p)
                } else if let saved = Self.savedProfile(), autoProfile == Profile() {
                    // Здоровье закрыто (телефон заблокирован): считаем по последнему настоящему профилю, а не по значениям по умолчанию
                    autoProfile = saved
                }
            }
            var p = autoProfile
            if overrideMaxHR > 0 { p.maxHR = overrideMaxHR }
            if overrideRestingHR > 0 { p.restingHR = overrideRestingHR }
            if overrideLTHR > 0 { p.lthr = overrideLTHR }
            profile = p
            let r = try await hs.loadWeek(now: now, cache: cache)
            raw = r
            endMinute = r.minute(now)
            await recomputeAsync()
            lastSync = now
            UserDefaults.standard.set(now, forKey: Self.lastRefreshKey)
            state = .ready
            if background { notifyIfLow() }
            // История за год: раз в день или когда появилась новая тренировка
            let key = "\(Int(today.timeIntervalSince1970))|" + r.workouts.map(\.id.uuidString).joined(separator: ",")
            if force || history == nil || historyKey != key {
                historyLoading = history == nil
                if let h = try? await hs.loadHistory(now: now, cache: loadCache) {
                    history = h
                    historyKey = key
                }
                historyLoading = false
            }
            // История грузится раз в день, а шаги, дистанция и этажи за неделю — свежие из недельной выборки
            // и сон последних ночей — из расчёта сна: история могла загрузиться посреди ночи, и сон в ней неполный
            var stale = false   // запас посчитан по старым нормам или профилю — пересчитаем
            if var h = history {
                freshenActivity(&h, from: r)
                history = patched(h)
                stale = updateNorms(h)
                archives.removeAll()
            }
            // Максимальный пульс по пробежкам: программа находит его сама, вручную заданный важнее
            if let h = history {
                let top = Self.estimateMaxHR(h) ?? 0
                if top != runMaxHR { runMaxHR = top }
                if top > autoProfile.maxHR {
                    autoProfile.maxHR = top
                    Self.saveProfile(autoProfile)
                    if overrideMaxHR <= 0 { profile.maxHR = top; stale = true }
                }
            }
            // Пульс на пороге по тренировкам (если не задан вручную): 88% от максимального занижал порог,
            // и лёгкий бег с футболом попадали в «тяжёлую» зону
            if let h = history, let est = Self.estimateLTHR(h, profile: profile), abs(est - autoProfile.lthr) >= 1 {
                autoProfile.lthr = est
                Self.saveProfile(autoProfile)
                if overrideLTHR <= 0 { profile.lthr = est }
            }
            if stale { await recomputeAsync() }
            await recomputeTrainingAsync()
            // Готовые цифры — на часы
            PhoneWatchLink.shared.send(self)
            // GitHub отправляется только кнопкой в настройках
            await CloudSync.sync(self)
        } catch {
            if raw == nil { state = .failed(error.localizedDescription) }
        }
    }

    // MARK: Профиль: последний настоящий и порог по тренировкам

    private static let profileKey = "lastGoodProfile"

    static func saveProfile(_ p: Profile) {
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: profileKey) }
    }

    static func savedProfile() -> Profile? {
        guard let d = UserDefaults.standard.data(forKey: profileKey) else { return nil }
        return try? JSONDecoder().decode(Profile.self, from: d)
    }

    /// Максимальный пульс по пробежкам за год: самая высокая минута, у которой есть похожая соседняя (разница до 5 ударов,
    /// скачки датчика не считаются) и которую подтверждает ещё одна пробежка с пиком не ниже чем на 5 ударов.
    static func estimateMaxHR(_ h: TrainingHistory) -> Double? {
        var peaks: [Int] = []
        for w in h.workouts where w.group == .run {
            var top = 0
            for i in w.hr.indices where w.hr[i] > top && w.hr[i] <= 220 {
                let v = w.hr[i]
                let near = [i - 1, i + 1].contains { j in w.hr.indices.contains(j) && w.hr[j] > 0 && abs(w.hr[j] - v) <= 5 }
                if near { top = v }
            }
            if top > 0 { peaks.append(top) }
        }
        peaks.sort(by: >)
        for (a, b) in zip(peaks, peaks.dropFirst()) where a - b <= 5 { return Double(a) }
        return nil
    }

    /// Порог (LTHR) по пробежкам за 180 дней: лучший средний пульс за 30 минут подряд × 0,98
    /// (у Фрила LTHR — средний пульс последних 20 минут 30-минутного теста; забег на 10 км – полумарафон близок к нему).
    /// Если тяжёлых пробежек не было (лучшие 30 минут ниже 88% максимума) — оценки нет, остаётся 88% от максимального.
    static func estimateLTHR(_ h: TrainingHistory, profile P: Profile) -> Double? {
        let from = h.today.addingTimeInterval(-180 * 86400)
        var best = 0.0
        for w in h.workouts where w.group == .run && w.start >= from && w.hr.count >= 30 {
            let v = w.hr.map(Double.init)
            for i in 0...(v.count - 30) {
                let win = v[i..<(i + 30)].filter { $0 > 0 }
                guard win.count >= 25 else { continue }
                best = max(best, mean(Array(win)))
            }
        }
        guard best >= 0.88 * P.maxHR else { return nil }
        return clamp((0.98 * best).rounded(), 0.85 * P.maxHR, 0.95 * P.maxHR).rounded()
    }

    func recompute() {
        guard let raw else { return }
        let res = EnergyEngine.compute(raw, profile: profile, norms: norms, endMinute: endMinute)
        result = res
        workouts = raw.workouts
            .filter { $0.start >= 1440 && $0.end <= endMinute }
            .map { ($0, WorkoutEngine.analyze($0, profile: profile)) }
            .reversed()
        runs = raw.allWorkouts.map { w in
            let a = WorkoutEngine.analyze(w, profile: profile)
            return RunVO2(workout: w, analysis: a, estimate: VO2Engine.estimate(w.stream, profile: profile))
        }.sorted { $0.workout.start > $1.workout.start }
        if !isArchive, let l = res.series.last?.level { UserDefaults.standard.set(l, forKey: "lastLevel") }
        recomputeTraining()
    }

    func recomputeTraining() {
        guard let history else { return }
        report = TrainingEngine.compute(patched(history), runs: raw?.allWorkouts ?? [], profile: profile, vo2: currentVO2,
                                        now: isArchive ? date(endMinute - 1) : Date())
    }

    /// Шаги, дистанция и этажи последних 8 дней из недельной выборки (она обновляется при каждом обновлении)
    private func freshenActivity(_ h: inout TrainingHistory, from raw: RawData) {
        let cal = Calendar.current
        for k in 0..<raw.days {
            let d = raw.base.addingTimeInterval(TimeInterval(k * 86400))
            guard let i = h.days.lastIndex(where: { cal.isDate($0.date, inSameDayAs: d) }) else { continue }
            let s0 = k * 288, h0 = k * 24
            if raw.steps.count >= s0 + 288 {
                let v = raw.steps[s0..<(s0 + 288)].reduce(0, +)
                if v > 0 { h.days[i].steps = v }
            }
            if raw.hourDistance.count >= h0 + 24 {
                let v = raw.hourDistance[h0..<(h0 + 24)].reduce(0, +)
                if v > 0 { h.days[i].distance = v }
            }
            if raw.hourFlights.count >= h0 + 24 {
                let v = raw.hourFlights[h0..<(h0 + 24)].reduce(0, +)
                if v > 0 { h.days[i].flights = v }
            }
        }
    }

    /// То же, что recompute(), но тяжёлые расчёты идут не в главном потоке, чтобы экран не подтормаживал
    private func recomputeAsync() async {
        guard let raw else { return }
        let profile = self.profile, endMinute = self.endMinute, norms = self.norms
        let out = await Task.detached(priority: .userInitiated) { () -> (EnergyResult, [(WorkoutRecord, WorkoutAnalysis)], [RunVO2]) in
            let res = EnergyEngine.compute(raw, profile: profile, norms: norms, endMinute: endMinute)
            let ws = raw.workouts
                .filter { $0.start >= 1440 && $0.end <= endMinute }
                .map { ($0, WorkoutEngine.analyze($0, profile: profile)) }
                .reversed()
            let rs = raw.allWorkouts.map { w in
                let a = WorkoutEngine.analyze(w, profile: profile)
                return RunVO2(workout: w, analysis: a, estimate: VO2Engine.estimate(w.stream, profile: profile))
            }.sorted { $0.workout.start > $1.workout.start }
            return (res, Array(ws), rs)
        }.value
        // профиль или данные могли смениться, пока шёл расчёт — тогда считаем как раньше
        guard profile == self.profile, endMinute == self.endMinute else { recompute(); return }
        result = out.0
        workouts = out.1
        runs = out.2
        if let l = out.0.series.last?.level { UserDefaults.standard.set(l, forKey: "lastLevel") }
    }

    private func recomputeTrainingAsync() async {
        guard let history else { return }
        let h = patched(history), rs = raw?.allWorkouts ?? [], p = profile, v = currentVO2
        let rep = await Task.detached(priority: .userInitiated) { TrainingEngine.compute(h, runs: rs, profile: p, vo2: v) }.value
        if p == profile { report = rep } else { recomputeTraining() }
    }

    /// Дополняет последние дни истории данными недели (если долгая выборка что-то не вернула):
    /// HRV за ночь или за день, пульс покоя и сон. Так «Сегодня» и «Сон» показывают одно и то же.
    /// История, дополненная данными недели — для готовности за прошлые дни
    var patchedHistory: TrainingHistory? { history.map(patched) }

    private func patched(_ h: TrainingHistory) -> TrainingHistory {
        guard let raw else { return h }
        var h = h
        let cal = Calendar.current
        for k in 0...7 {
            let d = cal.startOfDay(for: dayDate(k))
            guard let i = h.days.lastIndex(where: { cal.isDate($0.date, inSameDayAs: d) }) else { continue }
            let n = night(endingOn: k)
            if let v = n?.hrvAvg { h.days[i].hrv = v }
            else if h.days[i].hrv == nil {
                // без ночных замеров — только утренние (до 10:00), как в истории
                let dayVals = raw.hrv.filter { $0.t >= k * 1440 && $0.t < k * 1440 + 600 }.map(\.value)
                h.days[i].hrv = dayVals.isEmpty ? nil : mean(dayVals)
            }
            if let n, n.hrMin != nil { h.days[i].hrNight = n.hrAvg }
            if h.days[i].rhr == nil, k < raw.restingHR.count { h.days[i].rhr = raw.restingHR[k] }
            // сон недели всегда берём из свежего расчёта: та же очистка, что и в истории, но без устаревания
            if let n, n.asleep >= 60 {
                h.days[i].sleepMin = Double(n.asleep)
                let ref = k * 1440 - 360   // 18:00 накануне
                h.days[i].sleepOnset = Double(n.fellAsleep - ref)
                h.days[i].sleepWake = Double(n.wokeUp - ref)
            }
        }
        return h
    }

    // MARK: Удобные выборки

    /// История с подставленными ночными значениями — то же, на чём считается готовность (для часов)
    var historyForWatch: TrainingHistory? { history.map(patched) }

    func summary(day k: Int) -> DaySummary? {
        guard let s = result?.series else { return nil }
        return DaySummary.make(s, day: k)
    }

    func night(endingOn k: Int) -> Night? {
        guard let n = result?.nights, k >= 0, k < n.count else { return nil }
        return n[k]
    }

    func dayDate(_ k: Int) -> Date {
        let base = raw?.base ?? Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: k, to: base) ?? base.addingTimeInterval(TimeInterval(k * 86400))
    }

    func date(_ minute: Int) -> Date { (raw?.base ?? Date()).addingTimeInterval(TimeInterval(minute * 60)) }

    /// Собственная оценка по пробежкам (метод «пульс–скорость»)
    var currentVO2: Double? {
        VO2Engine.smoothed(runs.map { ($0.workout.start, $0.estimate) }, at: endMinute)
    }

    /// Кардиофитнес Apple Watch за последние 60 дней
    var appleVO2: Double? {
        guard let last = raw?.vo2Apple.last, endMinute - last.t <= 60 * 1440 else { return nil }
        return last.value
    }

    /// Главный VO2max на экранах: значение Apple, если есть, иначе собственная оценка
    var displayVO2: Double? { appleVO2 ?? currentVO2 }

    var currentLevel: Double? { result?.series.last?.level }

    /// Замеры HRV за сегодняшние сутки — для периода «Д»
    var hrvToday: [SeriesPoint] {
        guard let raw else { return [] }
        let from = (raw.days - 1) * 1440
        return raw.hrv.filter { $0.t >= from }.map { SeriesPoint(date: date($0.t), value: $0.value) }
    }

    private func notifyIfLow() {
        guard lowAlert, let l = currentLevel, l < Double(lowAlertLevel) else { return }
        let key = "lowAlertDay"
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard UserDefaults.standard.double(forKey: key) != today else { return }
        UserDefaults.standard.set(today, forKey: key)
        let c = UNMutableNotificationContent()
        c.title = tr("Резерв \(Int(l))", "Reserve \(Int(l))")
        c.body = tr("Запас энергии низкий. Хорошее время для отдыха.", "Energy reserve is low. A good time to rest.")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low", content: c, trigger: nil))
    }
}
