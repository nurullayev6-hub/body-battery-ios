import Foundation

/// Восход и закат по координатам — считаем сами, без интернета
/// (упрощённый алгоритм NOAA / «Almanac for Computers», точность ±1–2 мин)
enum Sun {
    static let latKey = "sunLat"
    static let lonKey = "sunLon"

    /// Последние координаты часов (сохраняет приложение на часах)
    static var place: (lat: Double, lon: Double)? {
        let d = WatchSnapshot.sharedDefaults ?? .standard
        guard d.object(forKey: latKey) != nil, d.object(forKey: lonKey) != nil else { return nil }
        return (d.double(forKey: latKey), d.double(forKey: lonKey))
    }

    static func savePlace(lat: Double, lon: Double) {
        for d in [WatchSnapshot.sharedDefaults, UserDefaults.standard].compactMap({ $0 }) {
            d.set(lat, forKey: latKey)
            d.set(lon, forKey: lonKey)
        }
    }

    /// Восход и закат в день `day` (местное время); nil — полярный день или ночь
    static func times(on day: Date, lat: Double, lon: Double) -> (rise: Date?, set: Date?) {
        (event(day, lat, lon, rising: true), event(day, lat, lon, rising: false))
    }

    private static func event(_ day: Date, _ lat: Double, _ lon: Double, rising: Bool) -> Date? {
        let rad = Double.pi / 180
        let cal = Calendar.current
        guard let n = cal.ordinality(of: .day, in: .year, for: day) else { return nil }
        let lngHour = lon / 15
        let t = Double(n) + ((rising ? 6 : 18) - lngHour) / 24
        let m = 0.9856 * t - 3.289
        var l = m + 1.916 * sin(m * rad) + 0.020 * sin(2 * m * rad) + 282.634
        l = l.truncatingRemainder(dividingBy: 360); if l < 0 { l += 360 }
        var ra = atan(0.91764 * tan(l * rad)) / rad
        ra = ra.truncatingRemainder(dividingBy: 360); if ra < 0 { ra += 360 }
        ra += floor(l / 90) * 90 - floor(ra / 90) * 90
        ra /= 15
        let sinDec = 0.39782 * sin(l * rad)
        let cosDec = cos(asin(sinDec))
        let cosH = (cos(90.833 * rad) - sinDec * sin(lat * rad)) / (cosDec * cos(lat * rad))
        guard cosH >= -1, cosH <= 1 else { return nil }
        var h = rising ? 360 - acos(cosH) / rad : acos(cosH) / rad
        h /= 15
        let localT = h + ra - 0.06571 * t - 6.622
        var ut = (localT - lngHour).truncatingRemainder(dividingBy: 24); if ut < 0 { ut += 24 }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        var d = utc.startOfDay(for: noon).addingTimeInterval(ut * 3600)
        // сдвигаем на сутки, если UTC-день не совпал с местным
        let target = cal.startOfDay(for: day)
        if cal.startOfDay(for: d) < target { d.addTimeInterval(86400) }
        if cal.startOfDay(for: d) > target { d.addTimeInterval(-86400) }
        return d
    }
}
