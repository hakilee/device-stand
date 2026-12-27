import DeviceStandCore
import SwiftUI

struct SSHHostSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.appLanguage) private var lang
  let model: Dashboard
  let host: RemoteHost?

  @State private var alias: String
  @State private var name: String
  @State private var deviceHostID: String
  @State private var integrationExpanded: Bool
  @State private var failure: String?
  @State private var connecting = false

  init(model: Dashboard, host: RemoteHost?) {
    self.model = model
    self.host = host
    _alias = State(initialValue: host?.sshAlias ?? "")
    _name = State(initialValue: host.flatMap { $0.name == $0.sshAlias ? nil : $0.name } ?? "")
    _deviceHostID = State(initialValue: host?.t3HostId ?? "")
    _integrationExpanded = State(initialValue: host?.t3HostId != nil)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: StandDesign.Space.field) {
      Text(host == nil ? lang("Add SSH Host") : lang("Edit SSH Host"))
        .standHeading(.h1, font: StandDesign.TypeStyle.sheet)
      Form {
        TextField(lang("SSH alias or hostname"), text: $alias)
        TextField(lang("Display name (optional)"), text: $name)
        DisclosureGroup(lang("T3 Code integration (optional)"), isExpanded: $integrationExpanded) {
          TextField(lang("T3 device host ID"), text: $deviceHostID)
        }
      }
      .formStyle(.columns)
      .disabled(connecting)
      Text(lang("Use an existing SSH connection. No T3 account or host ID is required."))
        .standNote()
      if let failure {
        Label(failure.standLabel, systemImage: "exclamationmark.circle")
          .font(StandDesign.TypeStyle.note)
          .foregroundStyle(StandDesign.alert)
      }
      if connecting { ProgressView().controlSize(.small) }
    }
    .scenePadding()
    .frame(width: StandDesign.Layout.sheetWidth)
    .interactiveDismissDisabled(connecting)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(lang("Cancel"), role: .cancel) { dismiss() }
          .disabled(connecting)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(host == nil ? lang("Connect") : lang("Save")) {
          connecting = true
          failure = nil
          Task {
            defer { connecting = false }
            do {
              try await model.saveHost(
                editing: host,
                alias: alias.trimmingCharacters(in: .whitespacesAndNewlines),
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                deviceHostID: deviceHostID.trimmingCharacters(in: .whitespacesAndNewlines)
              )
              dismiss()
            } catch {
              failure = error.localizedDescription
            }
          }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(connecting || alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }
}
