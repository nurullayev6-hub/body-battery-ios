import Foundation
import CoreLocation
import WidgetKit

/// Примерное место часов — только для восхода и заката на циферблате.
/// Точность ~3 км, запрос не чаще раза в 6 часов, только пока приложение открыто.
final class WatchLocation: NSObject, CLLocationManagerDelegate {
    static let shared = WatchLocation()
    private let manager = CLLocationManager()
    private let lastKey = "sunPlaceAt"

    func refreshIfNeeded() {
        let last = UserDefaults.standard.object(forKey: lastKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 6 * 3600 else { return }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: break
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways {
            m.requestLocation()
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        let old = Sun.place
        Sun.savePlace(lat: c.latitude, lon: c.longitude)
        UserDefaults.standard.set(Date(), forKey: lastKey)
        if old == nil || abs(old!.lat - c.latitude) > 0.05 || abs(old!.lon - c.longitude) > 0.05 {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
