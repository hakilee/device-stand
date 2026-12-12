import AppKit
import DeviceStandCore
import SwiftUI

@MainActor @Observable
final class Dashboard {
  private(set) var board = Board()
  private(set) var loading = true
  private(set) var refreshing = false
  private(set) var saving = false
  var error: String?
  var offline: String?

  init() {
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
    defer {
      refreshing = false
      loading = false
    }
    do {
      let next =
        try await Task.detached(priority: .utility) {
          try Stand.status(refresh: force, serveApp: true)
        }
        .value
      if !saving { publish(next) }
    } catch {
      offline = error.localizedDescription
    }
  }

  private func publish(_ next: Board) {
    offline = nil
    guard next != board else { return }
    if board.waiting.contains(where: { ticket in
      ticket.source == .app
        && next.requests.contains { $0.id == ticket.id && $0.reservation != nil }
    }) {
      NSSound(named: "Glass")?.play()
      NSApp.requestUserAttention(.informationalRequest)
    }
    board = next
  }

  func submit(
    onFailure: ((String) -> Void)? = nil,
    _ action: @escaping @Sendable () throws -> Void
  ) async -> Bool {
    guard !saving else { return false }
    saving = true
    defer { saving = false }
    do {
      let next =
        try await Task.detached {
          try action()
          return try Stand.status(serveApp: true)
        }
        .value
      publish(next)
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

    MenuBarExtra(isInserted: $showInMenuBar) {
      StandMenu(dashboard: dashboard, bookingOpen: booking != nil, showSettings: showSettings)
        .environment(\.appLanguage, lang)
        .environment(\.locale, selection?.locale ?? .autoupdatingCurrent)
    } label: {
      Image(nsImage: RelayMark.menuIcon)
        .renderingMode(.template)
        .accessibilityLabel("DeviceStand")
    }
  }
}

private struct StandMenu: View {
  @Environment(\.appLanguage) private var lang
  let dashboard: Dashboard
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
        } else if let owner = device.externalOwner {
          owner.standLabel
        } else if device.blocker != nil {
          lang("Needs attention")
        } else {
          dashboard.board.availableSlots(device.platform) > 0 ? lang("Available") : lang("At limit")
        }
      Text("\(device.name.standLabel): \(status)")
    }
    Text(
      lang("Waiting: \(dashboard.board.waiting.count)")
        + " (\(dashboard.board.settings.policy.title(in: lang)))"
    )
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
