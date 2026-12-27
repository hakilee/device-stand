import DeviceStandCore
import SwiftUI

struct StandSegments<Choice: CaseIterable & Hashable>: View
where Choice.AllCases: RandomAccessCollection {
  let title: String
  @Binding var selection: Choice
  var navigation = false
  let label: (Choice) -> String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var indicator

  var body: some View {
    if #available(macOS 26, *), navigation {
      navigationPicker
    } else {
      picker
        .pickerStyle(.segmented)
        .buttonBorderShape(.capsule)
    }
  }

  @available(macOS 26, *)
  @ViewBuilder private var navigationPicker: some View {
    #if compiler(>=6.4)
      if #available(macOS 27, *) {
        picker
          .pickerStyle(.tabs)
          .buttonBorderShape(.capsule)
      } else {
        glassPicker
      }
    #else
      glassPicker
    #endif
  }

  @available(macOS 26, *)
  private var glassPicker: some View {
    HStack(spacing: StandDesign.Space.caption) {
      ForEach(Choice.allCases, id: \.self) { choice in
        Button {
          selection = choice
        } label: {
          Text(label(choice))
            .font(StandDesign.TypeStyle.label)
            .padding(.horizontal, StandDesign.Space.row)
            .padding(.vertical, StandDesign.Space.related)
            .background {
              if selection == choice {
                Capsule()
                  .fill(StandDesign.ink.opacity(0.12))
                  .matchedGeometryEffect(id: "selection", in: indicator)
                  .transition(.identity)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == choice ? .isSelected : [])
      }
    }
    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: selection)
    .padding(StandDesign.Space.tight)
    .glassEffect(.regular, in: .capsule)
    .fixedSize()
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
  }

  private var picker: some View {
    Picker(title, selection: $selection) {
      ForEach(Choice.allCases, id: \.self) { choice in
        Text(label(choice)).tag(choice)
      }
    }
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
  @Environment(\.appLanguage) private var lang
  let label: String
  @Binding var input: NumberInput
  let unit: String?

  var body: some View {
    HStack(spacing: StandDesign.Space.tight) {
      TextField(label, text: $input.text, prompt: Text(lang("Number")))
        .multilineTextAlignment(.trailing)
        .frame(width: StandDesign.Layout.number)
      Stepper(label, value: $input.step, in: input.range)
      if let unit { Text(unit).padding(.leading, StandDesign.Space.tight) }
    }
    .labelsHidden()
    .fixedSize()
  }
}
