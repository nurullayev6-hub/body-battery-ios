import SwiftUI
import UIKit

/// Настройки: сверху состояние и главное, всё подробное — на отдельных экранах
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var refreshing = false

    private var healthComplete: Bool {
        let r = model.raw
        return (r?.heartRate.compactMap { $0 }.count ?? 0) > 0
            && (model.history?.days.contains { $0.hrv != nil } ?? false)
            && (r?.sleepWindows.compactMap { $0 }.count ?? 0) > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                statusSection

                Section(tr("Основное", "General")) {
                    Picker(selection: $model.language) {
                        ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                    } label: { SettingsLabel(tr("Язык", "Language"), "globe", .blue) }
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "moon.fill", color: Color(.systemGray))
                        Picker(tr("Тема", "Theme"), selection: $model.theme) {
                            ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Toggle(isOn: $model.lowAlert) {
                        SettingsLabel(tr("Предупреждать о низком резерве", "Low reserve alert"), "bell.fill", .red)
                    }
                    if model.lowAlert {
                        Stepper(value: $model.lowAlertLevel, in: 10...60, step: 5) {
                            HStack {
                                Text(tr("Когда резерв ниже", "When reserve is below"))
                                Spacer()
                                Text("\(model.lowAlertLevel)").fontWeight(.semibold).monospacedDigit()
                            }
                        }
                        .padding(.leading, 41)
                    }
                }

                Section(tr("Мои данные", "My data")) {
                    NavigationLink { ProfileSettingsView() } label: {
                        row(tr("Профиль и пульс", "Profile and heart rate"), "person.fill", .orange,
                            value: tr("макс ", "max ") + "\(Int(model.profile.maxHR))")
                    }
                    NavigationLink { Form { CloudSyncSection() }.navigationTitle(tr("Резерв Облако", "Rezerv Cloud")) } label: {
                        row(tr("Резерв Облако", "Rezerv Cloud"), "icloud.fill", .blue,
                            value: CloudSync.isRegistered ? tr("Подключено", "Connected") : tr("Выключено", "Off"),
                            valueColor: CloudSync.isRegistered ? .green : .secondary)
                    }
                    NavigationLink { HealthDataView() } label: {
                        row(tr("Данные из Здоровья", "Health data"), "heart.fill", .pink,
                            value: healthComplete ? tr("всё есть", "complete") : tr("проверьте", "check"),
                            valueColor: healthComplete ? .secondary : .orange)
                    }
                }

                Section(tr("Справка", "About")) {
                    NavigationLink { HowReserveView() } label: {
                        SettingsLabel(tr("Как считается резерв", "How the reserve works"), "info", .teal)
                    }
                    NavigationLink { Form { AnalysisSyncSection() }.navigationTitle(tr("Дополнительно", "Advanced")) } label: {
                        SettingsLabel(tr("Дополнительно", "Advanced"), "ellipsis", .gray)
                    }
                }

                Section {
                } footer: {
                    Text(tr("Все расчёты выполняются на телефоне. Данные отправляются только туда, куда вы сами настроили.",
                            "All calculations run on the phone. Data goes only where you set it up yourself."))
                }
            }
            .navigationTitle(tr("Настройки", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Готово", "Done")) { dismiss() } } }
        }
    }

    private var statusSection: some View {
        let cloudOn = CloudSync.isRegistered
        let ok = model.lastSync != nil && (!cloudOn || CloudSync.lastSync != nil)
        var parts: [String] = []
        if let t = model.lastSync { parts.append(tr("Здоровье прочитано в ", "Health read at ") + Fmt.time(t)) }
        else { parts.append(tr("Данные ещё не загружены", "No data loaded yet")) }
        if cloudOn, let t = CloudSync.lastSync { parts.append(tr("в облако отправлено в ", "sent to the cloud at ") + Fmt.time(t)) }
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(ok ? Color.green : Color.orange).frame(width: 10, height: 10)
                    Text(ok ? tr("Всё работает", "All good") : tr("Нужно обновить", "Needs a refresh")).font(.headline)
                }
                Text(parts.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                Button {
                    refreshing = true
                    Task { await model.refresh(force: true); refreshing = false }
                } label: {
                    HStack(spacing: 6) {
                        if refreshing { ProgressView().controlSize(.small) }
                        Text(tr("Обновить сейчас", "Refresh now")).fontWeight(.semibold)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(refreshing)
            }
            .padding(.vertical, 4)
        }
    }

    private func row(_ title: String, _ symbol: String, _ color: Color, value: String, valueColor: Color = .secondary) -> some View {
        HStack {
            SettingsLabel(title, symbol, color)
            Spacer()
            Text(value).foregroundStyle(valueColor)
        }
    }
}

