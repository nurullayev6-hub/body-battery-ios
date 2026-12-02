import Foundation
import WatchConnectivity

/// Связь с приложением на часах: после каждого обновления iPhone отправляет готовые цифры.
final class PhoneWatchLink: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchLink()
    private var lastComplicationPush: Date?

    func activate() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        s.delegate = self
        s.activate()
    }

    @MainActor
    func send(_ m: AppModel) {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        guard let snap = WatchSnapshot.build(m), let data = try? JSONEncoder().encode(snap) else { return }
        var ctx: [String: Any] = [WatchSnapshot.contextKey: data]
        if let basis = WatchBasis.build(m), let b = try? JSONEncoder().encode(basis) { ctx[WatchBasis.contextKey] = b }
        try? s.updateApplicationContext(ctx)
        // Усложнения на циферблате: у iOS ограниченный запас таких отправок в день, поэтому не чаще раза в 30 минут
        if s.isComplicationEnabled, s.remainingComplicationUserInfoTransfers > 0,
           Date().timeIntervalSince(lastComplicationPush ?? .distantPast) > 30 * 60 {
            s.transferCurrentComplicationUserInfo([WatchSnapshot.contextKey: data])
            lastComplicationPush = Date()
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.send(AppModel.shared) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

extension WatchSnapshot {
    /// Собирает цифры для часов из того, что уже посчитано на телефоне
    @MainActor
    static func build(_ m: AppModel) -> WatchSnapshot? {
        guard let raw = m.raw, let res = m.result else { return nil }
        return make(raw: raw, result: res, endMinute: m.endMinute, readiness: m.report?.readiness)
    }
}

extension WatchBasis {
    /// База для расчёта на часах: профиль, дни для готовности, нагрузка, уровень резерва на полночь
    @MainActor
    static func build(_ m: AppModel) -> WatchBasis? {
        guard let raw = m.raw, let res = m.result else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = (m.historyForWatch?.days ?? []).filter { $0.date < today }.suffix(70)
        let pmc = (m.report?.pmc ?? []).filter { $0.date < today }.suffix(42)
            .map { WatchBasis.PMCDay(date: $0.date, load: $0.load, ctl: $0.ctl, atl: $0.atl) }
        var levels: [WatchBasis.LevelMark] = []
        for k in 1..<raw.days {
            let idx = k * 288 - 1
            guard idx < res.series.count else { break }
            levels.append(WatchBasis.LevelMark(date: raw.date(k * 1440), level: res.series[idx].level))
        }
        return WatchBasis(generated: Date(), english: Lang.isEnglish, profile: m.profile,
                          days: Array(days), pmc: Array(pmc), levels: levels)
    }
}
