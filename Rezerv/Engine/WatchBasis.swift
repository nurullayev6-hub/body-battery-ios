import Foundation

/// То, что телефон передаёт часам для самостоятельного расчёта.
/// Часы хранят в Здоровье только последние дни, поэтому длинные нормы (ВСР и пульс покоя за 1–2 месяца,
/// нагрузка за 6 недель) и профиль приходят с телефона и хранятся на часах до следующей встречи.
struct WatchBasis: Codable, Equatable {
    struct PMCDay: Codable, Equatable { var date: Date; var load: Double; var ctl: Double; var atl: Double }
    /// Уровень резерва в начале дня (в полночь)
    struct LevelMark: Codable, Equatable { var date: Date; var level: Double }

    var generated: Date
    var english: Bool
    var profile: Profile
    /// Дневные показатели до вчера включительно (для готовности)
    var days: [DailyHealth]
    /// Нагрузка по дням до вчера включительно
    var pmc: [PMCDay]
    var levels: [LevelMark]

    static let contextKey = "basis"
    private static let storeKey = "watchBasis"

    static func load() -> WatchBasis? {
        UserDefaults.standard.data(forKey: storeKey).flatMap { try? JSONDecoder().decode(WatchBasis.self, from: $0) }
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: WatchBasis.storeKey) }
    }
}
