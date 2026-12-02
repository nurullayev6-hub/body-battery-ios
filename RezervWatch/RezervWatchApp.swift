import SwiftUI
import WatchKit
import WatchConnectivity
import WidgetKit

@main
struct RezervWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) var delegate
    @StateObject private var store = WatchStore.shared

    var body: some Scene {
        WindowGroup {
            WatchRoot().environmentObject(store)
        }
    }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchStore.shared.activate()
    }

    /// iOS будит приложение на часах, когда пришли новые данные с телефона
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let t = task as? WKWatchConnectivityRefreshBackgroundTask {
                WatchStore.shared.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { t.setTaskCompletedWithSnapshot(false) }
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
        guard let data = dict[WatchSnapshot.contextKey] as? Data,
              let s = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return }
        if let old = WatchSnapshot.load(), old.generated > s.generated { return }
        s.save()
        DispatchQueue.main.async {
            if self.snap != s { self.snap = s }
            WidgetCenter.shared.reloadAllTimelines()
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

    var body: some View {
        if let s = store.snap {
            TabView {
                ReserveScreen(s: s)
                OverviewScreen(s: s)
                ReadinessScreen(s: s)
                SleepScreen(s: s)
                HeartScreen(s: s)
            }
            .tabViewStyle(.verticalPage)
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