/// Цветной квадратик со значком, как в Настройках iPhone
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct SettingsLabel: View {
    let title: String
    let symbol: String
    let color: Color
    init(_ title: String, _ symbol: String, _ color: Color) { self.title = title; self.symbol = symbol; self.color = color }
    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            Text(title)
        }
    }
}

/// Профиль и пульс: значения из Здоровья + ручные поправки
struct ProfileSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var maxHR = ""
    @State private var restHR = ""
    @State private var lthr = ""
    @State private var applied = false
    @State private var zonesManual = HRZoneSettings.manual
    @State private var zb = HRZoneSettings.bounds.map(String.init) + Array(repeating: "", count: max(0, 4 - HRZoneSettings.bounds.count))

    var body: some View {
        Form {
            Section(tr("Из Здоровья", "From Apple Health")) {
                LabeledContent(tr("Возраст", "Age"), value: "\(model.profile.age)")
                LabeledContent(tr("Вес", "Weight"), value: Fmt.one(model.profile.weight) + tr(" кг", " kg"))
                LabeledContent(tr("Норма HRV (30 дней)", "HRV baseline (30 days)"), value: Fmt.one(model.profile.hrvBaseline) + tr(" мс", " ms"))
            }
            Section {
                field(tr("Пульс покоя", "Resting HR"), auto: model.autoProfile.restingHR, text: $restHR)
                field(tr("Макс. пульс", "Max HR"), auto: model.autoProfile.maxHR, text: $maxHR)
                field(tr("Пульс на пороге", "Threshold HR"), auto: model.autoProfile.thresholdHR, text: $lthr)
                Button(applied ? tr("Применено", "Applied") : tr("Применить", "Apply")) {
                    model.overrideMaxHR = Double(maxHR) ?? 0
                    model.overrideRestingHR = Double(restHR) ?? 0
                    model.overrideLTHR = Double(lthr) ?? 0
                    model.applyOverrides()
                    applied = true
                }
            } header: {
                Text(tr("Пульс", "Heart rate"))
            } footer: {
                Text(tr("Оставьте поле пустым, и значение посчитается само. Если знаете макс. пульс по тесту, впишите его: от него зависят зоны и VO2max. Пульс на пороге — средний пульс последних 20 минут 30-минутного забега в полную силу; по умолчанию 88% от максимального.",
                        "Leave a field empty for the automatic value. If you know your max HR from a test, enter it: zones and VO2max depend on it. Threshold HR is your average over the last 20 minutes of a 30-minute all-out run; by default it is 88% of max."))
            }
            Section {
                Picker(tr("Зоны", "Zones"), selection: $zonesManual) {
                    Text(tr("Авто", "Auto")).tag(false)
                    Text(tr("Свои", "Custom")).tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: zonesManual) { _, v in HRZoneSettings.manual = v; applyZones() }
                if zonesManual {
                    ForEach(0..<4, id: \.self) { i in
                        HStack {
                            Text(tr("Зона \(i + 2) от", "Zone \(i + 2) from"))
                            Spacer()
                            TextField(tr("уд/мин", "bpm"), text: $zb[i])
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90)
                        }
                    }
                    Button(tr("Сохранить зоны", "Save zones")) { applyZones() }
                }
                ForEach(0..<5, id: \.self) { i in
                    LabeledContent("Z\(i + 1) · \(hrZones[i].note)", value: HRZoneSettings.range(i, maxHR: model.profile.maxHR, rest: model.profile.restingHR) + tr(" уд/мин", " bpm"))
                        .font(.footnote)
                }
            } header: {
                Text(tr("Пульсовые зоны", "Heart rate zones"))
            } footer: {
                Text(tr("«Авто» считает зоны как Apple Watch: по резерву пульса от пульса покоя \(Int(model.profile.restingHR)) до макс. \(Int(model.profile.maxHR)). Границы зон 2–5 — 60/70/80/90% резерва. Сами зоны Apple другие приложения прочитать не могут, поэтому числа могут отличаться на 1–3 удара, если у Apple другой пульс покоя или макс. Чтобы было точно как в часах, выберите «Свои» и перепишите нижние границы зон 2–5: приложение Watch на iPhone → Тренировка → Пульсовые зоны.",
                        "Auto works like Apple Watch: heart rate reserve from resting HR \(Int(model.profile.restingHR)) to max \(Int(model.profile.maxHR)). Zones 2–5 start at 60/70/80/90% of the reserve. Other apps can't read Apple's own zones, so values may differ by 1–3 bpm if Apple uses a different resting or max HR. To match exactly, choose Custom and copy the lower bounds of zones 2–5: Watch app on iPhone → Workout → Heart Rate Zones."))
            }
        }
        .navigationTitle(tr("Профиль и пульс", "Profile and heart rate"))
        .onAppear {
            maxHR = model.overrideMaxHR > 0 ? "\(Int(model.overrideMaxHR))" : ""
            restHR = model.overrideRestingHR > 0 ? "\(Int(model.overrideRestingHR))" : ""
            lthr = model.overrideLTHR > 0 ? "\(Int(model.overrideLTHR))" : ""
        }
    }

    private func applyZones() {
        let v = zb.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if v.count == 4 { HRZoneSettings.bounds = v }
        model.applyOverrides()
    }

    private func field(_ title: String, auto: Double, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(tr("авто ", "auto ") + "\(Int(auto))", text: text)
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90)
                .onChange(of: text.wrappedValue) { _, _ in applied = false }
        }
    }
}

