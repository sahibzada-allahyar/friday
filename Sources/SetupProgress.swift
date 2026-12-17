import SwiftUI

extension Color {
    // Keep small green labels legible on light grouped form backgrounds.
    static let setupSuccess = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua { return .systemGreen }
        return NSColor(srgbRed: 0.02, green: 0.43, blue: 0.20, alpha: 1)
    })
}

extension PermissionState.Permission {
    var symbol: String {
        switch self {
        case .microphone: "mic.fill"
        case .screen: "display"
        case .control: "cursorarrow.click"
        }
    }

    var shortName: String {
        switch self {
        case .microphone: "Microphone"
        case .screen: "Screen"
        case .control: "Control"
        }
    }
}

struct SetupProgress: View {
    let access: PermissionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 3)
                Circle().trim(from: 0, to: CGFloat(access.completed) / 2)
                    .stroke(.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if access.ready {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                }
            }.frame(width: 21, height: 21)
            Text(access.ready ? "Desktop access enabled" : "Desktop access · \(access.completed) of 2 required")
                .font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(access.ready ? Color.setupSuccess : .secondary)
                .contentTransition(.numericText())
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: access.completed)
        .accessibilityElement(children: .combine)
    }
}

struct PermissionBadge: View {
    let permission: PermissionState.Permission
    let enabled: Bool
    let next: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: enabled ? "checkmark.circle.fill" : permission.symbol)
            .font(.system(size: enabled ? 21 : 16, weight: .medium))
            .foregroundStyle(enabled ? Color.green : next ? Color(nsColor: TakeoffPalette.accent) : .secondary)
            .frame(width: 30, height: 30)
            .background((enabled ? Color.green : next ? Color(nsColor: TakeoffPalette.accent) : .secondary).opacity(0.11), in: Circle())
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, options: .nonRepeating, value: enabled && !reduceMotion)
            .transaction { if reduceMotion { $0.animation = nil } }
            .accessibilityHidden(true)
    }
}

struct AccessSummary: View {
    let access: PermissionState
    let manage: (PermissionState.Permission?) -> Void
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                SetupProgress(access: access)
                Spacer()
                Button("Manage access…") { manage(nil) }.buttonStyle(.link)
            }
            HStack(spacing: 12) {
                ForEach(PermissionState.Permission.allCases, id: \.self) { item in
                    let status = access.status(item)
                    let enabled = status == .enabled
                    let caption = status == .unrequested ? "Off · Optional" : status.rawValue
                    Button { manage(item) } label: {
                        HStack(spacing: 8) {
                            PermissionBadge(permission: item, enabled: enabled, next: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.shortName).fontWeight(.medium)
                                Text(caption).font(.callout).foregroundStyle(enabled ? Color.setupSuccess : .secondary)
                            }
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.name), \(status.rawValue)")
                    .help("Review \(item.name)")
                }
            }
        }.padding(.vertical, 6)
    }
}
