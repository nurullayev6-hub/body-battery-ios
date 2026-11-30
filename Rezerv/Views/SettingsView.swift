import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var maxHR = ""
    @State private var restHR = ""
    @State private var lthr = ""

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Язык и оформление", "Language and appearance")) {
                    Picker(tr("Язык", "Language"), selection: $model.language) {
                        ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    Picker(tr("Тема", "Theme"), selection: $model.theme) {
                        ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    LabeledContent(tr("Возраст", "Age"), value: "\(model.profile.age)")
                    LabeledContent(tr("Вес", "Weight"), value: Fmt.one(model.profile.weight) + tr(" кг", " kg"))
                    LabeledContent(tr("Норма HRV (30 дней)", "HRV baseline (30 days)"), value: Fmt.one(model.profile.hrvBaseline) + tr(" мс", " ms"))
                    HStack {
                        Text(tr("Пульс покоя", "Resting HR"))
                        Spacer()
                        TextField("\(Int(model.autoProfile.restingHR))", text: $restHR)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 70)
                    }
                    HStack {
                        Text(tr("Макс. пульс", "Max HR"))
                        Spacer()
                        TextField("\(Int(model.autoProfile.maxHR))", text: $maxHR)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 70)
                    }
                    HStack {
                        Text(tr("Пульс на пороге (LTHR)", "Threshold HR (LTHR)"))
                        Spacer()
                        TextField("\(Int(model.autoProfile.thresholdHR))", text: $lthr)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 70)
                    }
                    Button(tr("Применить", "Apply")) {
                        model.overrideMaxHR = Double(maxHR) ?? 0
                        model.overrideRestingHR = Double(restHR) ?? 0
                        model.overrideLTHR = Double(lthr) ?? 0
                        model.applyOverrides()
                    }
                } header: {
                    Text(tr("Профиль", "Profile"))
                } footer: {
                    Text(tr("Значения берутся из Здоровья автоматически. Пустое поле — автоматическое значение. Если знаете свой максимальный пульс по тесту, впишите его: от него зависят зоны и VO2max. Пульс на пороге — средний пульс последних 20 минут 30-минутного забега в полную силу; по умолчанию 88% от максимального. От него зависит нагрузка (hrTSS).",
                            "Values come from Apple Health automatically. Leave a field empty for the automatic value. If you know your max HR from a test, enter it: zones and VO2max depend on it. Threshold HR is your average heart rate over the last 20 minutes of a 30-minute all-out run; by default it is 88% of max. Training load (hrTSS) depends on it."))
                }

                CloudSyncSection()

                AnalysisSyncSection()

                Section(tr("Синхронизация", "Sync")) {
                    Toggle(tr("Уведомлять при резерве ниже 25", "Notify when reserve drops below 25"), isOn: $model.lowAlert)
                    Button(tr("Обновить сейчас", "Refresh now")) { Task { await model.refresh() } }
                    if let t = model.lastSync { LabeledContent(tr("Последняя", "Last"), value: Fmt.time(t)) }
                }

                Section {
                    let r = model.raw
                    LabeledContent(tr("Пульс, замеров", "Heart rate slots"), value: "\(r?.heartRate.compactMap { $0 }.count ?? 0)")
                    LabeledContent(tr("HRV, замеров за 8 дней", "HRV readings, 8 days"), value: "\(r?.hrv.count ?? 0)")
                    LabeledContent(tr("HRV, дней за год", "HRV days, 1 year"), value: "\(model.history?.days.filter { $0.hrv != nil }.count ?? 0)")
                    LabeledContent(tr("HRV из Здоровья при обновлении", "HRV from Health, last refresh"), value: "\(HRVStore.shared.lastFresh)")
                    LabeledContent(tr("HRV сохранено на телефоне", "HRV saved on phone"), value: "\(HRVStore.shared.count)")
                    LabeledContent(tr("Ночей со сном", "Nights with sleep"), value: "\(r?.sleepWindows.compactMap { $0 }.count ?? 0)")
                    LabeledContent(tr("Пульс покоя, дней", "Resting HR days"), value: "\(r?.restingHR.compactMap { $0 }.count ?? 0)")
                    LabeledContent(tr("Тренировок за год", "Workouts, 1 year"), value: "\(model.history?.workouts.count ?? 0)")
                    LabeledContent(tr("VO2max Apple, замеров", "Apple VO2max readings"), value: "\(r?.vo2Apple.count ?? 0)")
                } header: {
                    Text(tr("Что пришло из Здоровья", "Data received from Health"))
                } footer: {
                    Text(tr("Если где-то 0, а в приложении «Здоровье» данные есть, откройте Здоровье → профиль → Приложения → Резерв и включите этот тип.",
                            "If something is 0 while the Health app has data, open Health → profile → Apps → Rezerv and turn that type on."))
                }

                Section(tr("Как считается резерв", "How the reserve works")) {
                    Text(tr("""
                    Уровень от 5 до 100 пересчитывается каждые 5 минут.
                    • Сон заряжает: глубокий 15 ед/ч, основной 10,5, REM 8,5. Скорость умножается на качество ночи (HRV и пульс во сне относительно вашей нормы) и замедляется у верхней границы.
                    • Спокойное бодрствование (стресс ≤ 25) заряжает 2,5 ед/ч.
                    • Любое бодрствование расходует 1,5 ед/ч, стресс добавляет 1–4 ед/ч.
                    • Стресс 0–100 считается по пульсу выше пульса покоя (75%) и HRV ниже нормы (25%).
                    • Движение и тренировки расходуют пропорционально нагрузке TRIMP (по Банистеру).
                    Это собственная приближённая модель, а не алгоритм Garmin.
                    """, """
                    The level from 5 to 100 is recalculated every 5 minutes.
                    • Sleep charges: deep 15 units/h, core 10.5, REM 8.5. The rate is multiplied by night quality (HRV and sleeping HR vs your baseline) and slows near the top.
                    • Calm wakefulness (stress ≤ 25) charges 2.5 units/h.
                    • Any wakefulness drains 1.5 units/h, stress adds 1–4 units/h.
                    • Stress 0–100 comes from heart rate above resting (75%) and HRV below baseline (25%).
                    • Movement and workouts drain in proportion to Banister TRIMP.
                    This is our own approximate model, not Garmin's algorithm.
                    """))
                    .font(.footnote)
                }

                Section {
                    Text(tr("Все расчёты выполняются на телефоне. Приложение только читает данные Здоровья и отправляет их лишь туда, куда вы сами настроили: на ваш сервер «Резерв Облако» или в ваш закрытый репозиторий GitHub.", "All calculations run on the phone. The app only reads Apple Health data and sends it only where you set it up yourself: your own Rezerv Cloud server or your private GitHub repository."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(tr("Настройки", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Готово", "Done")) { dismiss() } } }
            .onAppear {
                maxHR = model.overrideMaxHR > 0 ? "\(Int(model.overrideMaxHR))" : ""
                restHR = model.overrideRestingHR > 0 ? "\(Int(model.overrideRestingHR))" : ""
                lthr = model.overrideLTHR > 0 ? "\(Int(model.overrideLTHR))" : ""
            }
        }
    }
}

/// Отправка данных для анализа: закрытый репозиторий GitHub + ручной файл
struct AnalysisSyncSection: View {
    @EnvironmentObject var model: AppModel
    @State private var repo = GitHubSync.repo
    @State private var token = ""
    @State private var auto = GitHubSync.auto
    @State private var busy = false
    @State private var note = ""
    @State private var shareURL: URL?

    var body: some View {
        Section {
            TextField(tr("владелец/репозиторий", "owner/repository"), text: $repo)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(GitHubSync.token == nil ? tr("Токен GitHub", "GitHub token") : tr("Токен сохранён, ввести новый", "Token saved, enter a new one"), text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Toggle(tr("Отправлять автоматически", "Send automatically"), isOn: $auto)
                .onChange(of: auto) { _, v in GitHubSync.auto = v }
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
            Text(tr("Резерв сам отправляет сводку и 5-минутные данные за 7 дней в ваш закрытый репозиторий GitHub, откуда их читает Claude. Токен хранится в Связке ключей iPhone и уходит только на api.github.com. В открытый репозиторий отправка запрещена.",
                    "The app sends a summary and 5-minute data for 7 days to your private GitHub repository, where Claude reads it. The token is kept in the iPhone Keychain and is sent only to api.github.com. Sending to a public repository is blocked."))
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
