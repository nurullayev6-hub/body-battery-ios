import Foundation

/// Готовые цифры, которые iPhone отправляет на часы. Без телефона часы досчитывают резерв сами
/// от этой точки по своим замерам (WatchEngine), тяжёлые расчёты остаются на телефоне.
struct WatchSnapshot: Codable, Equatable {
    struct Item: Codable, Equatable { var name: String; var value: Double }
    struct Part: Codable, Equatable { var name: String; var score: Double; var note: String }
    /// Отрезок гипнограммы: минуты от отбоя, длина в минутах, стадия (deep/core/rem/awake)
    struct Seg: Codable, Equatable { var start: Int; var length: Int; var stage: String }

    var generated: Date
    var english: Bool = false

    var reserve: Int
    var charged: Int
    var spent: Int
    /// Изменение резерва по часам сегодня, 24 значения
    var hourly: [Double]
    /// Сколько часов сегодняшнего дня уже прошло
    var hoursDone: Int
    var gained: [Item]
    var lost: [Item]

    var readiness: Int?
    var readinessTitle: String?
    var readinessAdvice: String?
    var readinessParts: [Part]

    var sleepScore: Int?
    var sleepMinutes: Int?
    var bedtime: Date?
    var wake: Date?
    /// Минуты по стадиям: имя — deep/core/rem/awake
    var stages: [Item]
    var hypnogram: [Seg]
    var sleepHRV: Double?
    var sleepHRMin: Double?
    var sleepResp: Double?
    var sleepCharge: Int?

    var hrNow: Int?
    var hrNowAt: Date?
    /// Пульс сегодня по 10 минут с полуночи, 144 значения
    var hrDay: [Double?]
    var hrMax: Int?
    var hrMaxAt: Date?
    var hrMin: Int?
    var hrMinAt: Date?
    var restingHR: Int?
    var steps: Int?

    // База для расчёта на самих часах (когда телефона нет рядом).
    // Часы продолжают считать резерв от этой точки по своим замерам и тем же формулам.
    /// До какого момента телефон посчитал резерв по данным
    var asOf: Date? = nil
    /// Точный уровень резерва в момент asOf
    var level: Double? = nil
    var profRest: Double? = nil
    var profReserve: Double? = nil
    var hrvBase: Double? = nil
    var lastHRV: Double? = nil
    /// До какого момента часы досчитали сами (nil — цифры только с телефона)
    var watchUntil: Date? = nil

    static let contextKey = "snap"
    static let storeKey = "watchSnapshot"
    /// Последние цифры, пришедшие с телефона (от них часы считают дальше)
    static let baseKey = "watchSnapshotBase"

    /// Общая папка приложения на часах и усложнений (имя группы приходит из Info.plist)
    static var appGroup: String? { Bundle.main.object(forInfoDictionaryKey: "RezervAppGroup") as? String }
    static var sharedDefaults: UserDefaults? { appGroup.flatMap { UserDefaults(suiteName: $0) } }

    static func load() -> WatchSnapshot? {
        let d = sharedDefaults?.data(forKey: storeKey) ?? UserDefaults.standard.data(forKey: storeKey)
        return d.flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
    }

    static func loadBase() -> WatchSnapshot? {
        let d = sharedDefaults?.data(forKey: baseKey) ?? UserDefaults.standard.data(forKey: baseKey)
        return d.flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
    }

    func saveBase() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        WatchSnapshot.sharedDefaults?.set(d, forKey: WatchSnapshot.baseKey)
        UserDefaults.standard.set(d, forKey: WatchSnapshot.baseKey)
    }

    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        WatchSnapshot.sharedDefaults?.set(d, forKey: WatchSnapshot.storeKey)
        UserDefaults.standard.set(d, forKey: WatchSnapshot.storeKey)
    }

    func t(_ ru: String, _ en: String) -> String { english ? en : ru }

    /// 2 — высокий, 1 — средний, 0 — низкий
    static func band(_ v: Int) -> Int { v >= 60 ? 2 : (v >= 30 ? 1 : 0) }

    func levelTitle(_ v: Int) -> String {
        switch WatchSnapshot.band(v) {
        case 2: return t("Высокий", "High")
        case 1: return t("Средний", "Medium")
        default: return t("Низкий", "Low")
        }
    }

    func stageTitle(_ s: String) -> String {
        switch s {
        case "deep": return t("Глубокий", "Deep")
        case "core": return t("Основной", "Core")
        case "rem": return t("Быстрый", "REM")
        default: return t("Пробужд.", "Awake")
        }
    }

    /// Пример для предпросмотра и пустого усложнения
    static var sample: WatchSnapshot {
        let now = Date()
        let cal = Calendar.current
        let day = cal.startOfDay(for: now)
        let hourly: [Double] = [2, 4, 5, 5, 4, 3, 2, -2, -3, -1, -1, -2, -1, -1, -2, -1, -1, -1, -14, -2, -1, -1, -1, 0]
        var hr: [Double?] = []
        for i in 0..<144 {
            let m = Double(i * 10)
            let base = i < 43 ? 50 + 3 * sin(m / 37) : 68 + 9 * sin(m / 23)
            hr.append(base)
        }
        return WatchSnapshot(
            generated: now, english: false,
            reserve: 72, charged: 52, spent: 14,
            hourly: hourly, hoursDone: min(24, cal.component(.hour, from: now) + 1),
            gained: [Item(name: "Сон", value: 52), Item(name: "Отдых", value: 4)],
            lost: [Item(name: "Активность", value: 11), Item(name: "Стресс", value: 7), Item(name: "Фон", value: 3)],
            readiness: 81, readinessTitle: "Высокая",
            readinessAdvice: "Хорошее восстановление. Подойдут интервалы или темповый бег 40–50 минут.",
            readinessParts: [Part(name: "ВСР", score: 80, note: "48 мс"), Part(name: "Пульс покоя", score: 72, note: "52"),
                             Part(name: "Сон", score: 84, note: "7:24"), Part(name: "Нагрузка", score: 55, note: "норма")],
            sleepScore: 84, sleepMinutes: 444,
            bedtime: day.addingTimeInterval(-19 * 60), wake: day.addingTimeInterval(7 * 3600 + 12 * 60),
            stages: [Item(name: "deep", value: 72), Item(name: "core", value: 258), Item(name: "rem", value: 101), Item(name: "awake", value: 13)],
            hypnogram: [Seg(start: 0, length: 60, stage: "deep"), Seg(start: 60, length: 130, stage: "core"), Seg(start: 190, length: 35, stage: "rem"),
                        Seg(start: 225, length: 70, stage: "core"), Seg(start: 295, length: 10, stage: "awake"), Seg(start: 305, length: 45, stage: "rem"),
                        Seg(start: 350, length: 60, stage: "core"), Seg(start: 410, length: 41, stage: "deep")],
            sleepHRV: 48, sleepHRMin: 47, sleepResp: 14.2, sleepCharge: 52,
            hrNow: 64, hrNowAt: now, hrDay: hr, hrMax: 100, hrMaxAt: day.addingTimeInterval(8 * 3600 + 10 * 60),
            hrMin: 47, hrMinAt: day.addingTimeInterval(4 * 3600 + 10 * 60), restingHR: 52, steps: 6420)
    }
}