/// Что пришло из Здоровья — для проверки, если что-то не так
struct HealthDataView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let r = model.raw
        Form {
            Section {
                LabeledContent(tr("Пульс, замеров", "Heart rate slots"), value: "\(r?.heartRate.compactMap { $0 }.count ?? 0)")
                LabeledContent(tr("Пульс покоя, дней", "Resting HR days"), value: "\(r?.restingHR.compactMap { $0 }.count ?? 0)")
                LabeledContent(tr("Ночей со сном", "Nights with sleep"), value: "\(r?.sleepWindows.compactMap { $0 }.count ?? 0)")
                LabeledContent(tr("Тренировок за год", "Workouts, 1 year"), value: "\(model.history?.workouts.count ?? 0)")
                LabeledContent(tr("VO2max Apple, замеров", "Apple VO2max readings"), value: "\(r?.vo2Apple.count ?? 0)")
            } footer: {
                Text(tr("Если где-то 0, а в приложении «Здоровье» данные есть, откройте Здоровье → профиль → Приложения → Резерв и включите этот тип.",
                        "If something is 0 while the Health app has data, open Health → profile → Apps → Rezerv and turn that type on."))
            }
            Section("HRV") {
                LabeledContent(tr("Замеров за 8 дней", "Readings, 8 days"), value: "\(r?.hrv.count ?? 0)")
                LabeledContent(tr("Дней за год", "Days, 1 year"), value: "\(model.history?.days.filter { $0.hrv != nil }.count ?? 0)")
                LabeledContent(tr("Из Здоровья при обновлении", "From Health, last refresh"), value: "\(HRVStore.shared.lastFresh)")
                LabeledContent(tr("Сохранено на телефоне", "Saved on phone"), value: "\(HRVStore.shared.count)")
            }
            if let t = model.lastSync {
                Section { LabeledContent(tr("Последнее обновление", "Last refresh"), value: Fmt.time(t)) }
            }
        }
        .navigationTitle(tr("Данные из Здоровья", "Health data"))
    }
}

