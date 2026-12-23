import SwiftUI
import SwitcherCore

struct ToolbarLabel: View {
    let state: AppState
    let usage: [String: Usage]
    let now: Date
    private var config: ToolbarConfig { state.toolbar }

    var body: some View {
        HStack(spacing: 12) {
            if config.isEmpty || state.accounts.isEmpty {
                Image(systemName: "gauge.with.needle").font(.system(size: 14))
            } else {
                ForEach(Array(ToolbarBuilder.segments(state: state, usage: usage, now: now).enumerated()), id: \.offset) { _, s in
                    segment(s)
                }
            }
        }
        .font(.system(size: 13).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func segment(_ s: ToolbarSegment) -> some View {
        HStack(spacing: 7) {
            switch s.icon {
            case .initial: Avatar(account: s.account, size: 17, mono: config.look != .account)
            case .surface: Image(systemName: s.surface == .cli ? "terminal" : "desktopcomputer").accessibilityLabel(s.surface.title)
            case .hidden: EmptyView()
            }
            if let name = s.name { Text(name).fontWeight(.semibold) }
            ForEach(Array(s.limits.enumerated()), id: \.offset) { _, l in limit(l, s.account) }
        }
    }

    private func limit(_ l: ToolbarLimit, _ account: Account) -> some View {
        let warn = l.isWarning && config.look != .mono
        let tint = warn ? Color.orange : config.look == .account ? account.color.solid : .primary
        let fraction = Double(l.percent ?? 0) / 100
        return HStack(spacing: 4) {
            if let label = l.label { Text(label).foregroundStyle(.secondary) }
            if config.display == .bar || config.display == .barAndNumber {
                Capsule().fill(Color.primary.opacity(0.15)).frame(width: 30, height: 6)
                    .overlay(alignment: .leading) { Capsule().fill(tint).frame(width: 30 * min(1, fraction)) }
                    .clipShape(Capsule())
                    .accessibilityLabel(l.text)
            }
            if config.display == .ring {
                Ring(fraction: fraction, color: tint, width: 3).frame(width: 15, height: 15).accessibilityLabel(l.text)
            }
            if config.display == .number || config.display == .barAndNumber {
                Text(l.text).fontWeight(warn ? .semibold : .regular)
                    .foregroundStyle(warn ? Color.warningText : .primary)
            }
            if let reset = l.reset {
                HStack(spacing: 2) { Image(systemName: "clock").font(.system(size: 10)); Text(reset) }
                    .foregroundStyle(.secondary)
            }
        }
    }
}
