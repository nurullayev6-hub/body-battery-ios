import Foundation
import CryptoKit
import Security

/// «Резерв Облако»: отправка данных Здоровья и рассчитанных метрик на сервер (Cloudflare Worker из папки cloud/),
/// откуда их читает Claude через MCP-коннектор. Сервер общий для нескольких людей: у каждого свой ключ,
/// созданный на его телефоне; данные на сервере разделены по ключу. Ключ хранится в Связке ключей.
/// Сборки TestFlight получают адрес сервера и код приглашения в CloudConfig.json (см. ci/cloud-config.sh).
enum CloudSync {
    static let schema = "rezerv-sync-1"
    private static let urlKey = "cloudURL"
    private static let autoKey = "cloudAuto"
    private static let lastKey = "cloudLast"
    private static let lastFullKey = "cloudLastFull"
    private static let statusKey = "cloudStatus"
    private static let streamsKey = "cloudStreamsSent"
    private static let tokenAccount = "rezerv-cloud-token"
    private static let inviteKey = "cloudInvite"
    private static let registeredKey = "cloudRegistered"
    static let minInterval: TimeInterval = 60 * 60
    static let fullInterval: TimeInterval = 12 * 3600
    static let recentDays = 10

    // MARK: Настройки

    /// Адрес и код из сборки (TestFlight)
    static let bundled: (url: String, invite: String)? = {
        guard let u = Bundle.main.url(forResource: "CloudConfig", withExtension: "json"),
              let d = try? Data(contentsOf: u),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: String],
              let url = j["url"], url.hasPrefix("https://"), let inv = j["invite"], !inv.isEmpty else { return nil }
        return (url, inv)
    }()

    static var serverURL: String {
        get {
            let s = UserDefaults.standard.string(forKey: urlKey) ?? ""
            return s.isEmpty ? (bundled?.url ?? "") : s
        }
        set {
            var s = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.hasSuffix("/") { s.removeLast() }
            if !s.isEmpty && !s.lowercased().hasPrefix("http") { s = "https://" + s }
            UserDefaults.standard.set(s, forKey: urlKey)
        }
    }
    static var auto: Bool {
        get { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoKey) }
    }
    static var invite: String {
        get {
            let s = UserDefaults.standard.string(forKey: inviteKey) ?? ""
            return s.isEmpty ? (bundled?.invite ?? "") : s
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: inviteKey) }
    }
    static var isRegistered: Bool {
        get { UserDefaults.standard.bool(forKey: registeredKey) }
        set { UserDefaults.standard.set(newValue, forKey: registeredKey) }
    }
    static var lastSync: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }
    static var status: String { UserDefaults.standard.string(forKey: statusKey) ?? "" }
    static var isConfigured: Bool { serverURL.lowercased().hasPrefix("https://") && token != nil }

    /// Адрес, который добавляется в Claude как коннектор
    static var connectorURL: String? {
        guard isConfigured, isRegistered, let token else { return nil }
        return serverURL + "/mcp/" + token
    }

    // MARK: Ключ в Связке ключей

    static var token: String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: tokenAccount,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Создаёт ключ, если его ещё нет, и возвращает его
    @discardableResult
    static func ensureToken() -> String {
        if let t = token { return t }
        return regenerateToken()
    }

    /// Новый случайный ключ (32 байта, base64url). Старый перестаёт работать после обновления секрета на GitHub.
    @discardableResult
    static func regenerateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        let t = "rz_" + Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: tokenAccount]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(t.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
        UserDefaults.standard.removeObject(forKey: lastFullKey)
        UserDefaults.standard.removeObject(forKey: streamsKey)
        isRegistered = false
        return t
    }

    // MARK: Сеть

    enum SyncError: LocalizedError {
        case notConfigured, badURL, http(Int, String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: return tr("Не указан адрес сервера", "Server address is missing")
            case .badURL: return tr("Адрес должен начинаться с https://", "The address must start with https://")
            case .http(401, _): return tr("Ключ не зарегистрирован на сервере. Нажмите «Подключить»", "The key is not registered on the server. Tap Connect")
            case .http(403, let m) where m.contains("invite"): return tr("Неверный код приглашения", "Wrong invite code")
            case .http(403, let m) where m.contains("limit"): return tr("На сервере больше нет мест для новых людей", "The server has no room for new users")
            case .http(403, let m) where m.contains("closed"): return tr("Регистрация на сервере закрыта: владелец не задал код приглашения", "Registration is closed: the owner has not set an invite code")
            case .http(let c, let m): return tr("Сервер ответил \(c): \(m)", "Server replied \(c): \(m)")
            }
        }
    }

    private static func send(_ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let token else { throw SyncError.notConfigured }
        guard serverURL.lowercased().hasPrefix("https://"), let url = URL(string: serverURL + path) else { throw SyncError.badURL }
        var r = URLRequest(url: url)
        r.httpMethod = body == nil ? "GET" : "POST"
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("Rezerv-iOS", forHTTPHeaderField: "User-Agent")
        if let body {
            r.httpBody = try JSONSerialization.data(withJSONObject: sanitize(body))
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        r.timeoutInterval = 30
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        guard code == 200 else { throw SyncError.http(code, (j["message"] as? String) ?? (j["error"] as? String) ?? "") }
        return j
    }

    /// Проверка связи и ключа
    static func ping() async throws { _ = try await send("/v1/ping") }

    /// Регистрирует ключ этого телефона на сервере (повторно — безвредно)
    static func register() async throws {
        ensureToken()
        _ = try await send("/v1/register", body: ["invite": invite])
        isRegistered = true
    }

    /// Подключение одной кнопкой: ключ, регистрация, первая отправка
    @MainActor
    static func connect(_ m: AppModel) async throws {
        try await register()
        try await ping()
        await sync(m, force: true)
    }

    /// Удаляет все свои данные с сервера и создаёт новый ключ (старый адрес коннектора перестаёт работать)
    static func deleteRemote() async throws {
        _ = try await send("/v1/delete", body: [:])
        regenerateToken()
        UserDefaults.standard.removeObject(forKey: lastKey)
        UserDefaults.standard.removeObject(forKey: statusKey)
    }

    // MARK: Синхронизация

    /// Отправляет сводку, дни, тренировки и подробности. Раз в 12 часов — вся история (90/180 дней), иначе последние дни.
    @MainActor
    static func sync(_ m: AppModel, force: Bool = false) async {
        guard isConfigured, isRegistered, force || auto else { return }
        if !force, let last = lastSync, Date().timeIntervalSince(last) < minInterval { return }
        let lastFull = UserDefaults.standard.object(forKey: lastFullKey) as? Date
        let full = force || lastFull == nil || Date().timeIntervalSince(lastFull!) > fullInterval
        guard let p = CloudPayload.build(m, full: full, sentStreams: sentStreams) else { return }
        // Если с прошлой отправки ничего не изменилось — не тратим сеть и батарею
        let fp = fingerprint(p)
        if !force, !full, let fp, fp == UserDefaults.standard.string(forKey: printKey) { return }
        do {
            var head: [String: Any] = p.meta
            head["profile"] = p.profile
            head["status"] = p.status
            head["days"] = p.days
            _ = try await send("/v1/ingest", body: head)
            for c in p.workouts.chunked(60) { _ = try await send("/v1/ingest", body: ["workouts": c]) }
            for c in p.streams.chunked(15) {
                _ = try await send("/v1/ingest", body: ["streams": c])
                markStreams(c.compactMap { $0["id"] as? String })
            }
            for c in p.details.chunked(2) { _ = try await send("/v1/ingest", body: ["details": c]) }
            if full { UserDefaults.standard.set(Date(), forKey: lastFullKey) }
            if let fp { UserDefaults.standard.set(fp, forKey: printKey) }
            setStatus(tr("Отправлено: дней \(p.days.count), тренировок \(p.workouts.count)", "Sent: \(p.days.count) days, \(p.workouts.count) workouts"), ok: true)
        } catch {
            if let e = error as? SyncError, case .http(401, _) = e { isRegistered = false }
            setStatus(tr("Ошибка: ", "Error: ") + error.localizedDescription, ok: false)
        }
        m.objectWillChange.send()
    }

    /// Подробная история: 5-минутные ряды, сон с гипнограммой и итоги резерва по дням за `weeks` недель.
    @MainActor
    static func backfill(_ m: AppModel, weeks: Int = 13, progress: @escaping (String) -> Void) async {
        guard isConfigured, isRegistered else { progress(tr("Сначала нажмите «Подключить»", "Tap Connect first")); return }
        let hs = HealthService.shared
        let cache = WorkoutCache()
        let today0 = Calendar.current.startOfDay(for: Date())
        var sent = 0
        do {
            try await ping()
            for w in 1...weeks {
                progress(tr("Неделя \(w) из \(weeks)…", "Week \(w) of \(weeks)…"))
                let end = Calendar.current.date(byAdding: .day, value: -7 * (w - 1), to: today0)!.addingTimeInterval(-1)
                let raw = try await hs.loadWeek(now: end, cache: cache, archive: true)
                let inp = AnalysisExport.Input.compute(raw: raw, profile: m.profile, norms: m.norms, endMinute: raw.minute(end) + 1)
                let (days, details) = CloudPayload.windowDays(inp, from: 1)
                _ = try await send("/v1/ingest", body: ["days": days])
                for c in details.chunked(2) { _ = try await send("/v1/ingest", body: ["details": c]) }
                sent += details.count
            }
            progress(tr("Готово: подробных дней \(sent)", "Done: \(sent) detailed days"))
            setStatus(tr("История отправлена (\(sent) дн.)", "History sent (\(sent) days)"), ok: true)
        } catch {
            progress(tr("Ошибка: ", "Error: ") + error.localizedDescription)
            setStatus(tr("Ошибка истории: ", "History error: ") + error.localizedDescription, ok: false)
        }
        m.objectWillChange.send()
    }

    private static let printKey = "cloudPayloadPrint"

    /// Отпечаток содержимого отправки (без меток времени отправки)
    private static func fingerprint(_ p: CloudPayload) -> String? {
        var st = p.status
        st["generated"] = nil
        let body: [String: Any] = ["profile": p.profile, "status": st, "days": p.days, "workouts": p.workouts,
                                   "streams": p.streams.count, "details": p.details]
        guard JSONSerialization.isValidJSONObject(body),
              let d = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    private static func setStatus(_ s: String, ok: Bool) {
        if ok { UserDefaults.standard.set(Date(), forKey: lastKey) }
        UserDefaults.standard.set(s, forKey: statusKey)
    }

    private static var sentStreams: Set<String> { Set(UserDefaults.standard.stringArray(forKey: streamsKey) ?? []) }
    private static func markStreams(_ ids: [String]) {
        var a = UserDefaults.standard.stringArray(forKey: streamsKey) ?? []
        a.append(contentsOf: ids.filter { !a.contains($0) })
        UserDefaults.standard.set(Array(a.suffix(600)), forKey: streamsKey)
    }

    /// JSONSerialization падает на NaN и бесконечности — заменяем их на null
    static func sanitize(_ v: Any) -> Any {
        switch v {
        case let d as Double: return d.isFinite ? d : NSNull()
        case let a as [Any]: return a.map(sanitize)
        case let o as [String: Any]: return o.mapValues(sanitize)
        default: return v
        }
    }
}

extension Array {
    func chunked(_ n: Int) -> [[Element]] {
        stride(from: 0, to: count, by: n).map { Array(self[$0..<Swift.min($0 + n, count)]) }
    }
}

// MARK: - Сборка данных

/// Данные для сервера (формат rezerv-sync-1, см. docs/cloud-sync.md)
struct CloudPayload {
    var meta: [String: Any]
    var profile: [String: Any]
    var status: [String: Any]
    var days: [[String: Any]]
    var workouts: [[String: Any]]
    var streams: [[String: Any]]
    var details: [[String: Any]]

    private static let isoF: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    static func iso(_ d: Date) -> String { isoF.string(from: d) }
    static func day(_ d: Date) -> String { AnalysisExport.dayKey(d) }
    static func r1(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? ($0 * 10).rounded() / 10 : nil } }
    static func r2(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? ($0 * 100).rounded() / 100 : nil } }

    @MainActor
    static func build(_ m: AppModel, full: Bool, sentStreams: Set<String>) -> CloudPayload? {
        guard let raw = m.raw else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let since = full ? "0000-00-00" : day(cal.date(byAdding: .day, value: -(CloudSync.recentDays - 1), to: today)!)
        let P = m.profile
        let report = m.report

        // ---- дни: история 90 дней + нагрузка 180 дней + подробности недели
        var dayMap: [String: [String: Any]] = [:]
        func set(_ date: String, _ k: String, _ v: Any?) {
            guard date >= since, let v else { return }
            dayMap[date, default: ["date": date]][k] = v
        }
        // та же история, что и в расчётах (с ночами недели из свежего расчёта сна): история могла загрузиться посреди ночи
        if let h = m.patchedHistory {
            for d in h.days {
                let key = day(d.date)
                set(key, "rhr", r1(d.rhr)); set(key, "hrv", r1(d.hrv)); set(key, "sleepMin", r1(d.sleepMin))
                set(key, "sleepOnsetMin", r1(d.sleepOnset)); set(key, "resp", r1(d.resp))
                set(key, "steps", d.steps.map { Int($0.rounded()) }); set(key, "distanceKm", r2(d.distance.map { $0 / 1000 }))
                set(key, "flights", d.flights.map { Int($0.rounded()) })
            }
        }
        if let report {
            for p in report.pmc {
                let key = day(p.date)
                set(key, "load", r1(p.load)); set(key, "ctl", r1(p.ctl)); set(key, "atl", r1(p.atl)); set(key, "tsb", r1(p.tsb))
            }
            var trimp: [String: Double] = [:]
            for w in report.workouts { trimp[day(w.w.start), default: 0] += w.trimp }
            for (k, v) in trimp { set(k, "trimp", r1(v)) }
            if let r = report.readiness { set(day(today), "readiness", r.score) }
        }
        var details: [[String: Any]] = []
        if let inp = AnalysisExport.input(m) {
            let (rows, det) = windowDays(inp, from: full ? 1 : 6)
            for r in rows { if let d = r["date"] as? String { for (k, v) in r where k != "date" { set(d, k, v) } } }
            details = det
        }
        // SpO2 по дням недели
        var spo2: [String: [Double]] = [:]
        for s in raw.spo2 { spo2[day(raw.date(s.t)), default: []].append(s.value) }
        for (k, v) in spo2 where !v.isEmpty { set(k, "spo2", r1(v.reduce(0, +) / Double(v.count))) }
        let days = dayMap.values.sorted { ($0["date"] as? String ?? "") < ($1["date"] as? String ?? "") }

        // ---- тренировки: нагрузка за 180 дней + подробный разбор недели
        var wMap: [String: [String: Any]] = [:]
        var effByDate: [Date: EfficiencyPoint] = [:]
        for e in report?.efficiency ?? [] { effByDate[e.date] = e }
        for x in report?.workouts ?? [] {
            let w = x.w
            guard day(w.start) >= since else { continue }
            var o: [String: Any] = [
                "id": w.id.uuidString, "start": iso(w.start), "sport": w.group.rawValue, "type": w.group.title,
                "durationMin": w.minutes, "trimp": r1(x.trimp) ?? 0, "hrTSS": r1(x.load) ?? 0,
                "zones3Min": x.zones3.map { r1($0) ?? 0 }, "zones3Legend": "easy < VT1, moderate VT1–LTHR, hard > LTHR",
            ]
            if x.avgHR > 0 { o["avgHR"] = x.avgHR }
            if w.distance > 0 { o["distanceKm"] = r2(w.distance / 1000) }
            if let k = w.kcal { o["kcal"] = Int(k.rounded()) }
            if let e = effByDate[w.start] { o["efficiency"] = r2(e.ef); o["decouplingPct"] = r1(e.decoupling) }
            wMap[o["id"] as! String] = o
        }
        var streams: [[String: Any]] = []
        for (w, a) in m.workouts {
            let id = w.id.uuidString
            var o = wMap[id] ?? ["id": id, "start": iso(w.startDate), "sport": sportGroup(w), "durationMin": a.dur]
            o["type"] = w.type
            o["maxHR"] = a.maxHR
            if a.avgHR > 0 { o["avgHR"] = a.avgHR }
            o["zones5Min"] = a.zones
            o["zones5Legend"] = "50/60/70/80/90% of max HR"
            o["trainingEffect"] = a.effect
            if a.kcal > 0 { o["kcal"] = Int(a.kcal.rounded()) }
            if a.dist > 0 { o["distanceKm"] = r2(a.dist / 1000) }
            if let p = a.pace { o["paceSecPerKm"] = Int(p.rounded()) }
            if let s = a.speedKmh { o["speedKmh"] = r1(s) }
            if a.cadence > 0 { o["cadence"] = a.cadence }
            if a.elev > 0 { o["elevGainM"] = a.elev }
            if let r = r1(w.recovery1) { o["recovery1minBpm"] = r }
            if !a.splits.isEmpty { o["splits"] = a.splits.map { ["km": $0.km, "sec": Int($0.sec.rounded()), "hr": $0.hr] as [String: Any] } }
            if let e = m.runs.first(where: { $0.id == w.id })?.estimate, let v = e.value {
                o["vo2maxEstimate"] = r1(v); o["vo2StableMinutes"] = e.valid
            }
            wMap[id] = o
            if !sentStreams.contains(id) && !a.stream.isEmpty {
                streams.append([
                    "id": id, "stepSec": 60,
                    "hr": a.stream.map { $0.hr.map { Int($0.rounded()) } as Any? ?? NSNull() },
                    "speedMps": a.stream.map { r2($0.speed) ?? 0 },
                    "cadence": a.stream.map { Int($0.cadence) },
                    "elevationM": a.stream.map { r1($0.ele) as Any? ?? NSNull() },
                ])
            }
        }
        // Пульс по минутам для старых тренировок (без скорости)
        let withStream = Set(streams.compactMap { $0["id"] as? String })
        for x in report?.workouts ?? [] where full {
            let id = x.w.id.uuidString
            guard !sentStreams.contains(id), !withStream.contains(id), x.w.hasHR else { continue }
            streams.append(["id": id, "stepSec": 60, "hr": x.w.hr.map { $0 > 0 ? $0 as Any : NSNull() }])
        }
        let workouts = wMap.values.sorted { ($0["start"] as? String ?? "") > ($1["start"] as? String ?? "") }

        // ---- профиль и сводка
        let profile: [String: Any] = [
            "age": P.age, "weightKg": r1(P.weight) ?? 0, "female": P.female,
            "restingHR": r1(P.restingHR) ?? 0, "maxHR": r1(P.maxHR) ?? 0, "thresholdHR": r1(P.thresholdHR) ?? 0,
            "hrvBaselineMs": r1(P.hrvBaseline) ?? 0,
            "manualOverrides": ["maxHR": m.overrideMaxHR > 0, "restingHR": m.overrideRestingHR > 0, "thresholdHR": m.overrideLTHR > 0],
        ]
        var status: [String: Any] = [
            "generated": iso(Date()),
            "dataUntil": iso(raw.date(m.endMinute)),
            "language": Lang.isEnglish ? "en" : "ru",
        ]
        if let l = m.currentLevel { status["reserveNow"] = r1(l) }
        if let report { status.merge(reportStatus(report), uniquingKeysWith: { $1 }) }
        var perf = (status["performance"] as? [String: Any]) ?? [:]
        perf["vo2max"] = [
            "ownEstimate30d": r1(m.currentVO2) as Any? ?? NSNull(),
            "appleLatest": raw.vo2Apple.last.map { ["date": iso(raw.date($0.t)), "value": r1($0.value) ?? 0] as [String: Any] } as Any? ?? NSNull(),
            "appleHistory": raw.vo2Apple.suffix(30).map { [iso(raw.date($0.t)), r1($0.value) ?? 0] as [Any] },
            "runs": m.runs.prefix(30).compactMap { r -> [String: Any]? in
                guard let v = r.estimate.value else { return nil }
                return ["date": iso(r.workout.startDate), "vo2": r1(v) ?? 0, "stableMin": r.estimate.valid, "km": r2(r.analysis.dist / 1000) ?? 0]
            },
            "method": "own HR–speed estimate (ACSM running cost), 30-day weighted; Apple Cardio Fitness shown separately",
        ] as [String: Any]
        status["performance"] = perf

        let meta: [String: Any] = [
            "schema": CloudSync.schema, "generated": iso(Date()), "timezone": TimeZone.current.identifier,
            "app": "Rezerv iOS", "full": full,
        ]
        return CloudPayload(meta: meta, profile: profile, status: status, days: days, workouts: workouts, streams: streams, details: details)
    }

    private static func sportGroup(_ w: WorkoutRecord) -> String { w.isRun ? "run" : w.isBike ? "ride" : "other" }

    /// Дни 8-дневного окна: краткие строки для таблицы days и полные подробности для details
    static func windowDays(_ inp: AnalysisExport.Input, from k0: Int) -> (days: [[String: Any]], details: [[String: Any]]) {
        guard let obj = AnalysisExport.build(inp, days: k0...7), let list = obj["days"] as? [[String: Any]] else { return ([], []) }
        var rows: [[String: Any]] = [], det: [[String: Any]] = []
        for d in list {
            guard let date = d["date"] as? String, d["reserve"] != nil || d["sleep"] != nil else { continue }
            var r: [String: Any] = ["date": date]
            if let res = d["reserve"] { r["reserve"] = res }
            if let st = d["avgStressAwakeRest"] { r["stressAvg"] = st }
            if let mins = d["minutesByState"] { r["minutesByState"] = mins }
            if let s = d["series5min"] as? [String: Any], let steps = s["steps"] as? [Int] { r["steps"] = steps.reduce(0, +) }
            if var s = d["sleep"] as? [String: Any] { s.removeValue(forKey: "hypnogram5min"); r["sleep"] = s }
            if d["restingHR"] != nil { r["rhrWindow"] = d["restingHR"] }
            rows.append(r)
            det.append(d)
        }
        return (rows, det)
    }

    static func reportStatus(_ r: TrainingReport) -> [String: Any] {
        func trend(_ t: MetricTrend) -> [String: Any] {
            var o: [String: Any] = ["higherIsBetter": t.higherIsBetter, "verdict": t.verdict]
            if let v = r1(t.latest) { o["latest"] = v }
            if let v = r1(t.avg7) { o["avg7"] = v }
            if let v = r1(t.avg30) { o["avg30"] = v }
            if let v = r1(t.baseline) { o["baseline60"] = v }
            if let v = r1(t.sd) { o["sd"] = v }
            return o
        }
        var s: [String: Any] = [:]
        if let rd = r.readiness {
            var o: [String: Any] = [
                "score": rd.score, "title": rd.title, "advice": rd.advice,
                "parts": rd.parts.map { ["name": $0.name, "score": r1($0.score) ?? 0, "weight": r2($0.weight) ?? 0, "note": $0.note] as [String: Any] },
                "method": "morning score (HRV night+7d, resting HR, sleep last/3 nights/7d debt, TSB/ACWR, breathing penalty) minus today's workouts: 30 pts per 100 hrTSS, decaying with tau 20 h",
            ]
            if let mo = rd.morning { o["morningScore"] = mo; o["todayPenalty"] = r1(rd.todayPenalty) ?? 0 }
            if let h = rd.recoveryHours { o["recoveryHours"] = r1(h) ?? 0 }
            s["readiness"] = o
        }
        let form = r.formState
        var load: [String: Any] = [
            "ctl": r1(r.ctl) ?? 0, "atl": r1(r.atl) ?? 0, "tsb": r1(r.tsb) ?? 0, "rampPerWeek": r1(r.ramp) ?? 0,
            "formTitle": form.title, "formNote": form.note,
            "acute7Avg": r1(r.acute7) ?? 0, "chronic28Avg": r1(r.chronic28) ?? 0, "strain7": r1(r.strain) ?? 0,
            "workoutsWithoutHR": r.noHRCount,
            "method": "hrTSS from Banister TRIMP (100 = 1 h at LTHR); CTL 42 d, ATL 7 d exponential; ACWR = 7 d / 28 d mean; Foster monotony",
        ]
        if let a = r2(r.acwr) { load["acwr"] = a }
        if let mo = r2(r.monotony) { load["monotony"] = mo }
        s["load"] = load
        s["intensity"] = [
            "minutes": r.intensity.minutes.map { r1($0) ?? 0 }, "fractions": r.intensity.fractions.map { r2($0) ?? 0 },
            "polarizationIndex": r2(r.intensity.pi) as Any? ?? NSNull(), "model": r.intensity.model, "advice": r.intensity.advice,
            "window": "last 28 days", "zones": "easy / moderate / hard",
        ] as [String: Any]
        s["weeks"] = r.weeks.map { ["start": day($0.start), "load": r1($0.load) ?? 0, "minutes": $0.minutes] as [String: Any] }
        s["sports"] = r.sports.map { ["sport": $0.group.rawValue, "load": r1($0.load) ?? 0, "minutes": $0.minutes, "count": $0.count] as [String: Any] }
        s["trends"] = ["hrv": trend(r.hrv), "rhr": trend(r.rhr), "sleepMin": trend(r.sleep), "resp": trend(r.resp)]
        s["alerts"] = r.anomalies.map { ["severity": ["info", "warn", "alert"][$0.severity.rawValue], "title": $0.title, "detail": $0.detail] as [String: Any] }
        var sleep: [String: Any] = ["debt7Min": r1(r.sleepDebt7) ?? 0]
        if let v = r1(r.onsetMean) { sleep["onsetMeanMinFrom18"] = v }
        if let v = r1(r.onsetSD) { sleep["onsetSDMin"] = v }
        s["sleepHabits"] = sleep
        var perf: [String: Any] = [
            "racePredictions": r.races.map { ["name": $0.name, "meters": $0.meters, "danielsMin": r1($0.daniels) as Any? ?? NSNull(), "riegelMin": r1($0.riegel) as Any? ?? NSNull()] as [String: Any] },
            "efficiency": r.efficiency.suffix(40).map { ["date": day($0.date), "metersPerBeat": r2($0.ef) ?? 0, "decouplingPct": r1($0.decoupling) as Any? ?? NSNull(), "km": r2($0.km) ?? 0] as [String: Any] },
        ]
        if let b = r.best {
            perf["bestEffort"] = ["date": day(b.date), "km": r2(b.meters / 1000) ?? 0, "minutes": r1(b.minutes) ?? 0, "vdot": r1(b.vdot) ?? 0]
        }
        s["performance"] = perf
        return s
    }
}
