import SwiftUI
import Charts

struct MetricCard<Content: View>: View {
    let title: String
    let icon: String
    var tint: Color = Palette.blue
    var subtitle: String? = nil
    @ViewBuilder let content: Content
    
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 9) {
                Group {
                    if icon == "bluetooth.template" {
                        let img: NSImage = {
                            let i = NSImage(named: NSImage.bluetoothTemplateName) ?? NSImage()
                            i.isTemplate = true
                            return i
                        }()
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: icon)
                    }
                }
                    .foregroundStyle(tint)
                    .font(.system(size: 14, weight: .semibold))
                Text(L10n.translate(title))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                if let subtitle {
                    Text(L10n.translate(subtitle))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.45))
                        .lineLimit(1)
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
    }
}

struct MetricRing: View {
    let value: Double?
    var label = ""
    var tint = Palette.blue
    var size: CGFloat = 110
    
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 9)
            if let value {
                Circle()
                    .trim(from: 0, to: max(0, min(1, value / 100)))
                    .stroke(tint.gradient, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 4) {
                Text(Fmt.percent(value))
                    .font(.system(size: size * 0.23, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(L10n.translate(label))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.45))
            }
        }
        .frame(width: size, height: size)
        .padding(5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(Fmt.percent(value))")
    }
}

struct Sparkline: View {
    let points: [MetricPoint]
    var tint = Palette.blue
    var ceiling: Double? = 100
    var height: CGFloat = 54
    
    var body: some View {
        Group {
            if points.count < 2 {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .overlay(Text(L("Собираем историю…")).font(.system(size: 10)).foregroundStyle(.tertiary))
            } else {
                Chart(points) { point in
                    AreaMark(x: .value(L("Время"), point.date), y: .value(L("Значение"), point.value))
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.015)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.linear)
                    LineMark(x: .value(L("Время"), point.date), y: .value(L("Значение"), point.value))
                        .foregroundStyle(tint)
                        .lineStyle(StrokeStyle(lineWidth: 1.6))
                        .interpolationMethod(.linear)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...max(ceiling ?? (points.map(\.value).max() ?? 1) * 1.15, 1))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct Meter: View {
    let value: Double
    var tint = Palette.blue
    var height: CGFloat = 6
    
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: geometry.size.width * max(0, min(1, value / 100)))
            }
        }
        .frame(height: height)
    }
}

struct DetailRow: View {
    let title: String
    let value: String
    var tint: Color? = nil
    
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L10n.translate(title))
                .foregroundStyle(.primary.opacity(0.45))
            Spacer(minLength: 15)
            Text(L10n.translate(value))
                .foregroundStyle(tint ?? .primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.system(size: 12))
        .padding(.vertical, 3)
    }
}

struct LegendRow: View {
    let title: String
    let value: String
    let tint: Color
    
    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2)
                .fill(tint)
                .frame(width: 7, height: 7)
            Text(L10n.translate(title))
                .foregroundStyle(.primary.opacity(0.45))
            Spacer()
            Text(L10n.translate(value))
                .monospacedDigit()
        }
        .font(.system(size: 11))
    }
}

struct PageHeading: View {
    let eyebrow: String
    let title: String
    let description: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.translate(eyebrow).uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(.primary.opacity(0.45))
            Text(L10n.translate(title))
                .font(.system(size: 26, weight: .bold))
            Text(L10n.translate(description))
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.45))
        }
        .padding(.bottom, 12)
    }
}

struct InfoNote: View {
    let text: String
    var icon = "info.circle"
    
    var body: some View {
        Label {
            Text(L10n.translate(text))
                .font(.system(size: 12))
                .lineSpacing(4)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(Palette.blue)
        }
        .foregroundStyle(.primary.opacity(0.45))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let text: String
    
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(.primary.opacity(0.68))
            Text(L10n.translate(title))
                .font(.system(size: 16, weight: .semibold))
            Text(L10n.translate(text))
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.45))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
        }
        .padding(40)
        .frame(maxWidth: .infinity)
    }
}
