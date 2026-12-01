import SwiftUI

enum Palette {
    static let accent = Color(red: 0.13, green: 0.55, blue: 0.47)
    static let sleep = Color(red: 0.36, green: 0.38, blue: 0.85)
    static let deep = Color(red: 0.22, green: 0.24, blue: 0.66)
    static let core = Color(red: 0.42, green: 0.50, blue: 0.93)
    static let rem = Color(red: 0.55, green: 0.72, blue: 0.98)
    static let awake = Color(red: 0.96, green: 0.62, blue: 0.35)
    static let rest = Color(red: 0.20, green: 0.70, blue: 0.55)
    static let low = Color(red: 0.98, green: 0.78, blue: 0.35)
    static let med = Color(red: 0.96, green: 0.56, blue: 0.25)
    static let high = Color(red: 0.88, green: 0.30, blue: 0.25)
    static let activity = Color(red: 0.93, green: 0.35, blue: 0.52)
    static let nodata = Color.gray.opacity(0.35)
    static let heart = Color(red: 0.90, green: 0.25, blue: 0.30)
    static let pace = Color(red: 0.20, green: 0.62, blue: 0.95)
    static let steps = Color(red: 0.96, green: 0.42, blue: 0.20)

    static func level(_ v: Double) -> Color {
        v >= 76 ? Color(red: 0.13, green: 0.60, blue: 0.45)
        : v >= 51 ? Color(red: 0.36, green: 0.70, blue: 0.40)
        : v >= 26 ? Color(red: 0.95, green: 0.65, blue: 0.25)
        : Color(red: 0.88, green: 0.32, blue: 0.27)
    }

    static func kind(_ k: ActivityKind) -> Color {
        switch k {
        case .nodata: return nodata
        case .sleep: return sleep
        case .activity: return activity
        case .rest: return rest
        case .low: return low
        case .med: return med
        case .high: return high
        }
    }

    static func stage(_ s: SleepStage) -> Color {
        switch s { case .deep: return deep; case .core: return core; case .rem: return rem; case .awake: return awake }
    }

    static let zones: [Color] = [
        Color(red: 0.55, green: 0.70, blue: 0.85), Color(red: 0.30, green: 0.70, blue: 0.50),
        Color(red: 0.95, green: 0.75, blue: 0.30), Color(red: 0.95, green: 0.50, blue: 0.25), Color(red: 0.88, green: 0.28, blue: 0.28),
    ]
}

func levelWord(_ v: Double) -> String {
    v >= 76 ? tr("Высокий запас", "High reserve") : v >= 51 ? tr("Хороший запас", "Good reserve")
        : v >= 26 ? tr("Умеренный запас", "Moderate reserve") : tr("Низкий запас", "Low reserve")
}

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

struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

struct Stat: View {
    var label: String
    var value: String
    var unit: String = ""
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.title3.weight(.semibold)).foregroundStyle(color).monospacedDigit()
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Кольцо уровня резерва
struct LevelRing: View {
    var level: Double
    var size: CGFloat = 200

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: size * 0.09)
            Circle()
                .trim(from: 0, to: max(0.01, level / 100))
                .stroke(AngularGradient(colors: [Palette.level(level).opacity(0.6), Palette.level(level)], center: .center),
                        style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int(level.rounded()))")
                    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(levelWord(level)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeInOut, value: level)
    }
}

/// Выбор дня недели (1…7): мини-столбик диапазона резерва за день, день недели и число
struct DayStripBottom: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Тонкая строка сверху с выбранной датой, когда лента дней уехала за экран
struct DayMiniHeader: ViewModifier {
    @EnvironmentObject var model: AppModel
    var extra: String?
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: "dayscroll")
            .onPreferenceChange(DayStripBottom.self) { y in
                let c = y < 0
                if c != shown { withAnimation(.easeInOut(duration: 0.2)) { shown = c } }
            }
            .overlay(alignment: .top) {
                if shown {
                    Text(label)
                        .font(.caption.weight(.medium)).monospacedDigit().lineLimit(1)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(.bar)
                        .overlay(alignment: .bottom) { Divider() }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
    }

    private var label: String {
        let k = model.selectedDay
        let d = model.dayDate(k)
        let date = (k == 7 ? tr("Сегодня", "Today") : Fmt.dayShort(d)) + ", " + d.formatted(.dateTime.day().month(.abbreviated).locale(Fmt.loc))
        guard let extra, !extra.isEmpty else { return date }
        return date + " · " + extra
    }
}

extension View {
    func dayMiniHeader(_ extra: String?) -> some View { modifier(DayMiniHeader(extra: extra)) }
}

struct DayStrip: View {
    @EnvironmentObject var model: AppModel
    /// Компактная лента: только день недели и число, для экранов Сон/Пульс/HRV/Готовность
    var compact = false

    var body: some View {
        Group { if compact { compactBody } else { fullBody } }
            .background(GeometryReader { g in
                Color.clear.preference(key: DayStripBottom.self, value: g.frame(in: .named("dayscroll")).maxY)
            })
    }

    private var compactBody: some View {
        HStack(spacing: 2) {
            ForEach(1...7, id: \.self) { k in
                let d = model.dayDate(k)
                let sel = model.selectedDay == k
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { model.selectedDay = k }
                } label: {
                    VStack(spacing: 1) {
                        Text(k == 7 ? tr("Сег", "Tod") : Fmt.dayShort(d)).font(.system(size: 10))
                            .foregroundStyle(sel ? Color.white.opacity(0.9) : .secondary)
                        Text(Fmt.dayNum(d)).font(.footnote.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(sel ? Color.white : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sel ? Palette.accent : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var fullBody: some View {
        HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { k in
                let d = model.dayDate(k)
                let sel = model.selectedDay == k
                let sum = model.summary(day: k)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { model.selectedDay = k }
                } label: {
                    VStack(spacing: 3) {
                        GeometryReader { g in
                            ZStack(alignment: .bottom) {
                                Capsule().fill(Color.primary.opacity(0.07))
                                if let s = sum {
                                    Capsule().fill(Palette.level((s.high + s.low) / 2))
                                        .frame(height: max(6, g.size.height * CGFloat(max(0, s.high - s.low)) / 100))
                                        .offset(y: -g.size.height * CGFloat(max(0, s.low)) / 100)
                                }
                            }
                        }
                        .frame(width: 10, height: 60)
                        .padding(.bottom, 4)
                        Text(k == 7 ? tr("Сег", "Tod") : Fmt.dayShort(d)).font(.caption2)
                            .foregroundStyle(sel ? Palette.accent : .secondary)
                        Text(Fmt.dayNum(d)).font(.subheadline.weight(.semibold))
                            .foregroundStyle(sel ? Palette.accent : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(sel ? Palette.accent.opacity(0.14) : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}
