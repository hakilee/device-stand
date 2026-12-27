import DeviceStandCore
import SwiftUI

struct BookingSheet: View {
  let model: Dashboard
  let onSubmitted: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.appLanguage) private var lang
  @State private var failure: String?
  @State private var hostId: String
  @State private var destination: String
  @State private var owner: String
  @State private var minutes = NumberInput(Order.defaultMinutes, in: Order.minuteRange)
  @FocusState private var editingOwner: Bool

  init(
    model: Dashboard,
    hostId: String?,
    initial: String?,
    defaultOwner: String,
    onSubmitted: @escaping () -> Void
  ) {
    self.model = model
    _owner = State(initialValue: defaultOwner)
    self.onSubmitted = onSubmitted
    let selectedHost = hostId ?? (model.showingAllHosts ? "local" : model.hostId)
    let scope = model.scope(for: selectedHost)
    _hostId = State(initialValue: selectedHost)
    _destination = State(
      initialValue: initial ?? scope.platforms.first?.rawValue ?? "android"
    )
  }

  private var scope: Dashboard.DeviceScope { model.scope(for: hostId) }
  private var devices: [Device] { scope.board.inventory.devices }
  private var device: Device? { devices.first { $0.key == destination } }
  private var platform: Platform? { device?.platform ?? Platform(rawValue: destination) }

  private var shouldWait: Bool {
    guard let platform else { return false }
    if scope.board.availableSlots(platform) == 0 { return true }
    guard let device else { return false }
    return device.blocker != nil || scope.board.holder(of: device) != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: StandDesign.Space.field) {
      Text(lang("Reserve a Device")).standHeading(.h1, font: StandDesign.TypeStyle.sheet)
      Form {
        if model.showingAllHosts {
          Picker(selection: $hostId) {
            ForEach(model.deviceScopes) { option in
              Text(option.name).tag(option.id)
            }
          } label: {
            Image(systemName: "network")
          }
          .onChange(of: hostId) {
            if !scope.platforms.contains(where: { $0.rawValue == destination }) {
              destination = scope.platforms.first?.rawValue ?? "android"
            }
          }
        }
        let picker = Picker(lang("Device"), selection: $destination) {
          ForEach(scope.platforms, id: \.self) { platform in
            Text(lang("First available \(platform.title) device")).tag(platform.rawValue)
          }
          Divider()
          ForEach(devices, id: \.key) { device in
            let suffix = device.platform == .ios ? String(device.id.prefix(8)) : device.id
            let name = device.name.standLabel
            Text(device.name == suffix ? name : "\(name) — \(suffix)").tag(device.key)
          }
          if platform == nil {
            Text(lang("Select a device again"))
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

        TextField(lang("Task name"), text: $owner, prompt: Text(lang("e.g. Test checkout")))
          .focused($editingOwner)

        LabeledContent {
          VStack(alignment: .leading, spacing: StandDesign.Space.related) {
            HStack(spacing: StandDesign.Space.related) {
              ControlGroup {
                ForEach([5, 15, 30, 60], id: \.self) { value in
                  Button(String(value)) { minutes.text = String(value) }
                    .accessibilityLabel(lang("\(value) min"))
                }
              }
              Spacer(minLength: 0)
              NumberField(label: lang("Duration"), input: $minutes, unit: lang("min"))
            }
            let guidance =
              if let platform, scope.board.settings.limit(platform) == 0 {
                Text(
                  lang(
                    "New \(platform.title) assignments are paused. Your request will wait up to 30 minutes for the limit to change."
                  )
                )
              } else if device != nil || model.host != nil {
                Text(
                  lang(
                    "Wait up to 30 minutes for this device only. Your time starts when it’s assigned."
                  )
                )
              } else {
                Text(
                  lang(
                    "If none are free, a device is created within the limit. The wait is up to 30 minutes. Your time starts when a device is assigned."
                  )
                )
              }
            if minutes.value == nil {
              ZStack(alignment: .topLeading) {
                guidance
                  .standNote()
                  .hidden()
                Text(
                  lang(
                    "Enter a whole number from \(Order.minuteRange.lowerBound) to \(Order.minuteRange.upperBound)."
                  )
                )
                .standNote(color: StandDesign.alert)
              }
            } else {
              guidance
                .standNote()
            }
          }
        } label: {
          Text(lang("Duration")).fixedSize()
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
        Button(lang("Cancel"), role: .cancel) {
          if !model.saving { dismiss() }
        }
        .keyboardShortcut(.cancelAction)
        .disabled(model.saving)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(shouldWait ? lang("Join Queue") : lang("Reserve")) {
          guard let platform, let minutes = minutes.value else { return }
          var order = Order(platform, device: device?.key, owner: owner, source: .app)
          order.duration = minutes * 60
          Task { [order, hostId] in
            let submitted = await model.submit(hostId: hostId, onFailure: { failure = $0 }) {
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
          model.saving || scope.loading || scope.offline != nil || minutes.value == nil
            || platform == nil
            || owner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
      }
    }
  }
}
