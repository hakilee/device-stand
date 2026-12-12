import SwiftUI

struct StandSegments<Choice: CaseIterable & Hashable>: View
where Choice.AllCases: RandomAccessCollection {
  let title: LocalizedStringKey
  @Binding var selection: Choice
  let label: KeyPath<Choice, String>

  var body: some View {
    Picker(title, selection: $selection) {
      ForEach(Choice.allCases, id: \.self) { choice in
        Text(choice[keyPath: label]).tag(choice)
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .fixedSize()
  }
}

struct GlassAction: ViewModifier {
  var primary = false

  func body(content: Content) -> some View {
    if #available(macOS 26, *) {
      if primary {
        content
          .buttonStyle(.glassProminent)
          .tint(StandDesign.ink)
      } else {
        content
          .buttonStyle(.glass)
      }
    } else if primary {
      content
        .buttonStyle(.borderedProminent)
        .tint(StandDesign.ink)
    } else {
      content
    }
  }
}

struct NumberInput: Equatable {
  var text: String
  let range: ClosedRange<Int>

  init(_ value: Int, in range: ClosedRange<Int>) {
    text = String(value)
    self.range = range
  }

  var value: Int? {
    guard let number = Int(text), range.contains(number) else { return nil }
    return number
  }

  fileprivate var step: Int {
    get { min(range.upperBound, max(range.lowerBound, Int(text) ?? range.lowerBound)) }
    set { text = String(value == nil ? step : newValue) }
  }
}

struct NumberField: View {
  let label: String
  @Binding var input: NumberInput
  let unit: String

  var body: some View {
    HStack(spacing: StandDesign.Space.tight) {
      TextField(label, text: $input.text, prompt: Text("숫자"))
        .multilineTextAlignment(.trailing)
        .frame(width: StandDesign.Layout.number)
      Stepper(label, value: $input.step, in: input.range)
      Text(unit).padding(.leading, StandDesign.Space.tight)
    }
    .labelsHidden()
    .fixedSize()
  }
}
