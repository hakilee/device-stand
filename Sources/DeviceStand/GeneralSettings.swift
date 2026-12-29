import DeviceStandCore
import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
  @Environment(\.appLanguage) private var lang
  @AppStorage(AppLanguage.preferenceKey) private var selection: AppLanguage?
  @AppStorage(UsageState.preferenceKey) private var idleMinutes = UsageState.defaultMinutes
  @State private var idleDraft: NumberInput?
  @FocusState private var editingIdle: Bool
  @Binding var showInMenuBar: Bool
  @Environment(\.scenePhase) private var phase
  @State private var status = SMAppService.Status.notRegistered
  @State private var error: String?

  private var launchAtLogin: Binding<Bool> {
    Binding(
      get: { status == .enabled },
      set: { enabled in
        error = nil
        if enabled && status == .requiresApproval {
          SMAppService.openSystemSettingsLoginItems()
          return
        }
        do {
          if enabled {
            try SMAppService.mainApp.register()
          } else {
            try SMAppService.mainApp.unregister()
          }
        } catch {
          self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
      }
    )
  }

  var body: some View {
    StandCard(title: lang("Startup and Display")) {
      HStack(spacing: StandDesign.Space.related) {
        RowLabel(
          symbol: "globe",
          title: lang("Language"),
          detail: lang("Applies to the app and the CLI.")
        )
        Picker(lang("Language"), selection: $selection) {
          Text(lang("System Default")).tag(AppLanguage?.none)
          Divider()
          ForEach(AppLanguage.allCases, id: \.self) { language in
            Text(verbatim: language.name).tag(Optional(language))
          }
        }
        .pickerStyle(.menu)
        .buttonBorderShape(.capsule)
        .labelsHidden()
        .fixedSize()
      }
      .modifier(ListRow(first: true))

      HStack(spacing: StandDesign.Space.related) {
        RowLabel(
          symbol: "timer",
          title: lang("Idle timeout"),
          detail: idleDraft != nil && idleDraft?.value == nil
            ? lang(
              "Enter a whole number from \(UsageState.range.lowerBound) to \(UsageState.range.upperBound)."
            )
            : lang("Allow reassignment after inactivity. Reservations and locks stay protected.")
        )
        NumberField(
          label: lang("Idle timeout"),
          input: Binding(
            get: { idleDraft ?? NumberInput(idleMinutes, in: UsageState.range) },
            set: { input in
              if !editingIdle, let value = input.value {
                idleMinutes = value
              } else {
                idleDraft = input
              }
            }
          ),
          unit: lang("min")
        )
        .focused($editingIdle)
        .onSubmit { editingIdle = false }
        .onChange(of: editingIdle) {
          if !editingIdle {
            if let value = idleDraft?.value { idleMinutes = value }
            idleDraft = nil
          }
        }
      }
      .modifier(ListRow(first: false))

      Toggle(isOn: launchAtLogin) {
        RowLabel(
          symbol: "power",
          title: lang("Open at Login"),
          detail: status == .requiresApproval
            ? lang("Allow DeviceStand in Login Items in System Settings.")
            : lang("Open DeviceStand when you log in to your Mac."),
          detailColor: status == .requiresApproval ? StandDesign.busy : StandDesign.muted
        )
      }
      .accessibilityLabel(lang("Open at Login"))
      .modifier(ListRow(first: false))

      if status == .requiresApproval || error != nil {
        VStack(alignment: .leading, spacing: StandDesign.Space.related) {
          if let error { Text(error).standNote(color: StandDesign.alert) }
          Button(lang("Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, StandDesign.Layout.icon + StandDesign.Layout.iconGap)
        .padding(.bottom, StandDesign.Space.related)
      }

      Toggle(isOn: $showInMenuBar) {
        RowLabel(
          symbol: "menubar.rectangle",
          title: lang("Show in Menu Bar"),
          detail: showInMenuBar
            ? lang("Check devices and the queue in the menu bar.")
            : lang("You can still open the app from the Dock.")
        )
      }
      .accessibilityLabel(lang("Show in Menu Bar"))
      .modifier(ListRow(first: false))
    }
    .toggleStyle(.switch)
    .onChange(of: phase, initial: true) {
      status = SMAppService.mainApp.status
      if phase == .active { error = nil }
    }
  }
}
