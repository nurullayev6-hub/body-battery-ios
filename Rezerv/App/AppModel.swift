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

    init() {
        if !authorized { state = .needsAccess }
    }

    func connect() async {
        guard HealthService.isAvailable else { state = .failed(tr("Apple Health недоступно на этом устройстве", "Apple Health is not available on this device")); return }
        do {
            try await HealthService.shared.requestAuthorization()
            if !authorized {
                HealthService.shared.startBackgroundObservers { await AppModel.shared.refresh(background: true) }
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

    func refresh(background: Bool = false) async {
        guard authorized, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        if raw == nil { state = .loading }
        let now = Date()
        do {
            let hs = HealthService.shared
            if hs.needsNewAuthorization && !background { try? await hs.requestAuthorization() }
            autoProfile = await hs.loadProfile(now: now)
            var p = autoProfile
            if overrideMaxHR > 0 { p.maxHR = overrideMaxHR }
            if overrideRestingHR > 0 { p.restingHR = overrideRestingHR }
            if overrideLTHR > 0 { p.lthr = overrideLTHR }
            profile = p
            let r = try await hs.loadWeek(now: now, cache: cache)
            raw = r
            endMinute = r.minute(now)
            recompute()
            lastSync = now
            state = .ready
            if background { notifyIfLow() }
            historyLoading = history == nil
            if let h = try? await hs.loadHistory(now: now, cache: loadCache) {
                history = h
                recomputeTraining()
            }
            historyLoading = false
            await GitHubSync.sync(self)
            await CloudSync.sync(self)
        } catch {
            if raw == nil { state = .failed(error.localizedDescription) }
        }
    }

    func recompute() {
        guard let raw else { return }
        let res = EnergyEngine.compute(raw, profile: profile, endMinute: endMinute)
        result = res
        workouts = raw.workouts
            .filter { $0.start >= 1440 && $0.end <= endMinute }
            .map { ($0, WorkoutEngine.analyze($0, profile: profile)) }
            .reversed()
        runs = raw.allWorkouts.map { w in
            let a = WorkoutEngine.analyze(w, profile: profile)
            return RunVO2(workout: w, analysis: a, estimate: VO2Engine.estimate(w.stream, profile: profile))
        }.sorted { $0.workout.start > $1.workout.start }
        if let l = res.series.last?.level { UserDefaults.standard.set(l, forKey: "lastLevel") }
        recomputeTraining()
    }

    func recomputeTraining() {
        guard let history else { return }
        report = TrainingEngine.compute(patched(history), runs: raw?.allWorkouts ?? [], profile: profile, vo2: currentVO2)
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
            if h.days[i].hrv == nil {
                let dayVals = raw.hrv.filter { $0.t >= k * 1440 && $0.t < (k + 1) * 1440 }.map(\.value)
                h.days[i].hrv = n?.hrvAvg ?? (dayVals.isEmpty ? nil : mean(dayVals))
            }
            if h.days[i].rhr == nil, k < raw.restingHR.count { h.days[i].rhr = raw.restingHR[k] }
            if h.days[i].sleepMin == nil, let n, n.asleep >= 60 { h.days[i].sleepMin = Double(n.asleep) }
        }
        return h
    }

    // MARK: Удобные выборки

    func summary(day k: Int) -> DaySummary? {
        guard let s = result?.series else { return nil }
        return DaySummary.make(s, day: k)
    }

    func night(endingOn k: Int) -> Night? {
        guard let n = result?.nights, k >= 0, k < n.count else { return nil }
        return n[k]
    }

    func dayDate(_ k: Int) -> Date {
        (raw?.base ?? Calendar.current.startOfDay(for: Date())).addingTimeInterval(TimeInterval(k * 86400))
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
