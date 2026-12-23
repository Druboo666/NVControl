import NVControlCore
import SwiftUI

enum NVTheme {
    // Neutral Apple-Pro Dark Graphite Palette
    static let canvasBg = Color(red: 0.067, green: 0.075, blue: 0.086)        // #111316
    static let sidebarBg = Color(red: 0.082, green: 0.090, blue: 0.104)       // #15171B
    static let surface = Color(red: 0.102, green: 0.114, blue: 0.130)         // #1A1D21
    static let surfaceElevated = Color(red: 0.145, green: 0.161, blue: 0.184) // #25292F
    static let controlActive = Color(red: 0.215, green: 0.239, blue: 0.275)   // #373D46
    static let hairline = Color.white.opacity(0.075)
    static let topRim = Color.white.opacity(0.10)

    // Restrained Single Signature Accent + Semantic Status Only
    static let accent = Color(red: 0.463, green: 0.725, blue: 0.0)            // #76B900
    static let accentSoft = Color(red: 0.463, green: 0.725, blue: 0.0).opacity(0.14)
    static let neutralPill = Color.white.opacity(0.07)
    static let warning = Color(red: 0.90, green: 0.62, blue: 0.18)
    static let danger = Color(red: 0.90, green: 0.30, blue: 0.30)

    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.56)
    static let textTertiary = Color.white.opacity(0.36)
}

struct ProCard<Content: View>: View {
    var padding: CGFloat = 18
    var isHighlighted: Bool = false
    let content: Content

    init(padding: CGFloat = 18, isHighlighted: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.isHighlighted = isHighlighted
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isHighlighted ? NVTheme.accent.opacity(0.55) : NVTheme.hairline, lineWidth: 1)
            )
    }
}

struct ProGroupCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NVTheme.textSecondary)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NVTheme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 4)

            ProCard(padding: 0) {
                content
            }
        }
    }
}

enum PillTone {
    case neutral
    case positive
    case warning
    case danger

    var fg: Color {
        switch self {
        case .neutral: return NVTheme.textSecondary
        case .positive: return NVTheme.accent
        case .warning: return NVTheme.warning
        case .danger: return NVTheme.danger
        }
    }

    var bg: Color {
        switch self {
        case .neutral: return Color.white.opacity(0.065)
        case .positive: return NVTheme.accent.opacity(0.13)
        case .warning: return NVTheme.warning.opacity(0.13)
        case .danger: return NVTheme.danger.opacity(0.14)
        }
    }
}

struct StatusPill: View {
    let text: String
    var tone: PillTone = .neutral
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tone.fg)
        .background(tone.bg, in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct EffectTag: View {
    let effect: SettingEffect
    let l10n: L10n

    var body: some View {
        StatusPill(
            text: l10n.effectLabel(effect),
            tone: effect == .reboot ? .warning : .neutral
        )
    }
}

/// Use the same visual size across macOS versions, with extra room for clicks.
struct CompactSwitchStyle: ToggleStyle {
    var showsLabel = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                if showsLabel {
                    configuration.label
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                }
                Capsule()
                    .fill(configuration.isOn ? NVTheme.accent : NVTheme.controlActive)
                    .frame(width: 36, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .frame(width: 14, height: 14)
                            .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                            .padding(2)
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isOn)
            }
            .frame(minWidth: 42, minHeight: 24)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(configuration).labelsHidden().toggleStyle(.switch)
        }
    }
}

struct ProPillSelector: View {
    let options: [(id: String, label: String)]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { opt in
                let active = selection == opt.id
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        selection = opt.id
                    }
                } label: {
                    Text(opt.label)
                        .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(active ? NVTheme.textPrimary : NVTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(active ? NVTheme.controlActive : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(2)
        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(NVTheme.hairline, lineWidth: 1)
        )
    }
}

struct RadialGaugeView: View {
    let title: String
    let valueText: String
    let unitText: String
    let subText: String
    var subTextHelp: String? = nil
    let progress: Double
    var tint: Color = NVTheme.accent
    var size: CGFloat = 108

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Canvas { ctx, sz in
                    let center = CGPoint(x: sz.width / 2, y: sz.height / 2)
                    let radius = min(sz.width, sz.height) / 2 - 8
                    let startDeg: Double = 135
                    let sweepDeg: Double = 270
                    let clamped = min(max(progress, 0.0), 1.0)

                    var bg = Path()
                    bg.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .degrees(startDeg),
                        endAngle: .degrees(startDeg + sweepDeg),
                        clockwise: false
                    )
                    ctx.stroke(
                        bg,
                        with: .color(Color.white.opacity(0.075)),
                        style: StrokeStyle(lineWidth: 7.5, lineCap: .round)
                    )

