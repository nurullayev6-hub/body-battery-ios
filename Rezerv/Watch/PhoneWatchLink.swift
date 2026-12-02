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
        try? s.updateApplicationContext([WatchSnapshot.contextKey: data])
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
        guard let raw = m.raw, let sum = m.summary(day: 7) else { return nil }
        let dayStart = 7 * 1440

        // Резерв по часам: изменение уровня за каждый час
        var prev = m.summary(day: 6)?.current ?? sum.points.first?.level ?? sum.current
        var hourly = [Double](repeating: 0, count: 24)
        var hoursDone = 0
        for h in 0..<24 {
            guard let last = sum.points.last(where: { ($0.m - dayStart) / 60 == h }) else { continue }
            hourly[h] = (last.level - prev).rounded()
            prev = last.level
            hoursDone = h + 1
        }
        let gained = sum.bySource.filter { $0.1 >= 0.5 }.map { Item(name: $0.0, value: $0.1.rounded()) }
        let lost = sum.bySource.filter { $0.1 <= -0.5 }.map { Item(name: $0.0, value: (-$0.1).rounded()) }

        // Готовность
        let rd = m.report?.readiness

        // Сон прошлой ночи
        var stages: [Item] = []
        var hyp: [Seg] = []
        let n = m.night(endingOn: 7)
        if let n {
            for st in [SleepStage.deep, .core, .rem, .awake] {
                stages.append(Item(name: st.rawValue, value: Double(n.stages[st] ?? 0)))
            }
            for seg in n.segments {
                let off = seg.m - n.start
                if var last = hyp.last, last.stage == seg.stage.rawValue, last.start + last.length == off {
                    last.length += 5
                    hyp[hyp.count - 1] = last
                } else {
                    hyp.append(Seg(start: off, length: 5, stage: seg.stage.rawValue))
                }
            }
        }

        // Пульс сегодня: 5-минутные слоты → по 10 минут, максимум, минимум, последний замер
        let s0 = dayStart / 5
        let nowSlot = min(s0 + 287, m.endMinute / 5)
        var hr10: [Double?] = []
        var hrMax: (v: Double, i: Int)?
        var hrMin: (v: Double, i: Int)?
        var hrNow: (v: Double, i: Int)?
        for j in 0..<144 {
            var vals: [Double] = []
            for i in [s0 + 2 * j, s0 + 2 * j + 1] where i < raw.heartRate.count && i <= nowSlot {
                guard let v = raw.heartRate[i] else { continue }
                vals.append(v)
                if hrMax == nil || v > hrMax!.v { hrMax = (v, i) }
                if hrMin == nil || v < hrMin!.v { hrMin = (v, i) }
                hrNow = (v, i)
            }
            hr10.append(vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count))
        }
        let stepsToday: Double = {
            let a = s0, b = min(s0 + 288, raw.steps.count)
            return a < b ? raw.steps[a..<b].reduce(0, +) : 0
        }()

        // До какого момента есть данные: дальше часы досчитают сами по своим замерам
        let asOf: Date = sum.points.last(where: { $0.kind != .nodata }).map { m.date($0.m + 5) } ?? m.date(dayStart)

        return WatchSnapshot(
            generated: Date(), english: Lang.isEnglish,
            reserve: Int(sum.current.rounded()),
            charged: Int(sum.charged.rounded()),
            spent: Int((-sum.drained).rounded()),
            hourly: hourly, hoursDone: hoursDone,
            gained: gained, lost: lost,
            readiness: rd?.score, readinessTitle: rd?.title, readinessAdvice: rd?.advice,
            readinessParts: (rd?.parts ?? []).map { Part(name: $0.name, score: $0.score, note: $0.note) },
            sleepScore: n.map { $0.score }, sleepMinutes: n.map { $0.asleep },
            bedtime: n.map { m.date($0.start) }, wake: n.map { m.date($0.end) },
            stages: stages, hypnogram: hyp,
            sleepHRV: n?.hrvAvg, sleepHRMin: n?.hrMin, sleepResp: n?.resp,
            sleepCharge: n.map { Int($0.charge.rounded()) },
            hrNow: hrNow.map { Int($0.v.rounded()) }, hrNowAt: hrNow.map { m.date($0.i * 5) },
            hrDay: hr10,
            hrMax: hrMax.map { Int($0.v.rounded()) }, hrMaxAt: hrMax.map { m.date($0.i * 5) },
            hrMin: hrMin.map { Int($0.v.rounded()) }, hrMinAt: hrMin.map { m.date($0.i * 5) },
            restingHR: raw.restingHR.count > 7 ? raw.restingHR[7].map { Int($0.rounded()) } : nil,
            steps: Int(stepsToday.rounded()),
            asOf: asOf, level: sum.current,
            profRest: m.profile.restingHR, profReserve: m.profile.hrReserve, hrvBase: m.profile.hrvBaseline,
            lastHRV: raw.hrv.last?.value)
    }
}
