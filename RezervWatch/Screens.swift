import SwiftUI

// MARK: - Общие детали

/// Контур экрана часов, начинается сверху посередине и идёт по часовой стрелке
struct EdgeShape: Shape {
    var radius: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = min(radius, min(r.width, r.height) / 2)
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - c, y: r.minY + c), radius: c, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addArc(center: CGPoint(x: r.maxX - c, y: r.maxY - c), radius: c, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + c, y: r.maxY - c), radius: c, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.addArc(center: CGPoint(x: r.minX + c, y: r.minY + c), radius: c, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// Шкала из делений по краю экрана
struct SegEdge: View {
    var value: Double
    var color: Color
    var count = 36
    var width: CGFloat = 4

    var body: some View {
        GeometryReader { g in
            ZStack {
                ForEach(0..<count, id: \.self) { i in
                    EdgeShape(radius: g.size.width * 0.22)
                        .trim(from: Double(i) / Double(count), to: (Double(i) + 0.75) / Double(count))
                        .stroke((Double(i) + 0.5) / Double(count) * 100 <= value ? color : Color.white.opacity(0.12), lineWidth: width)
                }
            }
            .padding(width / 2 + 1)
        }
        .ignoresSafeArea()
    }
}

struct Label9: View {
    var text: String
    var color: Color = WPal.muted
    var body: some View {
        Text(text.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(1.5).foregroundStyle(color)
    }
}

struct InfoRow: View {
    var name: String
    var value: String
    var color: Color = .white
    var body: some View {
        HStack {
            Text(name).font(.system(size: 13)).foregroundStyle(Color(white: 0.78))
            Spacer()
            Text(value).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(color).monospacedDigit()
        }
    }
}

struct CardBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 5) { content }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(WPal.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06)))
    }
}

struct MiniBar: View {
    var value: Double
    var color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(color).frame(width: g.size.width * min(1, max(0, value / 100)))
            }
        }
        .frame(height: 3)
    }
}

// MARK: - Переходы между экранами

enum WatchPage: Hashable { case reserve, overview, readiness, sleep, heart, steps }

private struct GoKey: EnvironmentKey { static let defaultValue: (WatchPage) -> Void = { _ in } }
extension EnvironmentValues {
    /// Открыть экран (нажатие на цифру на Резерве, кнопка назад)
    var goTo: (WatchPage) -> Void {
        get { self[GoKey.self] }
        set { self[GoKey.self] = newValue }
    }
}

/// Кнопка «назад»: возвращает на главный экран Резерв
struct BackToReserve: ViewModifier {
    @Environment(\.goTo) private var go
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { go(.reserve) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .padding(.leading, 8)
                .accessibilityLabel(Text("Резерв"))
            }
        }
    }
}

extension View {
    func backToReserve() -> some View { modifier(BackToReserve()) }
    /// Нажатие открывает экран
    func opens(_ page: WatchPage, _ go: @escaping (WatchPage) -> Void) -> some View {
        // область нажатия шире самой цифры, раскладка не меняется
        contentShape(Rectangle().inset(by: -8)).onTapGesture { go(page) }
    }
}

// MARK: - Резерв (главный)

struct ReserveScreen: View {
    let s: WatchSnapshot
    @ObservedObject private var live = WatchHR.shared
    @Environment(\.goTo) private var go

