import AppKit
import DeviceStandCore
import SwiftUI

@MainActor @Observable
final class Dashboard {
  private(set) var hosts: [RemoteHost]
  let hostConfigurationError: String?
  var hostId = Dashboard.allHosts
  private var boards: [String: Board] = [:]
  private var failures: [String: String] = [:]
  private var revision = 0
  private(set) var refreshing = false
  private(set) var saving = false
  var error: String?

  static let allHosts = "all"
  var showingAllHosts: Bool { hostId == Self.allHosts }
  var host: RemoteHost? { hosts.first { $0.hostId == hostId } }
  var board: Board { scope(for: showingAllHosts ? "local" : hostId).board }
  var loading: Bool {
    showingAllHosts ? boards.isEmpty && failures.isEmpty : scope(for: hostId).loading
  }
  var offline: String? { failures[hostId] }

  struct DeviceScope: Identifiable {
    let id: String
    let remote: RemoteHost?
    let board: Board
    let offline: String?
    let loading: Bool

    var name: String { remote?.name ?? RemoteHost.localName }
    var platforms: [Platform] {
      guard remote != nil else { return Platform.allCases }
      return board.inventory.devices.contains(where: { $0.platform == .ios })
        ? Platform.allCases : [.android]
    }
  }

  var deviceScopes: [DeviceScope] {
    let ids = showingAllHosts ? ["local"] + hosts.map(\.hostId) : [hostId]
    return ids.map(scope(for:))
  }

  var queueCounts: (waiting: Int, running: Int) {
    deviceScopes.reduce(into: (waiting: 0, running: 0)) { total, scope in
      guard scope.offline == nil else { return }
      for request in scope.board.requests {
        if request.reservation == nil { total.waiting += 1 } else { total.running += 1 }
      }
    }
  }

  func scope(for id: String) -> DeviceScope {
    DeviceScope(
      id: id,
      remote: hosts.first { $0.hostId == id },
      board: boards[id] ?? Board(),
      offline: failures[id],
      loading: boards[id] == nil && failures[id] == nil
    )
  }

