import SwiftUI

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

                AnalysisSyncSection()

                Section(tr("Синхронизация", "Sync")) {
                    Toggle(tr("Уведомлять при резерве ниже 25", "Notify when reserve drops below 25"), isOn: $model.lowAlert)
                    Button(tr("Обновить сейчас", "Refresh now")) { Task { await model.refresh() } }
                    if let t = model.lastSync { LabeledContent(tr("Последняя", "Last"), value: Fmt.time(t)) }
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
                    Text(tr("Все расчёты выполняются на телефоне. Приложение только читает данные Здоровья и никуда их не отправляет.", "All calculations run on the phone. The app only reads Apple Health data and does not send it anywhere."))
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
