import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.state {
        case .needsAccess:
            OnboardingView()
        case .idle, .loading:
            if model.result == nil {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(tr("Читаю данные из Здоровья…", "Reading Apple Health data…")).foregroundStyle(.secondary)
                }
                .task { if model.state == .idle { await model.refresh() } }
            } else { MainTabs() }
        case .failed(let msg):
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text(tr("Не удалось загрузить данные", "Could not load data")).font(.headline)
                Text(msg).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(tr("Повторить", "Retry")) { Task { await model.refresh() } }.buttonStyle(.borderedProminent)
            }
            .padding(32)
        case .ready:
            MainTabs()
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            NavigationStack { TodayView() }
                .tabItem { Label(tr("Сегодня", "Today"), systemImage: "gauge.with.needle") }
            NavigationStack { LoadView() }
                .tabItem { Label(tr("Нагрузка", "Load"), systemImage: "chart.xyaxis.line") }
            NavigationStack { WorkoutsView() }
                .tabItem { Label(tr("Тренировки", "Workouts"), systemImage: "figure.run") }
            NavigationStack { TrendsView() }
                .tabItem { Label(tr("Тренды", "Trends"), systemImage: "waveform.path.ecg") }
            NavigationStack { VO2View() }
                .tabItem { Label(tr("Прогресс", "Progress"), systemImage: "lungs.fill") }
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @State private var busy = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            LevelRing(level: 72, size: 180)
            Text(tr("Резерв", "Rezerv")).font(.largeTitle.bold())
            Text(tr("Готовность к тренировке, нагрузка, форма и запас энергии по данным Apple Watch и Здоровья: сон, пульс, HRV, тренировки, VO2max.", "Training readiness, load, fitness and energy reserve from Apple Watch and Health data: sleep, heart rate, HRV, workouts, VO2max."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                Label(tr("Данные читаются только на телефоне и никуда не отправляются", "Data is read only on the phone and never sent anywhere"), systemImage: "lock.fill")
                Label(tr("Приложение ничего не записывает в Здоровье", "The app writes nothing to Health"), systemImage: "eye")
                Label(tr("Обновляется в фоне, когда приходят новые данные с часов", "Updates in the background when new watch data arrives"), systemImage: "arrow.triangle.2.circlepath")
            }
            .font(.footnote)
            Spacer()
            Button {
                busy = true
                Task { await model.connect(); busy = false }
            } label: {
                HStack { if busy { ProgressView().tint(.white) }; Text(tr("Подключить Здоровье", "Connect Apple Health")) }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text(tr("На следующем экране включите все пункты чтения.", "On the next screen, turn on all read permissions.")).font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
    }
}

/// Кнопка настроек в навбаре каждого экрана
struct SettingsButton: View {
    @State private var show = false
    var body: some View {
        Button { show = true } label: { Image(systemName: "gearshape") }
            .sheet(isPresented: $show) { SettingsView().environmentObject(AppModel.shared) }
    }
}
