import DeviceStandCore
import SwiftUI

struct StandWindow: View {
  enum Page: Hashable {
    case devices(Platform?)
    case queue, guide, settings

    var platform: Platform? {
      if case .devices(let platform) = self { return platform }
      return nil
    }

    func title(in lang: AppLanguage) -> String {
      switch self {
      case .devices(let platform): platform?.deviceTitle(in: lang) ?? lang("All Devices")
      case .queue: lang("Task Queue")
      case .guide: lang("CLI Guide")
      case .settings: lang("Settings")
      }
    }
  }

  struct Booking: Equatable, Identifiable {
    let id = UUID()
    var device: String?
  }

  @Environment(\.appLanguage) private var lang
  let model: Dashboard
  @Binding var page: Page
  @Binding var booking: Booking?
  @Binding var showInMenuBar: Bool
  @State private var preferences = SettingsPage.Editor()
  @State private var showingHistory = false
  @State private var showQueueAfterBooking = false
  @AppStorage("sidebarWidth") private var sidebarWidth = StandDesign.Sidebar.defaultWidth
  @GestureState private var resizeOffset: CGFloat = 0

  private var board: Board { model.board }
  private var platforms: [Platform] { page.platform.map { [$0] } ?? Platform.allCases }
  private var sidebarEdge: CGFloat { StandDesign.Sidebar.width(sidebarWidth + resizeOffset) }

  private func listedDevices(_ platform: Platform) -> [Device] {
    board.inventory.devices.filter { $0.platform == platform }
  }

  private func links(_ pages: [Page]) -> some View {
    ForEach(pages, id: \.self) { destination in
      let title = destination.title(in: lang)
      Group {
        switch destination {
        case .devices(let platform):
          let count = platform.map { listedDevices($0).count } ?? board.inventory.devices.count
          Label(
            platform?.title ?? title,
            systemImage: platform?.symbol ?? "rectangle.grid.2x2"
          )
          .badge(Text("\(count)").monospacedDigit())
        case .queue:
          Label(title, systemImage: "list.bullet")
            .badge(Text("\(board.requests.count)").monospacedDigit())
        case .guide:
          Label(title, systemImage: "terminal")
        case .settings:
          Label(title, systemImage: "gearshape").help(title + " (⌘,)")
        }
      }
      .lineLimit(1)
      .labelStyle(.titleAndIcon)
      .font(page == destination ? StandDesign.TypeStyle.action : StandDesign.TypeStyle.body)
      .padding(.leading, StandDesign.Space.caption)
      .tag(destination)
      .modifier(SidebarSelection(selected: page == destination))
    }
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: StandDesign.Sidebar.brandGap) {
        RelayMark()
        Text("DeviceStand").font(StandDesign.TypeStyle.section)
      }
      .padding(.horizontal, StandDesign.Space.field)
      .frame(height: StandDesign.Layout.heading, alignment: .bottom)
      .padding(.vertical, StandDesign.Space.tight)