    private func cell(_ value: String, _ label: String, _ color: Color, _ page: WatchPage) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(label.uppercased()).font(.system(size: 7.5, weight: .semibold)).tracking(1).foregroundStyle(WPal.muted)
        }
        .frame(maxWidth: .infinity)
        .opens(page, go)
    }

    var body: some View {
        let col = WPal.level(s.reserve)
        ZStack {
            SegEdge(value: Double(s.reserve), color: col)
            VStack(spacing: 1) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 3) {
                            Image(systemName: "heart.fill").font(.system(size: 10)).foregroundStyle(WPal.heart)
                            Text(live.now(s).map { "\($0)" } ?? "—").font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        Text(s.t("ПУЛЬС", "HR")).font(.system(size: 7, weight: .semibold)).tracking(1).foregroundStyle(WPal.muted)
                    }
                    .opens(.heart, go)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        HStack(spacing: 3) {
                            Image(systemName: "circle").font(.system(size: 9, weight: .heavy)).foregroundStyle(WPal.hi)
                            Text(s.readiness.map { "\($0)" } ?? "—").font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(WPal.hi)
                        }
                        Text(s.t("ГОТОВН.", "READY")).font(.system(size: 7, weight: .semibold)).tracking(1).foregroundStyle(WPal.muted)
                    }
                    .opens(.readiness, go)
                }
                VStack(spacing: 0) {
                    Label9(text: s.t("Резерв", "Reserve"))
                    Text("\(s.reserve)")
                        .font(.system(size: 42, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(col)
                    Label9(text: s.levelTitle(s.reserve), color: col)
                    HourBars(values: s.hourly, done: s.hoursDone).frame(height: 18).padding(.top, 3)
                }
                .opens(.overview, go)
                HStack(spacing: 4) {
                    Image(systemName: "shoeprints.fill").font(.system(size: 9)).foregroundStyle(WPal.steps)
                    Text(s.steps.map { WFmt.int($0) } ?? "—").font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(s.t("шаг.", "steps")).font(.system(size: 9)).foregroundStyle(WPal.muted)
                }
                .padding(.horizontal, 10).padding(.vertical, 2)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .opens(.steps, go)
                .padding(.top, 2)
                Divider().overlay(Color.white.opacity(0.1)).padding(.vertical, 2)
                HStack(spacing: 0) {
                    cell(s.sleepMinutes.map { WFmt.hm($0) } ?? "—", s.t("Сон", "Sleep"), WPal.core, .sleep)
                    cell(s.sleepHRV.map { "\(Int($0.rounded()))" } ?? "—", s.t("ВСР", "HRV"), WPal.pace, .heart)
                    cell(s.restingHR.map { "\($0)" } ?? "—", s.t("Покой", "Rest"), .white, .heart)
                }
                HStack(spacing: 12) {
                    Text("+\(s.charged)").foregroundStyle(WPal.hi)
                    Text("−\(s.spent)").foregroundStyle(WPal.lo)
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .opens(.overview, go)
            }
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Шаги

/// Шаги без цели и плана: число за сегодня, по часам, км, этажи и расход резерва на ходьбу
struct StepsScreen: View {
    let s: WatchSnapshot

    var body: some View {
        VStack(spacing: 2) {
            Label9(text: s.t("Шаги", "Steps"))
            Text(WFmt.int(s.steps ?? 0)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Label9(text: s.t("Сегодня", "Today"), color: WPal.steps)
            StepBars(values: s.stepsHourly ?? []).frame(height: 30).padding(.top, 4)
            Divider().overlay(Color.white.opacity(0.1)).padding(.vertical, 2)
            HStack(spacing: 0) {
                stat(s.distanceKm.map { String(format: "%.1f", $0).replacingOccurrences(of: ".", with: s.english ? "." : ",") } ?? "—", s.t("Км", "km"), .white)
                stat(s.flights.map { "\($0)" } ?? "—", s.t("Этажи", "Floors"), .white)
                stat(s.walkDrain.map { $0 > 0 ? "−\($0)" : "0" } ?? "—", s.t("Резерв", "Reserve"), WPal.lo)
            }
            if let y = s.stepsYesterday {
                Text(s.t("вчера к этому часу ", "yesterday by now ") + WFmt.int(y)).font(.system(size: 10)).foregroundStyle(WPal.muted)
            }
        }
        .padding(.horizontal, 12)
        .backToReserve()
    }

    private func stat(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(spacing: 0) {
            Text(v).font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(c)
            Text(l.uppercased()).font(.system(size: 7.5, weight: .semibold)).tracking(1).foregroundStyle(WPal.muted)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Шаги по часам: столбики от нуля
struct StepBars: View {
    var values: [Double]
    var body: some View {
        Canvas { ctx, size in
            let w = size.width / 24, mx = max(1, values.max() ?? 1)
            for (i, v) in values.enumerated() where i < 24 {
                let h = max(1, CGFloat(v / mx) * size.height)
                let r = CGRect(x: CGFloat(i) * w + 0.5, y: size.height - h, width: max(1, w - 1.5), height: h)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(v > 0 ? WPal.steps : .white.opacity(0.15)))
            }
        }
    }
}

// MARK: - Обзоры

struct OverviewRow: View {
    var icon: String
    var color: Color
    var title: String
    var value: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                .frame(width: 26, height: 26).background(Circle().fill(color.opacity(0.18)))
            VStack(alignment: .leading, spacing: 0) {
                Label9(text: title)
                Text(value).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
    }
}

struct OverviewScreen: View {
    let s: WatchSnapshot
    @ObservedObject private var live = WatchHR.shared

    var body: some View {
        let col = WPal.level(s.reserve)
        let total = s.gained.reduce(0) { $0 + $1.value } - s.lost.reduce(0) { $0 + $1.value }
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                CardBox {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundStyle(col)
                        Label9(text: s.t("Резерв", "Reserve"), color: col)
                    }
                    HStack(alignment: .center) {
                        Text("\(s.reserve)").font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit()
                        HourBars(values: s.hourly, done: s.hoursDone).frame(height: 30)
                    }
                    HStack(spacing: 10) {
                        Text("▲ +\(s.charged)").foregroundStyle(WPal.hi)
                        Text("▼ −\(s.spent)").foregroundStyle(WPal.lo)
                    }
                    .font(.system(size: 11, weight: .semibold))
                }
                OverviewRow(icon: "circle", color: WPal.hi, title: s.t("Готовность", "Readiness"), value: s.readiness.map { "\($0)" } ?? "—")
                OverviewRow(icon: "moon.fill", color: WPal.core, title: s.t("Сон", "Sleep"),
                            value: s.sleepMinutes.map { WFmt.hm($0) } ?? "—")
                OverviewRow(icon: "heart.fill", color: WPal.heart, title: s.t("Пульс", "Heart rate"),
                            value: (live.now(s).map { "\($0)" } ?? "—") + (s.restingHR.map { s.t(" · покой ", " · rest ") + "\($0)" } ?? ""))
                OverviewRow(icon: "figure.walk", color: WPal.pace, title: s.t("Шаги", "Steps"), value: s.steps.map { "\($0)" } ?? "—")

                Label9(text: s.t("Откуда пришло", "Where it came from")).padding(.top, 4)
                CardBox {
                    if s.gained.isEmpty { Text("—").foregroundStyle(WPal.muted) }
                    ForEach(Array(s.gained.enumerated()), id: \.offset) { _, it in
                        InfoRow(name: it.name, value: "+\(Int(it.value))", color: WPal.hi)
                    }
                }
                Label9(text: s.t("Куда ушло", "Where it went"))
                CardBox {
                    if s.lost.isEmpty { Text("—").foregroundStyle(WPal.muted) }
                    ForEach(Array(s.lost.enumerated()), id: \.offset) { _, it in
                        InfoRow(name: it.name, value: "−\(Int(it.value))", color: WPal.lo)
                    }
                }
                InfoRow(name: s.t("Итого за день", "Day total"), value: (total >= 0 ? "+" : "−") + "\(Int(abs(total)))",
                        color: total >= 0 ? WPal.hi : WPal.lo)
                    .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - Готовность

struct ZoneBar: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                HStack(spacing: 2) {
                    Capsule().fill(WPal.lo)
                    Capsule().fill(WPal.mid)
                    Capsule().fill(WPal.hi)
                }
                .frame(height: 5)
                Circle().fill(.white).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(.black, lineWidth: 2))
                    .offset(x: max(0, min(w - 10, w * value / 100 - 5)))
            }
        }
        .frame(height: 10)
    }
}

struct ReadinessScreen: View {
    let s: WatchSnapshot

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Label9(text: s.t("Готовность", "Readiness"))
                Text(s.readiness.map { "\($0)" } ?? "—")
                    .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                if let t = s.readinessTitle { Label9(text: t, color: WPal.hi) }
                VStack(spacing: 5) {
                    ForEach(Array(s.readinessParts.enumerated()), id: \.offset) { _, p in
                        HStack(spacing: 6) {
                            Text(p.name).font(.system(size: 12)).foregroundStyle(Color(white: 0.75))
                            Spacer()
                            Text(p.note).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            MiniBar(value: p.score, color: p.score >= 66 ? WPal.hi : (p.score >= 33 ? WPal.mid : WPal.lo)).frame(width: 34)
                        }
                    }
                }
                .padding(.top, 4)
                ZoneBar(value: Double(s.readiness ?? 0)).padding(.vertical, 4)
                if let a = s.readinessAdvice, !a.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold))
                            Label9(text: s.t("Подсказка", "Tip"), color: WPal.hi)
                        }
                        .foregroundStyle(WPal.hi)
                        Text(a).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(WPal.hi.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(WPal.hi.opacity(0.25)))
                }
            }
        }
    }
}

