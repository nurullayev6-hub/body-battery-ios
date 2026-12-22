import Foundation

/// Все времена внутри движка — целые минуты от `RawData.base` (полночь «вспомогательного» дня 0).
/// Это повторяет модель веб-демо, поэтому формулы переносятся один к одному.

enum SleepStage: String, Codable, CaseIterable {
    case deep, core, rem, awake

    var title: String {
        switch self {
        case .deep: return tr("Глубокий", "Deep")
        case .core: return tr("Основной", "Core")
        case .rem: return "REM"
        case .awake: return tr("Бодрствование", "Awake")
        }
    }
}

struct Profile: Codable, Equatable {
    var age: Int = 32
    var weight: Double = 78
    var restingHR: Double = 56
    var hrvBaseline: Double = 48
    var maxHR: Double = 186
    var female: Bool = false
    /// Пульс на пороге (LTHR). 0 — оценка 88% от максимального.
    var lthr: Double = 0

    var hrReserve: Double { max(20, maxHR - restingHR) }
    var thresholdHR: Double { lthr > 0 ? lthr : (0.88 * maxHR).rounded() }
}

struct SleepWindow: Equatable {
    var start: Int           // минуты от base, округлено вниз до 5
    var end: Int             // округлено вверх до 5
    var latency: Int
    /// Точные минуты по записям Здоровья (как в приложении «Здоровье»), без округления до 5-мин слотов
    var asleep: Int = 0
    var inBed: Int = 0
    var stages: [SleepStage: Int] = [:]
    /// Точные засыпание и пробуждение, минуты от base (start/end округлены до 5 минут для слотов)
    var from: Int? = nil
    var to: Int? = nil
}

/// Поминутная точка тренировки (HKWorkout + HeartRate + Distance + StepCount)
struct WorkoutPoint: Codable, Equatable {
    var t: Int
    var hr: Double?
    var speed: Double        // м/с
    var cadence: Double      // шаг/мин
    var distance: Double     // м, накопительно
    var elevGain: Double     // м, накопительно
    var ele: Double?         // высота, м (если есть маршрут)
}

struct WorkoutRecord: Identifiable, Codable, Equatable {
    var id: UUID
    var type: String
    var symbol: String
    var isRun: Bool
    var isBike: Bool
    var start: Int           // минуты от base
    var end: Int
    var startDate: Date
    var kcal: Double?
    var recovery1: Double?   // HeartRateRecoveryOneMinute
    var stream: [WorkoutPoint]
    var seconds: Double? = nil       // точная длительность из Здоровья, сек
    var route: [RoutePoint]? = nil   // маршрут GPS (прорежен до ~400 точек)
    var tempC: Double? = nil         // погода из Здоровья: температура, °C
    var humidity: Double? = nil      // влажность, %
    var elapsed: Double? = nil       // общее время от старта до финиша с паузами, сек
    var pauses: [[Double]]? = nil    // паузы, секунды от старта: [[начало, конец], …]

    var duration: Int { max(1, end - start) }
    var isWalk: Bool { symbol == "figure.walk" || symbol == "figure.hiking" }
    /// Тренировка от 10 минут расходует запас как нагрузка; прогулки считаются по шагам
    var drainsAsWorkout: Bool { duration >= EnergyConfig.minWorkoutMin && !isWalk }
}

/// Точка маршрута: широта, долгота, секунда от начала тренировки
struct RoutePoint: Codable, Equatable {
    var lat: Double
    var lon: Double
    var t: Double
}

struct TimedValue: Codable, Equatable {
    var t: Int
    var value: Double
}

/// «Сырые» данные в форме, близкой к HealthKit, разложенные по 5-минутным слотам.
struct RawData {
    var base: Date
    var days: Int
    var heartRate: [Double?]      // средний пульс за слот
    var steps: [Double]           // шаги за слот
    var hrv: [TimedValue]         // SDNN, мс
    var sleep: [SleepStage?]      // стадия сна в слоте
    var respiratory: [TimedValue] // дыхание, вдох/мин
    var spo2: [TimedValue]
    var restingHR: [Double?]      // по дням
    var sleepWindows: [SleepWindow?] // ночь, закончившаяся в день k
    var workouts: [WorkoutRecord]     // тренировки отображаемой недели
    var allWorkouts: [WorkoutRecord]  // все тренировки за 90 дней (для VO2max)
    var vo2Apple: [TimedValue]        // HKQuantityTypeIdentifierVO2Max
    var hourDistance: [Double] = []   // ходьба и бег по часам недели, м (days × 24)
    var hourFlights: [Double] = []    // этажи по часам недели

    var slotCount: Int { heartRate.count }

