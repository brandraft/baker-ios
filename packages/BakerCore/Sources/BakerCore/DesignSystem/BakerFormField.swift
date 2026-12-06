#if canImport(SwiftUI)
import SwiftUI

public struct BakerFormField: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @FocusState private var isFocused: Bool
    private let title: String
    @Binding private var text: String
    private let prompt: String
    private let unit: String?
    private let submit: SubmitLabel
    private let identifier: String?
    private let numeric: Bool

    public init(_ title: String, text: Binding<String>, prompt: String = "", unit: String? = nil,
                submitLabel: SubmitLabel = .done, accessibilityIdentifier: String? = nil) {
        self.init(title, text: text, prompt: prompt, unit: unit, submitLabel: submitLabel,
                  accessibilityIdentifier: accessibilityIdentifier, numeric: false)
    }

    init(_ title: String, text: Binding<String>, prompt: String = "", unit: String? = nil,
         submitLabel: SubmitLabel = .done, accessibilityIdentifier: String? = nil, numeric: Bool) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.unit = unit
        submit = submitLabel
        identifier = accessibilityIdentifier
        self.numeric = numeric
    }

    public var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        let placeholder = prompt.isEmpty ? (numeric ? "" : title) : prompt
        let compactNumeric = numeric && !stacked && prompt.count <= 4
        layout {
            Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            if compactNumeric { Spacer(minLength: 8) }
            HStack(spacing: 6) {
                TextField(title, text: $text, prompt: Text(placeholder).foregroundStyle(palette.ink3.color))
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .submitLabel(submit)
                    .frame(minWidth: numeric ? 56 : 80, maxWidth: compactNumeric ? 128 : .infinity)
                    .accessibilityLabel([title, unit].compactMap { $0 }.joined(separator: ", "))
                    .bakerIdentifier(identifier)
                if let unit { Text(unit).foregroundStyle(palette.ink2.color).fixedSize().accessibilityHidden(true) }
            }
            .bakerInputWell(focused: isFocused)
        }
        .bakerType(BakerType.body)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
}

public extension View {
    /// Subtle recessed input well so editable text/number fields read distinctly from static rows.
    func bakerInputWell(focused: Bool = false) -> some View {
        modifier(BakerInputWellModifier(focused: focused))
    }
}

private struct BakerInputWellModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let focused: Bool

    func body(content: Content) -> some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 36)
            .background(palette.paper2.color, in: shape)
            .overlay {
                shape.strokeBorder(focused ? palette.ink.color.opacity(0.65) : palette.ruleStrong.color,
                                   lineWidth: focused ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
    }
}

#if os(iOS)
public struct BakerNumberField: View {
    private let field: BakerFormField
    private let keyboardType: UIKeyboardType

    public init(_ title: String, text: Binding<String>, prompt: String = "", unit: String? = nil,
                keyboardType: UIKeyboardType = .decimalPad, submitLabel: SubmitLabel = .done,
                accessibilityIdentifier: String? = nil) {
        field = BakerFormField(title, text: text, prompt: prompt, unit: unit,
                               submitLabel: submitLabel, accessibilityIdentifier: accessibilityIdentifier, numeric: true)
        self.keyboardType = keyboardType
    }

    public var body: some View { field.keyboardType(keyboardType).monospacedDigit() }
}
#endif

public struct BakerFormSection<Content: View>: View {
    private let title: String
    private let footer: String?
    private let content: Content

    public init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BakerSectionHeader(title)
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .bakerGroupCard()
            if let footer { Text(footer).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