struct HowReserveView: View {
    var body: some View {
        Form {
            Section {
                Text(tr("""
                Уровень от 5 до 100 пересчитывается каждые 5 минут.

                • Сон заряжает: быстрее всего глубокий, затем основной и REM. Скорость зависит от качества ночи: HRV и пульс во сне сравниваются с вашими обычными ночами. Чем полнее запас, тем медленнее заряд.
                • Недосып за неделю снижает потолок, до 12 пунктов.
                • Днём запас только расходуется: спокойно около 1 ед/ч, при стрессе 1,7–5 ед/ч.
                • Стресс 0–100 считается по пульсу выше пульса покоя (75%) и HRV ниже нормы (25%). Если вы ходите, повышенный пульс стрессом не считается.
                • Ходьба и тренировки расходуют по пульсу, пропорционально нагрузке TRIMP (по Банистеру). Если пульс не записан, расход оценивается по длительности и шагам.

                Это собственная приближённая модель, а не алгоритм Garmin.
                """, """
                The level from 5 to 100 is recalculated every 5 minutes.

                • Sleep charges: deep fastest, then core and REM. The rate depends on night quality: HRV and sleeping HR are compared with your usual nights. The fuller the reserve, the slower it charges.
                • Weekly sleep debt lowers the ceiling by up to 12 points.
                • During the day the reserve only drains: about 1 unit/h when calm, 1.7–5 units/h under stress.
                • Stress 0–100 comes from heart rate above resting (75%) and HRV below baseline (25%). A raised heart rate while walking does not count as stress.
                • Walking and workouts drain by heart rate, in proportion to Banister TRIMP. Without heart rate the drain is estimated from duration and steps.

                This is our own approximate model, not Garmin's algorithm.
                """))
                .font(.subheadline)
            }
        }
        .navigationTitle(tr("Как считается резерв", "How the reserve works"))
    }
}

/// Отправка данных для анализа: закрытый репозиторий GitHub + ручной файл
struct AnalysisSyncSection: View {
    @EnvironmentObject var model: AppModel
    @State private var repo = GitHubSync.repo
    @State private var token = ""
    @State private var busy = false
    @State private var note = ""
    @State private var shareURL: URL?

