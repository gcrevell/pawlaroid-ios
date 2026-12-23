import SatelliteNebula
import SwiftUI

struct FormField<Control: View, Accessory: View>: View {
    let label: String
    var isFocused: FocusState<Bool>.Binding
    let hasError: Bool
    @ViewBuilder let control: Control
    @ViewBuilder let accessory: Accessory

    init(
        _ label: String, isFocused: FocusState<Bool>.Binding, hasError: Bool = false,
        @ViewBuilder control: () -> Control, @ViewBuilder accessory: () -> Accessory
    ) {
        self.label = label
        self.isFocused = isFocused
        self.hasError = hasError
        self.control = control()
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.footnote.weight(.medium))
                    .foregroundStyle(hasError ? Color.stateError : isFocused.wrappedValue ? Self.focusedLabel : Color.textSecondary)
                    .accessibilityHidden(true)
                control.focused(isFocused).accessibilityLabel(label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory.padding(.leading, 8).padding(.trailing, -8)
        }
        .padding(.init(top: 6, leading: 14, bottom: 6, trailing: 14))
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(.primary.opacity(0.08), in: .rect(cornerRadius: 14))
        .overlay {
            if hasError || isFocused.wrappedValue {
                RoundedRectangle(cornerRadius: 14).strokeBorder(hasError ? Color.stateError : Color.accentColor, lineWidth: 2)
            }
        }
        .contentShape(.rect)
        .onTapGesture { isFocused.wrappedValue = true }
    }

    private static var focusedLabel: Color { Color(light: 0x7209B7, dark: 0xBAB8CC) }
}

extension FormField where Accessory == EmptyView {
    init(_ label: String, isFocused: FocusState<Bool>.Binding, hasError: Bool = false, @ViewBuilder control: () -> Control) {
        self.init(label, isFocused: isFocused, hasError: hasError, control: control) { EmptyView() }
    }
}

struct ClearButton: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        Button {
            text = ""
            isFocused.wrappedValue = true
        } label: {
            Image(systemName: "xmark.circle.fill").resizable().scaledToFit().frame(width: 20, height: 20).foregroundStyle(Color.textMuted)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear")
    }
}
