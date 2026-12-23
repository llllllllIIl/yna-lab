import SwiftUI

/// Six boxes, one field: the code can be typed, pasted or dictated.
struct CodeBoxes: View {
    @Binding var code: String
    let isWrong: Bool
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        let digits = Array(code)
        HStack(spacing: 9) {
            ForEach(0..<6, id: \.self) { i in
                box(i < digits.count ? String(digits[i]) : "", isCurrent: isFocused.wrappedValue && i == min(digits.count, 5))
            }
        }
        .accessibilityHidden(true)
        .overlay {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(isFocused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .accessibilityLabel("Codice di 6 cifre")
                .accessibilityIdentifier("code")
        }
        .animation(.easeOut(duration: 0.12), value: code)
    }

    private func box(_ digit: String, isCurrent: Bool) -> some View {
        let border = isWrong ? Theme.red : isCurrent ? Theme.neon : digit.isEmpty ? Theme.keyEdge : Theme.liveEdge
        return ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.key).fill(Theme.deep)
            RoundedRectangle(cornerRadius: Theme.Radius.key).strokeBorder(border, lineWidth: isCurrent || isWrong ? 1.5 : 1)
            if digit.isEmpty, isCurrent {
                Capsule().fill(Theme.light).frame(width: 2.2, height: 26).glow(radius: 7)
            } else {
                Text(digit).type(.numeral(28)).foregroundStyle(isWrong ? Theme.redText : Theme.text)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .glow(opacity: isCurrent ? 0.4 : 0)
    }
}
