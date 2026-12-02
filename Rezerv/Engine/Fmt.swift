import Foundation

/// Форматы чисел и дат (общие для телефона и часов)
enum Fmt {
    static var loc: Locale { Locale(identifier: Lang.isEnglish ? "en_US" : "ru_RU") }

    static func time(_ d: Date) -> String { d.formatted(.dateTime.hour().minute().locale(loc)) }
    static func dayShort(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).locale(loc)) }
    static func dayLong(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(loc)) }
    static func dayNum(_ d: Date) -> String { d.formatted(.dateTime.day().locale(loc)) }
    static func date(_ d: Date) -> String { d.formatted(.dateTime.day().month().locale(loc)) }

    static func hm(_ minutes: Int) -> String {
        minutes >= 60 ? tr("\(minutes / 60) ч \(minutes % 60) мин", "\(minutes / 60) h \(minutes % 60) min") : tr("\(minutes) мин", "\(minutes) min")
    }
    static func pace(_ secPerKm: Double) -> String {
        let s = Int(secPerKm.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func clock(_ minutes: Double) -> String {
        let s = Int((minutes * 60).rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func one(_ v: Double) -> String { dec(String(format: "%.1f", v)) }
    static func two(_ v: Double) -> String { dec(String(format: "%.2f", v)) }
    static func dec(_ s: String) -> String { Lang.isEnglish ? s : s.replacingOccurrences(of: ".", with: ",") }
    /// 12 345 — целое с разделителем тысяч
    static func int(_ v: Double) -> String { Int(v.rounded()).formatted(.number.locale(loc)) }
    /// «9,2» — километры без единицы
    static func kmValue(_ meters: Double) -> String { meters >= 100_000 ? int(meters / 1000) : one(meters / 1000) }
    /// «9,2 км»
    static func km(_ meters: Double) -> String { kmValue(meters) + tr(" км", " km") }
    static func signed(_ v: Double) -> String { (v >= 0 ? "+" : "−") + String(Int(abs(v).rounded())) }
}
