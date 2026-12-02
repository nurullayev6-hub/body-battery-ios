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
        let e = RezervEntry(date: Date(), snap: WatchSnapshot.load())
        completion(Timeline(entries: [e], policy: .after(Date().addingTimeInterval(30 * 60))))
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
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Image(systemName: "bolt.fill").foregroundStyle(col)
                    Text(s?.t("РЕЗЕРВ", "RESERVE") ?? "РЕЗЕРВ").font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Text(num).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(col)
                }
                HourBars(values: s?.hourly ?? [], done: s?.hoursDone ?? 0).frame(height: 18)
                HStack(spacing: 8) {
                    Text("+\(s?.charged ?? 0)").foregroundStyle(WPal.hi)
                    Text("−\(s?.spent ?? 0)").foregroundStyle(WPal.lo)
                    Spacer()
                    if let r = s?.readiness { Text(s?.t("готовн. \(r)", "ready \(r)") ?? "") }
                }
                .font(.system(size: 11, weight: .semibold))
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

@main
struct RezervWidgetBundle: WidgetBundle {
    var body: some Widget {
        ReserveComplication()
        ReadinessComplication()
        LauncherComplication()
    }
}
