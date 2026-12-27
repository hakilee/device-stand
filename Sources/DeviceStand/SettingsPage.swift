import DeviceStandCore
import SwiftUI

struct SettingsPage: View {
  enum Tab: CaseIterable {
    case general, devices, queue, connections

    func title(in lang: AppLanguage) -> String {
      switch self {
      case .general: lang("General")
      case .devices: lang("Devices")
      case .queue: lang("Queue")
      case .connections: lang("Connections")
      }
    }

    func subtitle(in lang: AppLanguage) -> String {
      switch self {
      case .general: lang("Changes take effect immediately on this Mac.")
      case .devices: lang("The app and CLI share the same device limits.")
      case .queue: lang("Choose which task gets the next available device.")
      case .connections: lang("Manage remote device hosts over SSH.")
      }
    }
  }

  struct Editor {
    var tab = Tab.general
    var iosLimit: NumberInput?
    var androidLimit: NumberInput?
    var policy: QueuePolicy?
    var agingMinutes: NumberInput?
    var maxBypasses: NumberInput?

    func apply(to settings: inout PoolSettings) {
      switch tab {
      case .general, .connections: break
      case .devices:
        if let limit = iosLimit?.value { settings.iosLimit = limit }
        if let limit = androidLimit?.value { settings.androidLimit = limit }
      case .queue:
        if let policy { settings.policy = policy }
        if let minutes = agingMinutes?.value { settings.agingMinutes = minutes }
        if let bypasses = maxBypasses?.value { settings.maxBypasses = bypasses }
      }
    }

    mutating func discard(_ tab: Tab) {
      switch tab {
      case .general, .connections: break
      case .devices:
        iosLimit = nil
        androidLimit = nil
      case .queue:
        policy = nil
        agingMinutes = nil
        maxBypasses = nil
      }
    }
  }

  @Environment(\.appLanguage) private var lang
  let model: Dashboard
  @Binding var editor: Editor
  @Binding var showInMenuBar: Bool
  private struct ConnectionEditor: Identifiable {
    let id = UUID()
    var host: RemoteHost?
  }

  @State private var connectionEditor: ConnectionEditor?
  @State private var removingHost: RemoteHost?

  private var scope: Dashboard.DeviceScope { model.scope(for: "local") }
  private var settings: PoolSettings { scope.board.settings }

  var body: some View {
    if editor.tab == .general {
      GeneralSettings(showInMenuBar: $showInMenuBar)
    } else if editor.tab == .connections {
      connections
    } else if let error = scope.offline {
      Text(error.standLabel).standNote(color: StandDesign.alert)
    } else if scope.loading {
      ProgressView().frame(maxWidth: .infinity)
    } else {
      VStack(alignment: .leading, spacing: StandDesign.Layout.cardGap) {
        if editor.tab == .devices { devices } else { queue }
      }
      .disabled(model.saving)
    }
  }

  private var connections: some View {
    StandCard(title: lang("SSH Hosts")) {
      Button(lang("Add SSH Host"), systemImage: "plus") {
        connectionEditor = ConnectionEditor()
      }
      .disabled(model.saving)
    } content: {
      if let failure = model.hostConfigurationError {
        Text(failure.standLabel).standNote(color: StandDesign.alert)
      }
      if model.hosts.isEmpty { EmptyRow(message: lang("No SSH hosts connected.")) }
      ForEach(model.hosts, id: \.hostId) { host in
        let remote = model.scope(for: host.hostId)
        HStack {
          RowLabel(
            symbol: "network",
            title: host.name,
            detail: host.sshAlias == host.name ? "" : host.sshAlias
          )
          if remote.loading {
            ProgressView().controlSize(.small)
          } else if let error = remote.offline {
            Label(error.standLabel, systemImage: "exclamationmark.triangle")
              .foregroundStyle(StandDesign.alert)
          } else {
            StandBadge(text: lang("Registered: \(remote.board.inventory.devices.count)"))
          }
          Button(lang("Edit SSH Host"), systemImage: "pencil") {
            connectionEditor = ConnectionEditor(host: host)
          }
          .labelStyle(.iconOnly)
          .buttonBorderShape(.circle)
          .modifier(GlassAction())
          .help(lang("Edit SSH Host"))
          Button(lang("Remove SSH Host"), systemImage: "trash") { removingHost = host }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .modifier(GlassAction())
            .help(lang("Remove SSH Host"))
        }
        .disabled(model.saving)
        .modifier(ListRow(first: host.hostId == model.hosts.first?.hostId))
      }
    }
    .sheet(item: $connectionEditor) { SSHHostSheet(model: model, host: $0.host) }
    .confirmationDialog(
      lang("Remove SSH Host"),
      isPresented: Binding(
        get: { removingHost != nil },
        set: { if !$0 { removingHost = nil } }
      ),
      titleVisibility: .visible,
      presenting: removingHost
    ) { host in
      Button(lang("Remove"), role: .destructive) { Task { await model.removeHost(host) } }
      Button(lang("Cancel"), role: .cancel) {}
    } message: { _ in
      Text(
        lang("Only the DeviceStand connection is removed. Remote devices and their data are kept.")
      )
    }
  }