  init() {
    do {
      hosts = try RemoteHost.registered()
      hostConfigurationError = nil
    } catch {
      hosts = []
      hostConfigurationError = error.localizedDescription
    }
    Task {
      while !Task.isCancelled {
        await refresh()
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  func refresh(force: Bool = false) async {
    guard !refreshing, !saving else { return }
    refreshing = true
    defer { refreshing = false }
    let generation = revision
    await withTaskGroup(of: (String, Result<Board, Error>).self) { group in
      for host in [RemoteHost?.none] + hosts.map(Optional.some) {
        group.addTask(priority: .utility) {
          let next = Result {
            try RemoteHost.$current.withValue(host) {
              try Stand.status(refresh: force, serveApp: true)
            }
          }
          return (host?.hostId ?? "local", next)
        }
      }
      for await (id, result) in group where generation == revision {
        switch result {
        case .success(let board): publish(board, for: id)
        case .failure(let error): failures[id] = error.localizedDescription
        }
      }
    }
  }

  private func publish(_ next: Board, for id: String) {
    failures[id] = nil
    guard next != boards[id] else { return }
    if let previous = boards[id],
      previous.waiting.contains(where: { ticket in
        ticket.source == .app
          && next.requests.contains { $0.id == ticket.id && $0.reservation != nil }
      })
    {
      NSSound(named: "Glass")?.play()
      NSApp.requestUserAttention(.informationalRequest)
    }
    boards[id] = next
  }

  func saveHost(editing previous: RemoteHost?, alias: String, name: String, deviceHostID: String)
    async throws
  {
    let host =
      try await Task.detached {
        try RemoteHost.save(editing: previous, alias: alias, name: name, deviceHostID: deviceHostID)
      }
      .value
    revision += 1
    hosts.removeAll { $0.hostId == host.hostId }
    hosts.append(host)
    hosts.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    await refresh(force: true)
  }

  func removeHost(_ host: RemoteHost) async {
    guard !saving else { return }
    saving = true
    defer { saving = false }
    do {
      try await Task.detached { try host.remove() }.value
      revision += 1
      hosts.removeAll { $0.hostId == host.hostId }
      boards[host.hostId] = nil
      failures[host.hostId] = nil
      if hostId == host.hostId { hostId = Self.allHosts }
    } catch {
      self.error = error.localizedDescription
    }
  }

  func submit(
    hostId target: String? = nil,
    onFailure: ((String) -> Void)? = nil,
    _ action: @escaping @Sendable () throws -> Void
  ) async -> Bool {
    guard !saving else { return false }
    saving = true
    revision += 1
    defer { saving = false }
    let host = scope(for: target ?? (showingAllHosts ? "local" : hostId)).remote
    do {
      let next =
        try await Task.detached {
          try RemoteHost.$current.withValue(host) {
            try action()
            return try Stand.status(serveApp: true)
          }
        }
        .value
      publish(next, for: host?.hostId ?? "local")
      return true
    } catch {
      if let onFailure {
        onFailure(error.localizedDescription)
      } else {
        self.error = error.localizedDescription
      }
      return false
    }
  }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct DeviceStandApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var dashboard = Dashboard()
  @State private var page = StandWindow.Page.devices(nil)
  @State private var booking: StandWindow.Booking?
  @AppStorage("showInMenuBar") private var showInMenuBar = true
  @AppStorage(AppLanguage.preferenceKey) private var selection: AppLanguage?
  @State private var systemLanguage = AppLanguage.preferred(Locale.preferredLanguages)
  @Environment(\.openWindow) private var openWindow

  private func showSettings() {
    page = .settings
    openWindow(id: "dashboard")
    NSApp.activate(ignoringOtherApps: true)
  }

  var body: some Scene {
    let lang = selection ?? systemLanguage
    Window("DeviceStand", id: "dashboard") {
      StandWindow(
        model: dashboard,
        page: $page,
        booking: $booking,
        showInMenuBar: $showInMenuBar
      )
      .environment(\.appLanguage, lang)
      .environment(\.locale, selection?.locale ?? .autoupdatingCurrent)
      .onReceive(
        NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
      ) { _ in
        systemLanguage = AppLanguage.preferred(Locale.preferredLanguages)
      }
      .frame(
        minWidth: StandDesign.Layout.minimumWindow.width,
        minHeight: StandDesign.Layout.minimumWindow.height
      )
    }
    .defaultSize(StandDesign.Layout.defaultWindow)
    .windowToolbarStyle(.unified(showsTitle: false))
    .commands {
      CommandGroup(replacing: .newItem) {
        Button(lang("New Reservation") + "…") {
          openWindow(id: "dashboard")
          booking = StandWindow.Booking()
        }
        .keyboardShortcut("n")
        .disabled(booking != nil || dashboard.loading || dashboard.offline != nil)
      }
      CommandGroup(replacing: .appSettings) {
        Button(lang("Settings") + "…", action: showSettings)
          .keyboardShortcut(",")
          .disabled(booking != nil)
      }
    }

    let counts = dashboard.queueCounts
    let summary =
      lang("Waiting: \(counts.waiting)") + " · " + lang("In Use") + ": " + String(counts.running)
    MenuBarExtra(isInserted: $showInMenuBar) {
      StandMenu(
        dashboard: dashboard,
        summary: summary,
        bookingOpen: booking != nil,
        showSettings: showSettings
      )
      .environment(\.appLanguage, lang)
      .environment(\.locale, selection?.locale ?? .autoupdatingCurrent)
    } label: {
      Image(nsImage: RelayMark.menuIcon(waiting: counts.waiting, running: counts.running))
        .renderingMode(.template)
        .accessibilityLabel("DeviceStand, " + summary)
    }
  }
}

private struct StandMenu: View {
  @Environment(\.appLanguage) private var lang
  let dashboard: Dashboard
  let summary: String
  let bookingOpen: Bool
  let showSettings: () -> Void
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button(lang("Open DeviceStand")) {
      openWindow(id: "dashboard")
      NSApp.activate(ignoringOtherApps: true)
    }
    .keyboardShortcut("1")
    Divider()
    if let error = dashboard.offline { Text(error.standLabel) }
    ForEach(dashboard.board.inventory.devices, id: \.key) { device in
      let status =
        if let holder = dashboard.board.holder(of: device) {
          holder.owner
        } else if let usage = device.usage {
          usage.title(lang)
        } else if let owner = device.externalOwner {
          owner.standLabel
        } else if device.blocker != nil {
          lang("Needs attention")
        } else {
          dashboard.board.availableSlots(device.platform) > 0 ? lang("Available") : lang("At limit")
        }
      Text("\(device.name.standLabel): \(status)")
    }
    Text(summary)
    if !dashboard.showingAllHosts { Text(dashboard.board.settings.policy.title(in: lang)) }
    Divider()
    Button(lang("Refresh")) { Task { await dashboard.refresh(force: true) } }
      .keyboardShortcut("r")
    Button(lang("Settings") + "…", action: showSettings)
      .keyboardShortcut(",")
      .disabled(bookingOpen)
    Button(lang("Quit DeviceStand")) { NSApp.terminate(nil) }
      .keyboardShortcut("q")
  }
}
