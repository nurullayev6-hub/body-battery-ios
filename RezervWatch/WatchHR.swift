import Foundation
import HealthKit

/// Пульс прямо с часов: читает последние замеры из Здоровья на часах,
/// пока приложение открыто. Тренировку (живой пульс) не запускает — батарея не тратится.
@MainActor
final class WatchHR: ObservableObject {
    static let shared = WatchHR()

    @Published private(set) var bpm: Int?
    @Published private(set) var at: Date?

    private let store = HKHealthStore()
    private let type = HKQuantityType(.heartRate)
    private var query: HKAnchoredObjectQuery?
    private var asked = false

    /// Пульс сейчас: свежий замер часов, если он новее того, что прислал телефон
    func now(_ s: WatchSnapshot) -> Int? {
        if let bpm, let at, at >= (s.hrNowAt ?? .distantPast) { return bpm }
        return s.hrNow ?? bpm
    }

    func nowAt(_ s: WatchSnapshot) -> Date? {
        if bpm != nil, let at, at >= (s.hrNowAt ?? .distantPast) { return at }
        return s.hrNowAt ?? at
    }

    func start() {
        guard HKHealthStore.isHealthDataAvailable(), query == nil else { return }
        if asked { run(); return }
        Task { @MainActor in
            // один запрос на всё, что нужно расчёту на часах (пульс, ВСР, сон, шаги, тренировки…)
            try? await HealthService.shared.requestAuthorization()
            self.asked = true
            self.run()
            WatchStore.shared.recompute()
        }
    }

    func stop() {
        if let q = query { store.stop(q) }
        query = nil
    }

    private func run() {
        guard query == nil else { return }
        let pred = HKQuery.predicateForSamples(withStart: Date().addingTimeInterval(-6 * 3600), end: nil)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let handler: (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = { [weak self] _, samples, _, _, _ in
            guard let last = (samples as? [HKQuantitySample])?.max(by: { $0.endDate < $1.endDate }) else { return }
            let v = Int(last.quantity.doubleValue(for: unit).rounded())
            let d = last.endDate
            Task { @MainActor in
                guard let self else { return }
                if let old = self.at, old > d { return }
                self.bpm = v
                self.at = d
            }
        }
        let q = HKAnchoredObjectQuery(type: type, predicate: pred, anchor: nil, limit: HKObjectQueryNoLimit, resultsHandler: handler)
        q.updateHandler = handler
        query = q
        store.execute(q)
    }
}