      GeometryReader { viewport in
        let overview: [Page] = [.devices(nil), .queue]
        let filters = Platform.allCases.map { Page.devices($0) }
        let tools: [Page] = [.guide, .settings]
        let rows = overview.count + 1 + filters.count + tools.count
        let occupied = StandDesign.Sidebar.row * CGFloat(rows) + 2 * StandDesign.Sidebar.listInset
        List(selection: $page) {
          Group {
            links(overview)
            Text(lang("Platforms"))
              .standHeading(.h2, font: StandDesign.TypeStyle.note.weight(.medium))
              .foregroundStyle(StandDesign.muted)
              .frame(height: StandDesign.Layout.icon)
              .padding(.top, StandDesign.Space.related)
              .selectionDisabled()
            links(filters)
            Color.clear
              .frame(height: max(0, viewport.size.height - occupied))
              .selectionDisabled()
              .accessibilityHidden(true)
            links(tools)
          }
          .listRowInsets(EdgeInsets())
        }
        .listStyle(.sidebar)
        .listItemTint(.monochrome)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, StandDesign.Sidebar.row)
        .scrollBounceBehavior(.basedOnSize)
      }
    }
    .frame(width: sidebarEdge - StandDesign.Sidebar.inset)
    .padding(.top, StandDesign.Layout.inset)
    .background { SidebarSurface().padding(.top, StandDesign.Sidebar.inset) }
    .padding([.leading, .bottom], StandDesign.Sidebar.inset)
  }

  @ViewBuilder private var resizeHandle: some View {
    let handle = Color.clear
      .frame(width: StandDesign.Sidebar.inset)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .updating($resizeOffset) { value, offset, _ in offset = value.translation.width }
          .onEnded { value in
            sidebarWidth = StandDesign.Sidebar.width(sidebarWidth + value.translation.width)
          }
      )
      .accessibilityElement()
      .accessibilityLabel(lang("Sidebar width"))
      .accessibilityValue("\(Int(sidebarEdge))pt")
      .accessibilityAdjustableAction { direction in
        let step = StandDesign.Space.related
        sidebarWidth = StandDesign.Sidebar.width(
          sidebarWidth + (direction == .increment ? step : -step)
        )
      }
    if #available(macOS 15, *) {
      handle.pointerStyle(.columnResize)
    } else {
      handle.onHover { inside in
        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
      }
    }
  }

  private var subtitle: String {
    if page == .settings { return preferences.tab.subtitle(in: lang) }
    if page == .guide { return lang("T3 Code, Codex and Claude share one queue.") }
    if model.loading { return lang("Checking devices on this Mac…") }
    if model.offline != nil { return lang("Device status is unavailable.") }
    if page == .queue {
      let settings = board.settings
      return settings.policy == .balanced
        ? settings.prioritySummary(in: lang)
        : lang("The oldest compatible request gets the next available device.")
    }
    var count = 0
    var available = 0
    for platform in platforms {
      let devices = listedDevices(platform)
      count += devices.count
      let free = devices.filter { $0.blocker == nil && board.holder(of: $0) == nil }
      available += min(free.count, board.availableSlots(platform))
    }
    return lang("Available: \(available) of \(count)")
  }

  @ViewBuilder private var actions: some View {
    if case .devices = page, !model.loading, model.offline == nil,
      board.inventory.checkedAt != .distantPast
    {
      Text(lang("Checked at \(lang.time(board.inventory.checkedAt))"))
        .font(StandDesign.TypeStyle.note)
        .monospacedDigit()
        .foregroundStyle(StandDesign.muted)
    }
    Button(lang("Refresh"), systemImage: "arrow.clockwise") {
      Task { await model.refresh(force: true) }
    }
    .labelStyle(.iconOnly)
    .controlSize(.extraLarge)
    .buttonBorderShape(.circle)
    .modifier(GlassAction())
    .help(lang("Refresh") + " (⌘R)")
    .keyboardShortcut("r")

    Button(lang("New Reservation"), systemImage: "plus") {
      booking = Booking()
    }
    .controlSize(.extraLarge)
    .buttonBorderShape(.capsule)
    .modifier(GlassAction(primary: true))
    .disabled(model.loading || model.offline != nil)
    .help(lang("New Reservation") + " (⌘N)")
  }

  private var devices: some View {
    ForEach(platforms, id: \.self) { platform in
      let entries = listedDevices(platform)
      StandCard(
        title: page.platform == nil ? platform.deviceTitle(in: lang) : lang("Registered Devices")
      ) {
        HStack(spacing: StandDesign.Space.related) {
          Text(lang("Registered: \(board.deviceCount(platform))"))
          StandBadge(text: lang("Limit: \(board.settings.limit(platform))"))
        }
        .accessibilityElement(children: .combine)
      } content: {
        if entries.isEmpty {
          EmptyRow(
            message: board.settings.limit(platform) == 0
              ? lang("New assignments are paused.") : lang("No devices registered.")
          )
        }
        ForEach(entries, id: \.key) { device in
          DeviceRow(
            device: device,
            holder: board.holder(of: device),
            atLimit: board.availableSlots(platform) == 0
          ) {
            booking = Booking(device: device.key)
          }
          .modifier(ListRow(first: device.key == entries.first?.key))
          .disabled(model.offline != nil)
        }
      }
    }
  }

  private var queue: some View {
    let active = board.requests.filter { $0.reservation != nil }
    let waiting = board.waiting
    return Group {
      StandCard(title: lang("In Use")) {
        StandBadge(text: lang("\(active.count)"))
      } content: {
        if active.isEmpty { EmptyRow(message: lang("No devices in use.")) }
        ForEach(active) { ticket in
          RequestRow(ticket: ticket, model: model, position: nil)
            .modifier(ListRow(first: ticket.id == active.first?.id))
        }
      }
      StandCard(title: lang("Waiting")) {
        StandBadge(text: lang("\(waiting.count)"))
      } content: {
        if waiting.isEmpty { EmptyRow(message: lang("No tasks waiting.")) }
        ForEach(Array(waiting.enumerated()), id: \.element.id) { index, ticket in
          RequestRow(ticket: ticket, model: model, position: index + 1)
            .modifier(ListRow(first: index == 0))
        }
      }
      ReservationHistory(revision: board.historyRevision, preview: true) {
        showingHistory = true
      }
    }
  }

  private var detail: some View {
    VStack(spacing: 0) {
      if page == .queue && showingHistory {
        ReservationHistory(revision: board.historyRevision, preview: false) {
          showingHistory = false
        }
      } else {
        overview
      }
    }
    .foregroundStyle(StandDesign.ink)
  }

  @ViewBuilder private var overview: some View {
    PageHeading(title: page.title(in: lang), subtitle: subtitle) {
      if page == .settings {
        StandSegments(title: lang("Settings"), selection: $preferences.tab) { $0.title(in: lang) }
      } else {
        actions
      }
    }
    .padding(.horizontal, StandDesign.Layout.inset)
    ScrollView {
      VStack(alignment: .leading, spacing: StandDesign.Layout.cardGap) {
        if page != .guide && page != .settings {
          ForEach(board.warnings + [model.offline].compactMap { $0 }, id: \.self) { warning in
            Label(warning.standLabel, systemImage: "exclamationmark.triangle")
              .font(StandDesign.TypeStyle.note)
              .foregroundStyle(StandDesign.alert)
              .textSelection(.enabled)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        switch page {
        case .guide: CLIGuide()
        case .settings:
          SettingsPage(model: model, editor: $preferences, showInMenuBar: $showInMenuBar)
        case _ where model.loading: ProgressView().frame(maxWidth: .infinity)
        case .devices: devices
        case .queue: queue
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, StandDesign.Layout.cardGap)
      .padding([.horizontal, .bottom], StandDesign.Layout.inset)
    }
    .id(page)
    .scrollBounceBehavior(.basedOnSize)
  }

  var body: some View {
    HStack(spacing: 0) {
      sidebar
      detail.padding(.top, StandDesign.Layout.inset)
    }
    .overlay(alignment: .leading) {
      resizeHandle.offset(x: sidebarEdge - StandDesign.Sidebar.inset / 2)
    }
    .ignoresSafeArea(.container, edges: .top)
    .background(StandDesign.canvas)
    .toolbar {
      if #available(macOS 26, *) {
        ToolbarSpacer(.fixed, placement: .navigation)
      } else {
        ToolbarItem(placement: .navigation) {
          Color.clear
            .frame(width: StandDesign.Sidebar.inset, height: StandDesign.Layout.rule)
            .accessibilityHidden(true)
        }
      }
    }
    .toolbarBackground(.hidden, for: .windowToolbar)
    .onChange(of: page) { showingHistory = false }
    .sheet(
      item: $booking,
      onDismiss: {
        if showQueueAfterBooking {
          showQueueAfterBooking = false
          showingHistory = false
          page = .queue
        }
      }
    ) { destination in
      BookingSheet(
        model: model,
        initial: destination.device ?? page.platform?.rawValue,
        defaultOwner: lang("Personal use")
      ) {
        showQueueAfterBooking = true
      }
    }
    .alert(
      lang("Couldn’t complete the action"),
      isPresented: Binding(
        get: { booking == nil && model.error != nil },
        set: { if !$0 { model.error = nil } }
      )
    ) {
      Button(lang("OK")) { model.error = nil }
    } message: {
      Text(model.error?.standLabel ?? "")
    }
  }
}

extension Platform {
  var symbol: String { self == .ios ? "iphone.gen3" : "smartphone" }

  fileprivate func deviceTitle(in lang: AppLanguage) -> String {
    self == .ios ? lang("iOS Simulators") : lang("Android Emulators")
  }
}