                    if clamped > 0.005 {
                        var fg = Path()
                        fg.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(startDeg),
                            endAngle: .degrees(startDeg + sweepDeg * clamped),
                            clockwise: false
                        )
                        ctx.stroke(
                            fg,
                            with: .color(tint),
                            style: StrokeStyle(lineWidth: 7.5, lineCap: .round)
                        )
                    }
                }
                .frame(width: size, height: size)

                VStack(spacing: 1) {
                    Text(valueText)
                        .font(.system(size: size * 0.22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(unitText)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NVTheme.textTertiary)
                }
                .offset(y: 2)
            }

            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                Text(subText)
                    .help(subTextHelp ?? "")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NVTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct SmoothAreaChart: View {
    let values: [Double]
    let minVal: Double
    let maxVal: Double
    var tint: Color = NVTheme.accent
    let unit: String

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { ctx, size in
                let topPad: CGFloat = 10
                let botPad: CGFloat = 8
                let usableH = max(size.height - topPad - botPad, 10)

                for frac in [0.0, 0.5, 1.0] {
                    let y = topPad + CGFloat(frac) * usableH
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(
                        grid,
                        with: .color(Color.white.opacity(0.05)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 4])
                    )
                }

                guard values.count >= 2 else { return }
                let span = max(maxVal - minVal, 1.0)
                let stepX = size.width / CGFloat(max(values.count - 1, 1))

                // Missing driver samples are gaps. Never pass NaN coordinates to Core Graphics.
                let fill = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [tint.opacity(0.20), tint.opacity(0.01)]),
                    startPoint: CGPoint(x: 0, y: topPad),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
                var curve = Path()
                var firstX: CGFloat = 0
                var previous: CGPoint?
                for (index, value) in values.enumerated() {
                    guard value.isFinite else {
                        previous = nil
                        continue
                    }
                    let norm = min(max((value - minVal) / span, 0), 1)
                    let point = CGPoint(x: CGFloat(index) * stepX, y: topPad + (1 - CGFloat(norm)) * usableH)
                    if let previous {
                        let midX = (previous.x + point.x) / 2
                        curve.addCurve(to: point, control1: CGPoint(x: midX, y: previous.y),
                                      control2: CGPoint(x: midX, y: point.y))
                    } else {
                        firstX = point.x
                        curve = Path()
                        curve.move(to: point)
                    }
                    previous = point
                    if index == values.count - 1 || !values[index + 1].isFinite {
                        var area = curve
                        area.addLine(to: CGPoint(x: point.x, y: size.height))
                        area.addLine(to: CGPoint(x: firstX, y: size.height))
                        area.closeSubpath()
                        ctx.fill(area, with: fill)
                        ctx.stroke(curve, with: .color(tint), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                }
                if let last = previous {
                    let dotRect = CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)
                    ctx.fill(Path(ellipseIn: dotRect), with: .color(tint))
                }
            }
            .frame(height: 112)

            if let latest = values.last, latest.isFinite {
                Text(String(format: "%.0f %@", latest, unit))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(NVTheme.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(NVTheme.canvasBg.opacity(0.85), in: Capsule())
                    .overlay(Capsule().strokeBorder(NVTheme.hairline, lineWidth: 1))
                    .padding(4)
            }
        }
    }
}

struct CapacityMeterBar: View {
    let title: String
    let valueLabel: String
    let fraction: Double
    let peakFraction: Double?
    var tint: Color = Color.white.opacity(0.62)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                Spacer()
                Text(valueLabel)
                    .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(NVTheme.textPrimary)
            }

            GeometryReader { geo in
                let w = geo.size.width
                let clamped = max(min(fraction, 1.0), 0.0)
                let fillW = clamped * w
                let barColor = clamped >= 0.85 ? NVTheme.warning : tint
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.075))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(fillW, clamped > 0 ? 6 : 0))
                    if let peak = peakFraction, peak > 0.02 {
                        Rectangle()
                            .fill(Color.white.opacity(0.55))
                            .frame(width: 1.5, height: 9)
                            .offset(x: min(max(peak, 0), 1) * w - 0.75)
                    }
                }
            }
            .frame(height: 6)
        }
    }
}