// MARK: - Сон

struct Hypnogram: View {
    var segs: [WatchSnapshot.Seg]
    var body: some View {
        Canvas { ctx, size in
            let total = CGFloat(max(1, segs.map { $0.start + $0.length }.max() ?? 1))
            let row = size.height / 4
            func y(_ s: String) -> CGFloat {
                switch s { case "awake": return 0; case "rem": return 1; case "core": return 2; default: return 3 }
            }
            for sg in segs {
                let r = CGRect(x: CGFloat(sg.start) / total * size.width, y: y(sg.stage) * row + 1,
                               width: max(1, CGFloat(sg.length) / total * size.width - 0.5), height: row - 3)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(WPal.stage(sg.stage)))
            }
        }
    }
}

struct SleepScreen: View {
    let s: WatchSnapshot

    var body: some View {
        let asleep: Double = max(1, s.stages.reduce(0.0) { $0 + $1.value })
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.12), lineWidth: 5)
                        Circle().trim(from: 0, to: Double(s.sleepScore ?? 0) / 100)
                            .stroke(WPal.core, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(s.sleepScore.map { "\($0)" } ?? "—").font(.system(size: 17, weight: .bold, design: .rounded))
                    }
                    .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.sleepMinutes.map { s.t("\($0 / 60) ч \($0 % 60) м", "\($0 / 60)h \($0 % 60)m") } ?? "—")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                        Text("\(WFmt.time(s.bedtime)) → \(WFmt.time(s.wake))").font(.system(size: 12)).foregroundStyle(WPal.muted)
                    }
                }
                Hypnogram(segs: s.hypnogram).frame(height: 44)
                HStack {
                    Text(WFmt.time(s.bedtime))
                    Spacer()
                    Text(WFmt.time(s.wake))
                }
                .font(.system(size: 9)).foregroundStyle(WPal.faint)
                if let c = s.sleepCharge {
                    Text(s.t("Резерв за ночь +\(c)", "Reserve overnight +\(c)")).font(.system(size: 12, weight: .semibold)).foregroundStyle(WPal.hi)
                }

                Label9(text: s.t("Фазы", "Stages")).padding(.top, 4)
                ForEach(Array(s.stages.enumerated()), id: \.offset) { _, st in
                    VStack(spacing: 3) {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(WPal.stage(st.name)).frame(width: 7, height: 7)
                            Text(s.stageTitle(st.name)).font(.system(size: 12)).foregroundStyle(Color(white: 0.8))
                            Spacer()
                            Text(WFmt.hm(Int(st.value))).font(.system(size: 12, weight: .semibold, design: .rounded))
                            Text("\(Int((st.value / asleep * 100).rounded()))%").font(.system(size: 10)).foregroundStyle(WPal.faint).frame(width: 30, alignment: .trailing)
                        }
                        MiniBar(value: st.value / asleep * 100, color: WPal.stage(st.name))
                    }
                }

                Label9(text: s.t("Ночью", "Overnight")).padding(.top, 4)
                CardBox {
                    InfoRow(name: s.t("ВСР", "HRV"), value: s.sleepHRV.map { "\(Int($0.rounded())) " + s.t("мс", "ms") } ?? "—")
                    InfoRow(name: s.t("Мин. пульс", "Lowest HR"), value: s.sleepHRMin.map { "\(Int($0.rounded()))" } ?? "—")
                    InfoRow(name: s.t("Дыхание", "Breathing"), value: s.sleepResp.map { String(format: "%.1f", $0) + s.t(" /мин", " /min") } ?? "—")
                }
            }
        }
    }
}

