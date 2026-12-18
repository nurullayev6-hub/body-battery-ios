import WidgetKit
import SwiftUI

struct RezervEntry: TimelineEntry {
    let date: Date
    let snap: WatchSnapshot?
}

struct RezervProvider: TimelineProvider {
    func placeholder(in context: Context) -> RezervEntry { RezervEntry(date: Date(), snap: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (RezervEntry) -> Void) {
        completion(RezervEntry(date: Date(), snap: WatchSnapshot.load() ?? .sample))
    }

    /// Новые цифры приходят с телефона (приложение на часах само просит обновить усложнения),
    /// а здесь — запасное обновление раз в 30 минут
    func getTimeline(in context: Context, completion: @escaping (Timeline<RezervEntry>) -> Void) {
        let now = Date(), snap = WatchSnapshot.load()
        var entries = [RezervEntry(date: now, snap: snap)]
        // в полночь меняются день недели, восход и закат
        if let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)),
           midnight.timeIntervalSince(now) < 30 * 60 {
            entries.append(RezervEntry(date: midnight.addingTimeInterval(5), snap: snap))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

// MARK: - Резерв

struct ReserveComplicationView: View {
    @Environment(\.widgetFamily) var family
    let entry: RezervEntry

    var body: some View {
        let s = entry.snap
        let v = s?.reserve ?? 0
        let col = s == nil ? WPal.muted : WPal.level(v)
        let num = s.map { "\($0.reserve)" } ?? "—"
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(v), in: 0...100) {
                Image(systemName: "bolt.fill")
            } currentValueLabel: {
                Text(num)
            }
            .gaugeStyle(.accessoryCircular)
            .tint(col)
        case .accessoryCorner:
            Text(num)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(col)
                .widgetLabel {
                    Gauge(value: Double(v), in: 0...100) {
                        Text("")
                    } currentValueLabel: {
                        Text("")
                    } minimumValueLabel: {
                        Text("0")
                    } maximumValueLabel: {
                        Text("100")
                    }
                    .tint(col)
                }
        case .accessoryRectangular:
            // большой блок для «Модульного дуо»: резерв, день недели, график дня
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill").foregroundStyle(col)
                        Text(s?.t("РЕЗЕРВ", "RESERVE") ?? "РЕЗЕРВ").foregroundStyle(WPal.muted)
                        Text("· " + WidgetFmt.weekday(entry.date, english: s?.english ?? false)).foregroundStyle(WPal.orange)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    HourBars(values: s?.hourly ?? [], done: s?.hoursDone ?? 0).frame(height: 16)
                    HStack(spacing: 6) {
                        Text("+\(s?.charged ?? 0)").foregroundStyle(WPal.hi)
                        Text("−\(s?.spent ?? 0)").foregroundStyle(WPal.lo)
                    }
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(num).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(col)
                        .minimumScaleFactor(0.7).lineLimit(1)
                    if let s { Text(s.levelTitle(v).uppercased()).font(.system(size: 9, weight: .semibold)).foregroundStyle(col) }
                }
            }
        default:
            let extra = s?.readiness.map { " · \($0)" } ?? ""
            Text("\(Image(systemName: "bolt.fill")) \(num)\(extra)")
        }
    }
}

struct ReserveComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RezervReserve", provider: RezervProvider()) { entry in
            ReserveComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "rezerv://reserve"))
        }
        .configurationDisplayName("Резерв")
        .description("Резерв энергии и график дня")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Готовность

struct ReadinessComplicationView: View {
    @Environment(\.widgetFamily) var family
    let entry: RezervEntry

    var body: some View {
        let s = entry.snap
        let r = s?.readiness ?? 0
        let num = s?.readiness.map { "\($0)" } ?? "—"
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(s?.t("ГОТОВНОСТЬ", "READINESS") ?? "ГОТОВНОСТЬ").font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Text(num).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(WPal.hi)
                }
                Text(s?.readinessAdvice ?? "").font(.system(size: 11)).lineLimit(2)
            }
        default:
            Gauge(value: Double(r), in: 0...100) {
                Image(systemName: "circle")
            } currentValueLabel: {
                Text(num)
            }
            .gaugeStyle(.accessoryCircular)
            .tint(WPal.hi)
        }
    }
}

struct ReadinessComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RezervReadiness", provider: RezervProvider()) { entry in
            ReadinessComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "rezerv://reserve"))
        }
        .configurationDisplayName("Готовность")
        .description("Готовность к нагрузке и подсказка")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - Значок: открывает Резерв

struct LauncherComplicationView: View {
    @Environment(\.widgetFamily) var family
    let entry: RezervEntry

    var body: some View {
        switch family {
        case .accessoryCorner:
            Image(systemName: "bolt.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(WPal.hi)
                .widgetLabel(entry.snap?.t("Резерв", "Reserve") ?? "Резерв")
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "bolt.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(WPal.hi)
            }
        }
    }
}

struct LauncherComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RezervLauncher", provider: RezervProvider()) { entry in
            LauncherComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Открыть Резерв")
        .description("Значок: нажмите, чтобы открыть Резерв")
        .supportedFamilies([.accessoryCorner, .accessoryCircular])
    }
}


// MARK: - Сводка: пульс, готовность, шаги, сон, восход и закат

enum WidgetFmt {
    static func weekday(_ d: Date, english: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: english ? "en_US" : "ru_RU")
        f.dateFormat = "EE d"
        return f.string(from: d).replacingOccurrences(of: ".", with: "").uppercased()
    }

    /// Пульс: свежий (до часа) или в покое
    static func heart(_ s: WatchSnapshot?, now: Date) -> Int? {
        if let hr = s?.hrNow, let at = s?.hrNowAt, now.timeIntervalSince(at) < 3600 { return hr }
        return s?.restingHR ?? s?.hrNow
    }
}

struct SummaryComplicationView: View {
    let entry: RezervEntry

    var body: some View {
        let s = entry.snap
        let sun = Sun.place.map { Sun.times(on: entry.date, lat: $0.lat, lon: $0.lon) }
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                cell("heart.fill", WPal.heart, WidgetFmt.heart(s, now: entry.date).map { "\($0)" }, .primary)
                cell("circle", WPal.hi, s?.readiness.map { "\($0)" }, WPal.hi)
            }
            HStack(spacing: 0) {
                cell("shoeprints.fill", WPal.steps, s?.steps.map { WFmt.int($0) }, .primary)
                cell("moon.fill", WPal.core, s?.sleepMinutes.map { WFmt.hm($0) }, WPal.core)
            }
            if let sun, sun.rise != nil || sun.set != nil {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up").foregroundStyle(WPal.mid)
                    Text(WFmt.time(sun.rise))
                    Image(systemName: "sun.max.fill").foregroundStyle(WPal.mid)
                    Text(WFmt.time(sun.set))
                    Image(systemName: "arrow.down").foregroundStyle(WPal.mid)
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func cell(_ icon: String, _ ic: Color, _ value: String?, _ vc: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(ic)
            Text(value ?? "—").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(vc)
                .minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SummaryComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RezervSummary", provider: RezervProvider()) { entry in
            SummaryComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "rezerv://reserve"))
        }
        .configurationDisplayName("Резерв: сводка")
        .description("Пульс, готовность, шаги, сон, восход и закат")
        .supportedFamilies([.accessoryRectangular])
    }
}

@main
struct RezervWidgetBundle: WidgetBundle {
    var body: some Widget {
        ReserveComplication()
        ReadinessComplication()
        SummaryComplication()
        LauncherComplication()
    }
}
