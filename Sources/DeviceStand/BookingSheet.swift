import DeviceStandCore
import SwiftUI

struct BookingSheet: View {
  let model: Dashboard
  let onSubmitted: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var failure: String?
  @State private var destination: String
  @State private var owner = "직접 사용"
  @State private var minutes = NumberInput(Order.defaultMinutes, in: Order.minuteRange)
  @FocusState private var editingOwner: Bool

  init(
    model: Dashboard,
    initial: String?,
    onSubmitted: @escaping () -> Void
  ) {
    self.model = model
    self.onSubmitted = onSubmitted
    _destination = State(
      initialValue: initial ?? model.board.inventory.devices.first?.platform.rawValue ?? "ios"
    )
  }

  private var devices: [Device] { model.board.inventory.devices }
  private var device: Device? { devices.first { $0.key == destination } }
  private var platform: Platform? { device?.platform ?? Platform(rawValue: destination) }

  private var shouldWait: Bool {
    guard let platform else { return false }
    if model.board.availableSlots(platform) == 0 { return true }
    guard let device else { return false }
    return device.blocker != nil || model.board.holder(of: device) != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: StandDesign.Space.field) {
      Text("기기 예약").standHeading(.h1, font: StandDesign.TypeStyle.sheet)
      Form {
        let picker = Picker("기기", selection: $destination) {
          ForEach(Platform.allCases, id: \.self) { platform in
            Text("사용 가능한 첫 \(platform.title) 기기").tag(platform.rawValue)
          }
          Divider()
          ForEach(devices, id: \.key) { device in
            let suffix = device.platform == .ios ? String(device.id.prefix(8)) : device.id
            let name = device.name.standLabel
            Text(device.name == suffix ? name : "\(name) — \(suffix)").tag(device.key)
          }
          if platform == nil {
            Text("기기를 다시 선택하세요")
              .tag(destination)
              .disabled(true)
          }
        }
        .pickerStyle(.menu)
        if #available(macOS 26, *) {
          picker.buttonSizing(.flexible)
        } else {
          picker
        }

        TextField("작업 이름", text: $owner, prompt: Text("예: 결제 화면 확인"))
          .focused($editingOwner)

        LabeledContent("사용 시간") {
          VStack(alignment: .leading, spacing: StandDesign.Space.related) {
            HStack(spacing: StandDesign.Space.related) {
              ControlGroup {
                ForEach([5, 15, 30, 60], id: \.self) { value in
                  Button("\(value)분") { minutes.text = String(value) }
                }
              }
              Spacer(minLength: 0)
              NumberField(label: "사용 시간", input: $minutes, unit: "분")
            }
            let guidance =
              if let platform, model.board.settings.limit(platform) == 0 {
                Text("\(platform.title) 신규 배정이 중지되어 있습니다. 상한이 변경될 때까지 최대 30분 기다립니다.")
              } else if device != nil {
                Text("지정한 기기만 최대 30분 기다립니다. 배정된 시점부터 사용 시간이 시작됩니다.")
              } else {
                Text("빈 기기가 없으면 상한 안에서 새로 만듭니다. 최대 30분 기다리며, 사용 시간은 배정 시점부터 계산합니다.")
              }
            if minutes.value == nil {
              ZStack(alignment: .topLeading) {
                guidance
                  .standNote()
                  .hidden()
                Text("사용 시간은 1~1440 사이의 정수로 입력하세요.").standNote(color: StandDesign.alert)
              }
            } else {
              guidance
                .standNote()
            }
          }
        }
      }
      .formStyle(.columns)
      if let failure {
        Label(failure.standLabel, systemImage: "exclamationmark.circle")
          .font(StandDesign.TypeStyle.note)
          .foregroundStyle(StandDesign.alert)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .scenePadding()
    .frame(width: StandDesign.Layout.sheetWidth)
    .defaultFocus($editingOwner, true)
    .disabled(model.saving)
    .interactiveDismissDisabled(model.saving)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("취소", role: .cancel) {
          if !model.saving { dismiss() }
        }
        .keyboardShortcut(.cancelAction)
        .disabled(model.saving)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(shouldWait ? "대기 신청" : "예약 요청") {
          guard let platform, let minutes = minutes.value else { return }
          var order = Order(platform, device: device?.key, owner: owner, source: .app)
          order.duration = minutes * 60
          Task { [order] in
            let submitted = await model.submit(onFailure: { failure = $0 }) {
              _ = try Stand.join(order)
            }
            if submitted {
              onSubmitted()
              dismiss()
            }
          }
        }
        .tint(StandDesign.ink)
        .keyboardShortcut(.defaultAction)
        .disabled(
          model.saving || minutes.value == nil || platform == nil
            || owner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
      }
    }
  }
}