// MARK: - Сердце

struct DayHRChart: View {
    var values: [Double?]
    var maxIndex: Int?
    var body: some View {
        Canvas { ctx, size in
            let lo = 40.0, hi = 180.0
            let n = CGFloat(max(1, values.count))
            for h in [0, 6, 12, 18, 24] {
                let x = CGFloat(h) / 24 * size.width
                ctx.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(.white.opacity(0.08)))
            }
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: CGFloat(i) / n * size.width, y: size.height - CGFloat((min(hi, max(lo, v)) - lo) / (hi - lo)) * size.height)
            }
            var path = Path()
            var open = false
            var last: CGPoint?
            for (i, v) in values.enumerated() {
                guard let v else { open = false; continue }
                let p = pt(i, v)
                if open { path.addLine(to: p) } else { path.move(to: p); open = true }
                last = p
            }
            ctx.stroke(path, with: .color(WPal.heart), lineWidth: 1.5)
            if let m = maxIndex, m < values.count, let v = values[m] {
                let p = pt(m, v)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.white))
            }
            if let last {
                ctx.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(.white))
            }
        }
    }
}

struct HeartScreen: View {
    let s: WatchSnapshot
    @ObservedObject private var live = WatchHR.shared

    var body: some View {
        let cal = Calendar.current
        let maxIdx: Int? = s.hrMaxAt.map { (cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0)) / 10 }
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(WPal.heart)
                    Text(live.now(s).map { "\($0)" } ?? "—").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(s.t("уд/мин · ", "bpm · ") + WFmt.time(live.nowAt(s))).font(.system(size: 11)).foregroundStyle(WPal.muted)
                }
                DayHRChart(values: s.hrDay, maxIndex: maxIdx).frame(height: 70)
                HStack {
                    Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("24")
                }
                .font(.system(size: 8, weight: .semibold)).foregroundStyle(WPal.faint)
                HStack {
                    VStack(spacing: 0) {
                        Label9(text: s.t("Покой", "Resting"))
                        Text(s.restingHR.map { "\($0)" } ?? "—").font(.system(size: 22, weight: .bold, design: .rounded))
                        Text(s.t("уд/мин", "bpm")).font(.system(size: 9)).foregroundStyle(WPal.faint)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 0) {
                        Label9(text: s.t("Максимум", "Highest"))
                        Text(s.hrMax.map { "\($0)" } ?? "—").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(WPal.heart)
                        Text(WFmt.time(s.hrMaxAt)).font(.system(size: 9)).foregroundStyle(WPal.faint)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.top, 6)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5) }
                CardBox {
                    InfoRow(name: s.t("Минимум", "Lowest"), value: s.hrMin.map { "\($0) · " + WFmt.time(s.hrMinAt) } ?? "—")
                    InfoRow(name: s.t("ВСР ночью", "HRV overnight"), value: s.sleepHRV.map { "\(Int($0.rounded())) " + s.t("мс", "ms") } ?? "—")
                }
            }
        }
    }
}