  private var devices: some View {
    let ios = number($editor.iosLimit, saved: settings.iosLimit, in: 0...Int.max)
    let android = number($editor.androidLimit, saved: settings.androidLimit, in: 0...Int.max)
    return Group {
      StandCard(title: lang("Device Limits")) {
        count(
          lang("iOS Simulators"),
          symbol: Platform.ios.symbol,
          input: ios,
          unit: lang.deviceUnit,
          detail: lang("Registered: \(scope.board.deviceCount(.ios))")
        )
        .modifier(ListRow(first: true))
        count(
          lang("Android Emulators"),
          symbol: Platform.android.symbol,
          input: android,
          unit: lang.deviceUnit,
          detail: lang("Registered: \(scope.board.deviceCount(.android))")
        )
        .modifier(ListRow(first: false))
        Text(
          lang(
            "Powered-off devices count toward the limit. Set it to 0 to pause new assignments without affecting existing devices or reservations. New iOS simulators start automatically once for registration."
          )
        )
        .standNote()
        .padding(.vertical, StandDesign.Space.related)
      }
      actions(
        changed: editor.iosLimit != nil || editor.androidLimit != nil,
        valid: ios.wrappedValue.value != nil && android.wrappedValue.value != nil
      ) {
        let defaults = PoolSettings()
        ios.wrappedValue.text = String(defaults.iosLimit)
        android.wrappedValue.text = String(defaults.androidLimit)
      }
    }
  }

  private var queue: some View {
    let policy = Binding(
      get: { editor.policy ?? settings.policy },
      set: { editor.policy = $0 == settings.policy ? nil : $0 }
    )
    let minutes = number(
      $editor.agingMinutes,
      saved: settings.agingMinutes,
      in: PoolSettings.agingRange
    )
    let bypasses = number($editor.maxBypasses, saved: settings.maxBypasses, in: 1...Int.max)
    let balanced = policy.wrappedValue == .balanced
    return Group {
      StandCard(title: lang("Scheduling")) {
        HStack(spacing: StandDesign.Space.related) {
          RowLabel(
            symbol: "arrow.up.arrow.down",
            title: lang("Priority"),
            detail: balanced
              ? lang("Shorter tasks go first.") : lang("Requests are handled in order.")
          )
          StandSegments(title: lang("Scheduling"), selection: policy) { $0.title(in: lang) }
        }
        .modifier(ListRow(first: true))
        if balanced {
          count(
            lang("Wait threshold"),
            symbol: "clock",
            input: minutes,
            unit: lang("min"),
            detail: lang("Tasks get priority after this wait.")
          )
          .modifier(ListRow(first: false))
          count(
            lang("Maximum skips"),
            symbol: "arrow.turn.up.right",
            input: bypasses,
            unit: lang.skipUnit,
            detail: lang("How often a newer task can go first.")
          )
          .modifier(ListRow(first: false))
          Text(
            lang(
              "Once either threshold is reached, the task gets priority. Priority tasks run in the order they arrived."
            )
          )
          .standNote()
          .padding(.vertical, StandDesign.Space.related)
        }
      }
      actions(
        changed: editor.policy != nil || editor.agingMinutes != nil || editor.maxBypasses != nil,
        valid: !balanced
          || (minutes.wrappedValue.value != nil && bypasses.wrappedValue.value != nil)
      ) {
        let defaults = PoolSettings()
        policy.wrappedValue = defaults.policy
        minutes.wrappedValue.text = String(defaults.agingMinutes)
        bypasses.wrappedValue.text = String(defaults.maxBypasses)
      }
    }
  }

  private func number(
    _ edit: Binding<NumberInput?>,
    saved: Int,
    in range: ClosedRange<Int>
  ) -> Binding<NumberInput> {
    let original = NumberInput(saved, in: range)
    return Binding(
      get: { edit.wrappedValue ?? original },
      set: { edit.wrappedValue = $0 == original ? nil : $0 }
    )
  }

  private func count(
    _ title: String,
    symbol: String,
    input: Binding<NumberInput>,
    unit: String?,
    detail: String
  ) -> some View {
    let range = input.wrappedValue.range
    let invalid = input.wrappedValue.value == nil
    let error =
      range.upperBound == Int.max
      ? lang("Enter a whole number of at least \(range.lowerBound).")
      : lang("Enter a whole number from \(range.lowerBound) to \(range.upperBound).")
    return HStack(spacing: StandDesign.Space.related) {
      RowLabel(
        symbol: symbol,
        title: title,
        detail: invalid ? error : detail,
        detailColor: invalid ? StandDesign.alert : StandDesign.muted
      )
      NumberField(label: title, input: input, unit: unit)
    }
  }

  private func actions(changed: Bool, valid: Bool, restore: @escaping () -> Void) -> some View {
    HStack(spacing: StandDesign.Space.related) {
      Button(lang("Restore Defaults"), action: restore)
      Spacer()
      if changed {
        Button(lang("Revert")) { editor.discard(editor.tab) }
      }
      Button(lang("Save")) {
        Task { [draft = editor] in
          let saved = await model.submit(hostId: "local") {
            try Stand.configure(draft.apply)
          }
          if saved { editor.discard(draft.tab) }
        }
      }
      .buttonStyle(.borderedProminent)
      .tint(StandDesign.ink)
      .keyboardShortcut("s")
      .disabled(!valid || !changed)
    }
  }
}

extension AppLanguage {
  fileprivate var deviceUnit: String? {
    switch self {
    case .korean: "대"
    case .japanese, .simplifiedChinese: "台"
    case .traditionalChinese: "部"
    default: nil
    }
  }

  fileprivate var skipUnit: String? {
    switch self {
    case .korean: "회"
    case .japanese: "回"
    case .simplifiedChinese, .traditionalChinese: "次"
    default: nil
    }
  }
}
