import SwiftUI
import HeadyKit

extension Color {
    static let sea = Color(red: 0.03, green: 0.71, blue: 0.57)
    static let ink = Color(red: 0.05, green: 0.11, blue: 0.13)
    static let foam = Color(red: 0.53, green: 0.97, blue: 0.82)
    static let subtle = Color.primary.opacity(0.055)
}

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7).fill(Color.ink)
            Image(systemName: "headphones")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.foam)
        }.frame(width: 25, height: 25)
    }
}

struct TileStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let accent: Color = scheme == .dark ? .foam : .ink
        return configuration.label
            .foregroundStyle(selected ? (scheme == .dark ? Color.ink : .white) : .primary)
            .background(selected ? accent : .subtle, in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(Rectangle())
    }
}

struct HeadsetArt: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width/252, y: size.height/110)
            for n in 0..<5 {
                let r = CGFloat(33 + 15*n)
                context.stroke(Path(ellipseIn: CGRect(x: 126-r, y: 56-r, width: 2*r, height: 2*r)),
                               with: .color(.sea.opacity(0.24 - 0.04*Double(n))),lineWidth: 0.9)
            }
            for i in 0..<2 {
                var side = context
                if i == 1 { side.translateBy(x: 252, y: 0); side.scaleBy(x: -1, y: 1) }
                for (i,h) in [6,14,8,24,33,16,40,26,14,6].enumerated() {
                    let rect = CGRect(x: CGFloat(i*6+8), y: 56-CGFloat(h)/2, width: 3, height: CGFloat(h))
                    side.fill(Path(roundedRect: rect,cornerRadius: 1.5),with: .color(.sea.opacity(0.4 + Double(i)/19)))
                }
                var arch = Path()
                arch.move(to: CGPoint(x: 86, y: 68))
                arch.addCurve(to: CGPoint(x: 126, y: 15), control1: CGPoint(x: 78,y: 37),control2: CGPoint(x: 99,y: 15))
                side.stroke(arch, with: .color(.primary), style: StrokeStyle(lineWidth: 6,lineCap: .butt))
                side.translateBy(x: 93,y: 76)
                side.rotate(by: .degrees(-14))
                side.fill(Path(roundedRect: CGRect(x: -14,y: -18,width: 23,height: 37),cornerRadius: 10),with: .color(.primary))
                side.fill(Path(roundedRect: CGRect(x: 0,y: -20,width: 13,height: 41),cornerRadius: 6),with: .color(.sea))
                side.fill(Path(roundedRect: CGRect(x: -9,y: -11,width: 2.5,height: 10),cornerRadius: 1),with: .color(.foam))
            }
        }.frame(width: 252, height: 110).accessibilityHidden(true)
    }
}

struct Gauge: View {
    let title: String
    let icon: String
    let value: Charge?
    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.15),lineWidth: 3)
                if let value {
                    Circle().trim(from: 0, to: CGFloat(value.percent)/100)
                        .stroke(value.percent < 20 ? Color.orange : Color.foam, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: value?.charging == true ? "bolt.fill" : icon)
                    .font(.system(size: 15, weight: .medium))
            }.frame(width: 34,height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.72))
                Text(value.map { "\($0.percent)%" } ?? "—")
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.8)
            }.lineLimit(1)
        }.foregroundStyle(.white)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + (value?.charging == true ? ", charging" : ""))
            .accessibilityValue(value.map { "\($0.percent) percent" } ?? "Unavailable")
    }
}

struct BatteryCard: View {
    @ObservedObject var app: Companion
    var body: some View {
        let power = app.battery
        let solo = (app.profile.single && power.left == nil && power.right == nil) || (power.device != nil && power.left == nil && power.right == nil)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(app.current?.name ?? "Headphones")
                    .font(.system(size: 17,weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    Circle().fill(Color.foam).frame(width: 6,height: 6)
                    Text(app.preview ? "Preview" : app.isOutput ? "Mac output" : "Connected")
                        .font(.system(size: 10,weight: .medium)).foregroundStyle(Color.foam)
                }.accessibilityHidden(app.preview)
            }
            if solo {
                HStack(spacing: 14) {
                    Gauge(title: app.profile.single ? "Headphones" : "Battery", icon: "headphones", value: power.device ?? power.left ?? power.right)
                    GeometryReader { geo in
                        let level = (power.device ?? power.left ?? power.right)?.percent ?? 0
                        HStack(spacing: 3) {
                            ForEach(0..<26, id: \.self) { i in
                                Capsule().fill(i*100 < level*26 ? (level < 20 ? Color.orange : .foam) : .white.opacity(0.18))
                            }
                        }.frame(width: geo.size.width)
                    }.frame(height: 16).accessibilityHidden(true)
                }
            } else {
                HStack {
                    Gauge(title: "Left", icon: "earbud.left", value: power.left)
                    Spacer()
                    Gauge(title: "Right", icon: "earbud.right", value: power.right)
                    if app.profile != .galaxy(.original) {
                        Spacer()
                        Gauge(title: "Case", icon: "airpodspro.chargingcase.wireless", value: power.box)
                            .help("Open the charging case to check for a new reading.")
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(LinearGradient(colors: [.ink, Color(red: 0.08, green: 0.22, blue: 0.23)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
    }
}
