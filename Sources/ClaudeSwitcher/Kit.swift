import SwiftUI

/// The app's own controls, so its windows look the same on every macOS version.
struct Pill: ButtonStyle {
    enum Kind { case primary, soft, danger }
    var kind: Kind
    init(_ kind: Kind) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 14).frame(minHeight: 30)
            .foregroundStyle(kind == .primary ? Color.white : kind == .danger ? Color.bad : .primary)
            .background(RoundedRectangle(cornerRadius: 9).fill(
                kind == .primary ? Color.brandFill : kind == .danger ? Color.bad.opacity(0.12) : Color.primary.opacity(0.08)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

struct Switch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? Color.brandFill : Color.primary.opacity(0.18))
                .frame(width: 38, height: 22)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 18, height: 18).padding(2)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct Card<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 4) }
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.card))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line))
            if let note {
                Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Row<Trailing: View>: View {
    let title: String
    var detail: String?
    var isLast = false
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, last: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        isLast = last
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 16).padding(.vertical, 9).frame(minHeight: 48)
        .overlay(alignment: .bottom) { if !isLast { Color.line.frame(height: 1).padding(.leading, 16) } }
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    var last = false
    @Binding var isOn: Bool
    init(_ title: String, detail: String? = nil, last: Bool = false, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.last = last
        _isOn = isOn
    }
    var body: some View {
        Row(title, detail: detail, last: last) { Toggle(title, isOn: $isOn).toggleStyle(Switch()) }
    }
}

struct Choice<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var width: CGFloat = 210

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { value, title in
                Button { selection = value } label: {
                    if value == selection { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.0 == selection }?.1 ?? "Choose").lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 13)).padding(.horizontal, 12).frame(width: width, height: 30)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.field)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(label).accessibilityValue(options.first { $0.0 == selection }?.1 ?? "")
    }
}

struct Segments<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button { selection = value } label: {
                    Text(title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
                        .padding(.horizontal, 11).frame(height: 26)
                        .foregroundStyle(on ? Color.brand : .primary)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.card : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(RoundedRectangle(cornerRadius: 9).fill(Color.field))
        .fixedSize().accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

struct Field: View {
    let prompt: String
    @Binding var text: String
    var secret = false
    var width: CGFloat? = 210
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if secret { SecureField(prompt, text: $text) } else { TextField(prompt, text: $text) }
        }
        .textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
        .padding(.horizontal, 12).frame(width: width, height: 30)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.field))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Color.brand : .clear, lineWidth: 1.5))
    }
}

struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(color.opacity(0.13)))
    }
}

struct Problem: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.bad)
        .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Color.bad.opacity(0.10)))
    }
}

/// A dialog in the app's own style.
struct Dialog<Content: View, Buttons: View>: View {
    let title: String
    var detail: String?
    var width: CGFloat = 480
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 18, weight: .semibold))
                if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            content
            HStack(spacing: 10) { Spacer(); buttons }
        }
        .padding(24).frame(width: width).background(Color.canvas)
        .background(LetsAppQuit())
    }
}

/// Draws its content at full size when there is room, and scales it down when there isn't.
struct ShrinkToFit<Content: View>: View {
    let alignment: Alignment
    @ViewBuilder var content: Content
    @State private var natural: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            content.fixedSize()
                .background(GeometryReader { c in
                    Color.clear.onAppear { natural = c.size.width }.onChange(of: c.size.width) { natural = c.size.width }
                })
                .scaleEffect(min(1, g.size.width / max(natural, 1)), anchor: alignment == .leading ? .leading : .center)
                .frame(width: g.size.width, height: g.size.height, alignment: alignment)
        }
        .frame(height: 20)
    }
}

/// macOS refuses to quit an app, or shut down, while one of its dialogs is open. This turns that off for the dialog it is in.
private struct LetsAppQuit: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() { window?.preventsApplicationTerminationWhenModal = false }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
