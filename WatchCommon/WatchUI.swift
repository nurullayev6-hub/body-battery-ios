import SwiftUI

/// Цвета Резерва на часах (как в телефоне: пульс красный, темп голубой, без фиолетового)
enum WPal {
    static let hi = Color(red: 0.20, green: 0.70, blue: 0.55)
    static let mid = Color(red: 0.98, green: 0.78, blue: 0.35)
    static let lo = Color(red: 0.90, green: 0.25, blue: 0.30)
    static let orange = Color(red: 0.96, green: 0.56, blue: 0.25)
    static let heart = Color(red: 0.90, green: 0.25, blue: 0.30)
    static let pace = Color(red: 0.55, green: 0.72, blue: 0.98)
    static let steps = Color(red: 0.35, green: 0.78, blue: 0.98)
    static let deep = Color(red: 0.22, green: 0.24, blue: 0.66)
    static let core = Color(red: 0.42, green: 0.50, blue: 0.93)
    static let rem = Color(red: 0.55, green: 0.72, blue: 0.98)
    static let awake = Color(red: 0.96, green: 0.62, blue: 0.35)
    static let muted = Color(white: 0.56)
    static let faint = Color(white: 0.36)
    static let card = Color(white: 0.08)

    static func level(_ v: Int) -> Color {
        switch WatchSnapshot.band(v) {
        case 2: return hi
        case 1: return mid
        default: return lo
        }
    }

    static func stage(_ s: String) -> Color {
        switch s {
        case "deep": return deep
        case "core": return core
        case "rem": return rem
        default: return awake
        }
    }
}

/// Столбики по часам: зелёные вверх — резерв заряжался, красные вниз — тратился
struct HourBars: View {
    var values: [Double]
    var done: Int

    var body: some View {
        Canvas { ctx, size in
            let w = size.width / 24, mid = size.height / 2
            ctx.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)), with: .color(.white.opacity(0.25)))
            for (i, v) in values.enumerated() where i < done {
                let h = max(1, min(mid, CGFloat(abs(v)) * size.height / 30))
                let r = CGRect(x: CGFloat(i) * w + 0.5, y: v >= 0 ? mid - h : mid, width: max(1, w - 1.5), height: h)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(v >= 0 ? WPal.hi : WPal.lo))
            }
        }
    }
}

enum WFmt {
    static func time(_ d: Date?) -> String {
        guard let d else { return "—" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func hm(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }
    /// 12 345 — с пробелом между тысячами
    static func int(_ v: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = "\u{2009}"
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
}