    func date(_ minute: Int) -> Date { base.addingTimeInterval(TimeInterval(minute * 60)) }
    func minute(_ date: Date) -> Int { Int((date.timeIntervalSince(base) / 60).rounded(.down)) }
}

enum ActivityKind: String, Codable {
    case nodata, sleep, activity, rest, low, med, high

    var title: String {
        switch self {
        case .nodata: return tr("Нет данных", "No data")
        case .sleep: return tr("Сон", "Sleep")
        case .activity: return tr("Активность", "Activity")
        case .rest: return tr("Отдых", "Rest")
        case .low: return tr("Низкий стресс", "Low stress")
        case .med: return tr("Средний стресс", "Medium stress")
        case .high: return tr("Высокий стресс", "High stress")
        }
    }
}

struct EnergyParts: Codable, Equatable {
    var sleep = 0.0, base = 0.0, stress = 0.0, activity = 0.0
    var total: Double { sleep + base + stress + activity }
}

struct EnergyPoint: Codable, Equatable {
    var m: Int
    var hr: Double?
    var steps: Double
    var hrv: Double?
    var stage: SleepStage?
    var kind: ActivityKind
    var stress: Int?
    var level: Double
    var parts: EnergyParts
    /// Слот внутри тренировки или в первые 20 минут после неё
    var workout = false
}

struct SleepScoreComponent: Identifiable {
    var id: String { name }
    var name: String
    var max: Int
    var pts: Int
    var note: String
}

struct Night {
    var window: SleepWindow
    var hrvAvg: Double?
    var hrAvg: Double
    var qHRV: Double
    var qHR: Double
    var q: Double { qHRV * qHR }
    var stages: [SleepStage: Int]
    var charge: Double = 0
    var awakenings: Int
    var inBed: Int
    var asleep: Int
    var efficiency: Double
    var resp: Double?
    var hrMin: Double?
    var hrMinAt: Int?
    var segments: [(m: Int, stage: SleepStage)]
    var score: Int = 0
    var scoreParts: [SleepScoreComponent] = []

    var start: Int { window.start }
    var end: Int { window.end }
    /// Время засыпания и пробуждения с точностью до минуты — для подписей
    var fellAsleep: Int { window.from ?? window.start }
    var wokeUp: Int { window.to ?? window.end }
}

struct EnergyResult {
    var series: [EnergyPoint]
    var nights: [Night?]
}

// MARK: - История для тренировочной аналитики (год тренировок и дневных показателей)

enum SportGroup: String, Codable, CaseIterable {
    case run, ride, walk, swim, strength, team, other

    var title: String {
        switch self {
        case .run: return tr("Бег", "Running")
        case .ride: return tr("Велосипед", "Cycling")
        case .walk: return tr("Ходьба", "Walking")
        case .swim: return tr("Плавание", "Swimming")
        case .strength: return tr("Силовые", "Strength")
        case .team: return tr("Игровые", "Team sports")
        case .other: return tr("Другое", "Other")
        }
    }
}

/// Тренировка для расчёта нагрузки: поминутный пульс без привязки к профилю,
/// чтобы TRIMP и зоны пересчитывались при смене макс. пульса или порога.
struct LoadWorkout: Codable, Identifiable, Equatable {
    var id: UUID
    var start: Date
    var minutes: Int
    var activity: UInt       // HKWorkoutActivityType.rawValue
    var group: SportGroup
    var hr: [Int]            // средний пульс по минутам, 0 — нет замера
    var distance: Double     // м
    var kcal: Double?

    var hasHR: Bool { hr.contains { $0 > 0 } }
}

/// Показатели одного дня. Сон — ночь, закончившаяся утром этого дня.
struct DailyHealth: Codable, Equatable {
    var date: Date
    var rhr: Double?
    var hrv: Double?          // SDNN, мс, по возможности за ночь
    var sleepMin: Double?     // минуты сна в основной ночной сессии
    var sleepOnset: Double?   // время засыпания, минуты от 18:00 предыдущего дня
    var sleepWake: Double?    // время пробуждения, минуты от 18:00 предыдущего дня
    var resp: Double?         // дыхание во сне/за день, вдох/мин
    var steps: Double?        // шаги за день
    var distance: Double?     // ходьба и бег за день, м
    var flights: Double?      // пройдено этажей
    var hrNight: Double? = nil // средний пульс за ночь
}

struct TrainingHistory {
    static let workoutDays = 365
    static let healthDays = 365

    var today: Date               // полночь сегодняшнего дня
    var workouts: [LoadWorkout]   // по возрастанию даты
    var days: [DailyHealth]       // healthDays штук, последний — сегодня
}
