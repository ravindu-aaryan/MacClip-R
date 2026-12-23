import SwiftUI

struct SettingsNote: View {
    let text: String
    let isError: Bool

    init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(isError ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Number field plus stepper. Typing is a draft until Return or leaving the field: storing each keystroke
/// would shrink the history while the user is still typing "200". Only values inside `range` are stored.
struct SettingsNumberRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    @State private var draft = ""
    @FocusState private var focused: Bool

    init(title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                TextField(title, text: $draft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .focused($focused)
                    .onSubmit { commit() }
                Stepper(title, onIncrement: { change(by: step) }, onDecrement: { change(by: -step) })
                    .labelsHidden()
            }
        } label: {
            Text(title)
            Text("\(range.lowerBound) to \(range.upperBound)")
        }
        .onAppear { draft = String(value) }
        .onChange(of: value) { _, newValue in draft = String(newValue) }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commit() }
        }
    }

    private func commit() {
        let typed = draft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        if let number = Int(typed) { store(number) }
        draft = String(value)       // shows the limited value, or undoes text that is not a number
    }

    private func change(by amount: Int) {
        commit()
        store(value + amount)
        draft = String(value)
    }

    private func store(_ number: Int) {
        let limited = min(max(number, range.lowerBound), range.upperBound)
        if limited != value { value = limited }
    }
}
