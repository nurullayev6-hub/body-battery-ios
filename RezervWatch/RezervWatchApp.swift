import SwiftUI
import WatchKit
import WatchConnectivity
import WidgetKit

@main
struct RezervWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) var delegate
    @StateObject private var store = WatchStore.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchRoot().environmentObject(store)
                // пульс с часов читаем только пока приложение на экране
                .onChange(of: phase, initial: true) { _, p in
                    if p == .active { WatchHR.shared.start(); WatchStore.shared.recompute(); WatchLocation.shared.refreshIfNeeded() } else { WatchHR.shared.stop() }
                }
        }
    }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchStore.shared.activate()
        WatchStore.shared.recompute()
        WatchDelegate.scheduleRefresh()
    }

    /// Расчёт на часах примерно раз в 30 минут, даже без телефона
    static func scheduleRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(30 * 60), userInfo: nil) { _ in }
    }

    /// iOS будит приложение на часах, когда пришли новые данные с телефона
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let t = task as? WKWatchConnectivityRefreshBackgroundTask {
                WatchStore.shared.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { t.setTaskCompletedWithSnapshot(false) }
            } else if let t = task as? WKApplicationRefreshBackgroundTask {
                WatchDelegate.scheduleRefresh()
                WatchStore.shared.recompute {
                    t.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

/// Принимает цифры с телефона, хранит их для экранов и усложнений
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchStore()
    @Published var snap: WatchSnapshot? = WatchSnapshot.load()

    func activate() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        if s.delegate == nil { s.delegate = self }
        if s.activationState == .activated { apply(s.receivedApplicationContext) } else { s.activate() }
    }

    private func apply(_ dict: [String: Any]) {
        if let b = dict[WatchBasis.contextKey] as? Data, let basis = try? JSONDecoder().decode(WatchBasis.self, from: b),
           (WatchBasis.load()?.generated ?? .distantPast) <= basis.generated {
            basis.save()
        }
        // Цифры телефона показываем, пока часы не посчитали сами (или если они новее)
        if let data = dict[WatchSnapshot.contextKey] as? Data,
           let s = try? JSONDecoder().decode(WatchSnapshot.self, from: data),
           (WatchSnapshot.load()?.generated ?? .distantPast) < s.generated {
            s.save()
            DispatchQueue.main.async {
                if self.snap != s { self.snap = s }
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        recompute()
    }

    private var running = false

    /// Главный расчёт на часах: резерв, сон, готовность — по данным часов и базе с телефона
    func recompute(_ done: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            guard !self.running else { done?(); return }
            self.running = true
            Task.detached(priority: .utility) {
                let s = await WatchCore.run(basis: WatchBasis.load())
                s?.save()
                await MainActor.run {
                    self.running = false
                    if let s, self.snap != s {
                        let changed = self.snap?.reserve != s.reserve || self.snap?.readiness != s.readiness
                        self.snap = s
                        if changed { WidgetCenter.shared.reloadAllTimelines() }
                    }
                    done?()
                }
            }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        apply(session.receivedApplicationContext)
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        apply(userInfo)
    }
}

struct WatchRoot: View {
    @EnvironmentObject var store: WatchStore
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var page: WatchPage = .reserve

    var body: some View {
        if dimmed {
            AlwaysOnScreen(english: store.snap?.english ?? false)
        } else if let s = store.snap {
            NavigationStack {
                TabView(selection: $page) {
                    ReserveScreen(s: s).tag(WatchPage.reserve)
                    OverviewScreen(s: s).contentMargins(.horizontal, 10, for: .scrollContent).backToReserve().tag(WatchPage.overview)
                    ReadinessScreen(s: s).contentMargins(.horizontal, 10, for: .scrollContent).backToReserve().tag(WatchPage.readiness)
                    SleepScreen(s: s).contentMargins(.horizontal, 10, for: .scrollContent).backToReserve().tag(WatchPage.sleep)
                    HeartScreen(s: s).backToReserve().tag(WatchPage.heart)
                    StepsScreen(s: s).tag(WatchPage.steps)
                }
                .tabViewStyle(.verticalPage)
            }
            .environment(\.goTo) { p in withAnimation { page = p } }
            // нажатие на усложнение на циферблате всегда открывает экран Резерв
            .onOpenURL { _ in page = .reserve }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "iphone.and.arrow.forward").font(.title2).foregroundStyle(WPal.hi)
                Text("Откройте Резерв на iPhone").font(.headline).multilineTextAlignment(.center)
                Text("Часы получат цифры после первого обновления на телефоне.")
                    .font(.footnote).foregroundStyle(WPal.muted).multilineTextAlignment(.center)
            }
            .padding()
        }
    }
}

/// Тусклый экран (Always On), когда рука опущена: только время без секунд и дата, приглушённо
struct AlwaysOnScreen: View {
    var english: Bool

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            VStack(alignment: .leading, spacing: 2) {
                Text(dateText(ctx.date))
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(Color(white: 0.48))
                Text(timeText(ctx.date))
                    .font(.system(size: 64, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(Color(white: 0.66))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 6)
            .background(Color.black)
        }
    }

    private func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    private func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: english ? "en_US" : "ru_RU")
        f.dateFormat = "EE d MMM"
        return f.string(from: d).replacingOccurrences(of: ".", with: "").uppercased()
    }
}