    var body: some View {
        Section {
            TextField(tr("владелец/репозиторий", "owner/repository"), text: $repo)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(GitHubSync.token == nil ? tr("Токен GitHub", "GitHub token") : tr("Токен сохранён, ввести новый", "Token saved, enter a new one"), text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(tr("Сохранить и отправить сейчас", "Save and send now")) {
                GitHubSync.repo = repo
                if !token.isEmpty { GitHubSync.setToken(token); token = "" }
                run { await GitHubSync.sync(model, force: true); note = GitHubSync.status }
            }
            .disabled(busy || repo.isEmpty)
            Button(tr("Отправить историю за 90 дней", "Send 90-day history")) {
                run { await GitHubSync.backfill(model) { note = $0 } }
            }
            .disabled(busy || !GitHubSync.isConfigured)
            if busy { HStack { ProgressView(); Text(note.isEmpty ? tr("Отправляю…", "Sending…") : note).font(.footnote) } }
            else if !note.isEmpty || !GitHubSync.status.isEmpty {
                Text(note.isEmpty ? GitHubSync.status : note).font(.footnote).foregroundStyle(.secondary)
            }
            if let t = GitHubSync.lastSync { LabeledContent(tr("Последняя отправка", "Last sent"), value: Fmt.time(t)) }
            if let url = shareURL {
                ShareLink(item: url) { Label(tr("Поделиться файлом за 7 дней", "Share 7-day file"), systemImage: "square.and.arrow.up") }
            } else {
                Button { shareURL = AnalysisExport.fileURL(model) } label: {
                    Label(tr("Подготовить файл за 7 дней", "Prepare 7-day file"), systemImage: "doc.badge.arrow.up")
                }
            }
        } header: {
            Text(tr("Данные для анализа", "Data for analysis"))
        } footer: {
            Text(tr("По кнопке Резерв отправляет сводку и 5-минутные данные за 7 дней в ваш закрытый репозиторий GitHub. Сам, в фоне, он больше не отправляет: для Claude теперь есть «Резерв Облако». Токен хранится в Связке ключей iPhone и уходит только на api.github.com. В открытый репозиторий отправка запрещена.",
                    "On tap, the app sends a summary and 5-minute data for 7 days to your private GitHub repository. It no longer sends in the background: Claude now uses Rezerv Cloud. The token is kept in the iPhone Keychain and is sent only to api.github.com. Sending to a public repository is blocked."))
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true; note = ""
        Task { await work(); busy = false }
    }
}

/// «Резерв Облако»: общий сервер, у каждого человека свой ключ; Claude читает данные через коннектор
struct CloudSyncSection: View {
    @EnvironmentObject var model: AppModel
    @State private var url = CloudSync.serverURL
    @State private var invite = CloudSync.invite
    @State private var auto = CloudSync.auto
    @State private var registered = CloudSync.isRegistered
    @State private var busy = false
    @State private var note = ""
    @State private var copied = ""
    @State private var confirmDelete = false

    private var bundled: Bool { CloudSync.bundled != nil }

    var body: some View {
        Section {
            if !bundled {
                TextField(tr("Адрес сервера https://…workers.dev", "Server address https://…workers.dev"), text: $url)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField(tr("Код приглашения", "Invite code"), text: $invite)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button(registered ? tr("Отправить сейчас", "Send now") : tr("Подключить", "Connect")) {
                if !bundled { CloudSync.serverURL = url; url = CloudSync.serverURL; CloudSync.invite = invite }
                run {
                    do { try await CloudSync.connect(model); note = CloudSync.status }
                    catch { note = tr("Ошибка: ", "Error: ") + error.localizedDescription }
                    registered = CloudSync.isRegistered
                }
            }
            .disabled(busy || CloudSync.serverURL.isEmpty && url.isEmpty)
            if registered {
                Button {
                    if let c = CloudSync.connectorURL { copy(c, tr("Адрес скопирован. Вставьте его в Claude: Настройки → Коннекторы → Добавить свой коннектор", "Copied. Paste it in Claude: Settings → Connectors → Add custom connector")) }
                } label: {
                    Label(tr("Копировать адрес для Claude", "Copy address for Claude"), systemImage: "link")
                }
                Toggle(tr("Отправлять автоматически", "Send automatically"), isOn: $auto)
                    .onChange(of: auto) { _, v in CloudSync.auto = v }
                Button(tr("Отправить подробную историю за 90 дней", "Send detailed 90-day history")) {
                    run { await CloudSync.backfill(model) { note = $0 } }
                }
                .disabled(busy)
            }
            if busy { HStack { ProgressView(); Text(note.isEmpty ? tr("Отправляю…", "Sending…") : note).font(.footnote) } }
            else if !copied.isEmpty { Text(copied).font(.footnote).foregroundStyle(.secondary) }
            else if !note.isEmpty || !CloudSync.status.isEmpty {
                Text(note.isEmpty ? CloudSync.status : note).font(.footnote).foregroundStyle(.secondary)
            }
            if registered, let t = CloudSync.lastSync { LabeledContent(tr("Последняя отправка", "Last sent"), value: Fmt.time(t)) }
            if registered {
                Button(tr("Удалить мои данные из облака", "Delete my data from the cloud"), role: .destructive) { confirmDelete = true }
                    .confirmationDialog(tr("Все ваши данные будут удалены с сервера, а адрес для Claude перестанет работать. Данные в Здоровье не пострадают.", "All your data will be deleted from the server and the Claude address will stop working. Apple Health data is not affected."),
                                        isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button(tr("Удалить", "Delete"), role: .destructive) {
                            run {
                                do { try await CloudSync.deleteRemote(); note = tr("Данные удалены", "Data deleted") }
                                catch { note = tr("Ошибка: ", "Error: ") + error.localizedDescription }
                                registered = CloudSync.isRegistered
                            }
                        }
                    }
            }
        } header: {
            Text(tr("Резерв Облако (для Claude)", "Rezerv Cloud (for Claude)"))
        } footer: {
            Text(tr("Резерв отправляет готовность, сон, HRV, пульс, нагрузку CTL/ATL/TSB, тренировки и 5-минутные данные на сервер Резерв Облако. У каждого человека свой ключ, созданный на его телефоне: другие пользователи сервера ваши данные не видят. Claude читает их через ваш личный адрес коннектора — не показывайте его никому.",
                    "The app sends readiness, sleep, HRV, heart rate, CTL/ATL/TSB load, workouts and 5-minute data to the Rezerv Cloud server. Everyone has their own key created on their phone, so other users of the server cannot see your data. Claude reads it through your personal connector address. Keep it private."))
        }
    }

    private func copy(_ s: String, _ msg: String) {
        UIPasteboard.general.string = s
        copied = msg
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); copied = "" }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true; note = ""; copied = ""
        Task { await work(); busy = false }
    }
}
