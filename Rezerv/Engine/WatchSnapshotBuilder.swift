import Foundation

extension WatchSnapshot {
    /// Собирает экраны часов из расчёта резерва. Одинаково на телефоне и на самих часах:
    /// последний день в raw — сегодня.
    static func make(raw: RawData, result: EnergyResult, endMinute: Int, readiness rd: Readiness?) -> WatchSnapshot? {
        let today = raw.days - 1
        guard let sum = DaySummary.make(result.series, day: today) else { return nil }
        let dayStart = today * 1440

        // Резерв по часам: изменение уровня за каждый час
        var prev = DaySummary.make(result.series, day: today - 1)?.current ?? sum.points.first?.level ?? sum.current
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

        // Сон прошлой ночи
        var stages: [Item] = []
        var hyp: [Seg] = []
        let n: Night? = today < result.nights.count ? result.nights[today] : nil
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
        let nowSlot = min(s0 + 287, endMinute / 5)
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
        // Шаги по часам и расход резерва на ходьбу (активность вне тренировок)
        var stepsHourly = [Double](repeating: 0, count: 24)
        for h in 0..<24 {
            let a = s0 + h * 12, b = min(a + 12, raw.steps.count)
            if a < b { stepsHourly[h] = raw.steps[a..<b].reduce(0, +) }
        }
        let walk = sum.points.filter { p in
            p.kind == .activity && !raw.workouts.contains { p.m >= $0.start && p.m < $0.end + EnergyConfig.postWorkoutMin }
        }.reduce(0.0) { $0 + $1.parts.activity }
        let stepsYesterday: Int? = {
            guard today >= 1 else { return nil }
            let a = s0 - 288, b = min(s0 - 288 + max(0, endMinute - dayStart) / 5, raw.steps.count)
            return a >= 0 && a < b ? Int(raw.steps[a..<b].reduce(0, +).rounded()) : nil
        }()
        let stepsToday: Double = {
            let a = s0, b = min(s0 + 288, raw.steps.count)
            return a < b ? raw.steps[a..<b].reduce(0, +) : 0
        }()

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
            bedtime: n.map { raw.date($0.start) }, wake: n.map { raw.date($0.end) },
            stages: stages, hypnogram: hyp,
            sleepHRV: n?.hrvAvg, sleepHRMin: n?.hrMin, sleepResp: n?.resp,
            sleepCharge: n.map { Int($0.charge.rounded()) },
            hrNow: hrNow.map { Int($0.v.rounded()) }, hrNowAt: hrNow.map { raw.date($0.i * 5) },
            hrDay: hr10,
            hrMax: hrMax.map { Int($0.v.rounded()) }, hrMaxAt: hrMax.map { raw.date($0.i * 5) },
            hrMin: hrMin.map { Int($0.v.rounded()) }, hrMinAt: hrMin.map { raw.date($0.i * 5) },
            restingHR: raw.restingHR.count > today ? raw.restingHR[today].map { Int($0.rounded()) } : nil,
            steps: Int(stepsToday.rounded()),
            stepsHourly: stepsHourly,
            distanceKm: raw.hourDistance.count >= (today + 1) * 24 ? raw.hourDistance[today * 24..<(today + 1) * 24].reduce(0, +) / 1000 : nil,
            flights: raw.hourFlights.count >= (today + 1) * 24 ? Int(raw.hourFlights[today * 24..<(today + 1) * 24].reduce(0, +).rounded()) : nil,
            walkDrain: Int((-walk).rounded()),
            stepsYesterday: stepsYesterday)
    }
}
