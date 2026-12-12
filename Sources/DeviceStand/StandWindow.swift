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

    var title: String {
      switch self {
      case .devices(let platform): platform?.deviceTitle ?? "전체 기기"
      case .queue: "작업 대기열"
      case .guide: "CLI 사용법"
      case .settings: "설정"
      }
    }
  }

  struct Booking: Equatable, Identifiable {
    let id = UUID()
    var device: String?
  }

  let model: Dashboard
  @Binding var page: Page
  @Binding var booking: Booking?
  @Binding var showInMenuBar: Bool
  @State private var preferences = SettingsPage.Editor()
  @State private var showingHistory = false
  @State private var showQueueAfterBooking = false
  let sidebarPinned: Bool
  let toggleSidebar: () -> Void
  @AppStorage("sidebarWidth") private var sidebarWidth = StandDesign.Sidebar.defaultWidth
  @GestureState private var resizeOffset: CGFloat = 0
  @State private var previewing = false
  @State private var pointerInside = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase

  private var board: Board { model.board }
  private var platforms: [Platform] { page.platform.map { [$0] } ?? Platform.allCases }
  private var sidebarVisible: Bool { sidebarPinned || previewing }
  private var sidebarEdge: CGFloat { StandDesign.Sidebar.width(sidebarWidth + resizeOffset) }

  private func listedDevices(_ platform: Platform) -> [Device] {
    board.inventory.devices.filter { $0.platform == platform }
  }

  private func dismissPreview() {
    pointerInside = false
    previewing = false
  }

  private func links(_ pages: [Page]) -> some View {
    ForEach(pages, id: \.self) { destination in
      Group {
        switch destination {
        case .devices(let platform):
          let count = platform.map { listedDevices($0).count } ?? board.inventory.devices.count
          Label(
            platform?.title ?? destination.title,
            systemImage: platform?.symbol ?? "rectangle.grid.2x2"
          )
          .badge(Text("\(count)").monospacedDigit())
        case .queue:
          Label(destination.title, systemImage: "list.bullet")
            .badge(Text("\(board.requests.count)").monospacedDigit())
        case .guide:
          Label(destination.title, systemImage: "terminal")
        case .settings:
          Label(destination.title, systemImage: "gearshape").help("설정 (⌘,)")
        }
      }
      .lineLimit(1)
      .labelStyle(.titleAndIcon)
      .font(page == destination ? StandDesign.TypeStyle.action : StandDesign.TypeStyle.body)
      .padding(.leading, StandDesign.Space.caption)
      .tag(destination)
      .selectionDisabled(!sidebarVisible)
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
            Text("플랫폼")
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
        .simultaneousGesture(
          TapGesture().onEnded { dismissPreview() },
          including: previewing ? .all : .subviews
        )
      }
    }
    .frame(width: sidebarEdge - StandDesign.Sidebar.inset)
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
      .accessibilityLabel("사이드바 너비")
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

  private var sidebarToggle: some View {
    let title =
      if sidebarPinned {
        "사이드바 가리기"
      } else if previewing {
        "사이드바 고정"
      } else {
        "사이드바 보기"
      }
    return Button(title, systemImage: "sidebar.left", action: toggleSidebar)
      .labelStyle(.iconOnly)
      .help("\(title) (⌃⌘S)")
      .disabled(booking != nil)
  }

  private var navigationLayer: some View {
    ZStack(alignment: .leading) {
      Color.clear.frame(width: StandDesign.Sidebar.inset)
      sidebar
        .padding(.top, StandDesign.Layout.inset)
        .background {
          SidebarSurface().padding(.top, StandDesign.Sidebar.inset)
        }
        .padding([.leading, .bottom], StandDesign.Sidebar.inset)
        .frame(width: sidebarVisible ? sidebarEdge : 0, alignment: .trailing)
        .padding(.trailing, StandDesign.Sidebar.inset / 2)
        .overlay(alignment: .trailing) {
          if sidebarPinned { resizeHandle }
        }
        .allowsHitTesting(sidebarVisible)
        .accessibilityHidden(!sidebarVisible)
    }
    .contentShape(Rectangle())
    .onHover { inside in
      guard !sidebarPinned, booking == nil, phase == .active else { return }
      pointerInside = inside
    }
    .task(id: pointerInside) {
      guard pointerInside != previewing else { return }
      let delay = pointerInside ? StandDesign.Sidebar.revealDelay : StandDesign.Sidebar.dismissDelay
      try? await Task.sleep(for: delay)
      if !Task.isCancelled { previewing = pointerInside }
    }
    .onChange(of: sidebarPinned) { dismissPreview() }
    .onChange(of: booking) { dismissPreview() }
    .onChange(of: page) {
      dismissPreview()
      showingHistory = false
    }
    .onChange(of: phase) { dismissPreview() }
  }

  private var subtitle: String {
    if page == .settings { return preferences.tab.subtitle }
    if page == .guide { return "T3 Code, Codex, Claude가 같은 대기열을 사용합니다." }
    if model.loading { return "이 Mac의 기기를 확인하고 있습니다." }
    if model.offline != nil { return "기기 상태를 확인할 수 없습니다." }
    if page == .queue {
      let settings = board.settings
      return settings.policy == .balanced
        ? "짧은 작업 우선 (\(settings.agingMinutes)분 대기 또는 \(settings.maxBypasses)회 추월 시 보호)"
        : "사용 가능한 기기에 맞는 요청을 접수순으로 배정합니다."
    }
    var count = 0
    var available = 0
    for platform in platforms {
      let devices = listedDevices(platform)
      count += devices.count
      let free = devices.filter { $0.blocker == nil && board.holder(of: $0) == nil }
      available += min(free.count, board.availableSlots(platform))
    }
    return "\(count)대 중 \(available)대 사용 가능"
  }

  @ViewBuilder private var actions: some View {
    if case .devices = page, !model.loading, model.offline == nil,
      board.inventory.checkedAt != .distantPast
    {
      Text("\(board.inventory.checkedAt.formatted(date: .omitted, time: .standard)) 확인")
        .font(StandDesign.TypeStyle.note)
        .monospacedDigit()
        .foregroundStyle(StandDesign.muted)
    }
    Button("새로고침", systemImage: "arrow.clockwise") {
      Task { await model.refresh(force: true) }
    }
    .labelStyle(.iconOnly)
    .controlSize(.extraLarge)
    .buttonBorderShape(.circle)
    .modifier(GlassAction())
    .help("새로고침 (⌘R)")
    .keyboardShortcut("r")

    Button("새 예약", systemImage: "plus") {
      booking = Booking()
    }
    .controlSize(.extraLarge)
    .buttonBorderShape(.capsule)
    .modifier(GlassAction(primary: true))
    .disabled(model.loading || model.offline != nil)
    .help("새 예약 (⌘N)")
  }

  private var devices: some View {
    ForEach(platforms, id: \.self) { platform in
      let entries = listedDevices(platform)
      StandCard(title: page.platform == nil ? platform.deviceTitle : "등록된 기기") {
        HStack(spacing: StandDesign.Space.related) {
          Text("등록 \(board.deviceCount(platform))대")
          StandBadge(text: "최대 \(board.settings.limit(platform))대")
        }
        .accessibilityElement(children: .combine)
      } content: {
        if entries.isEmpty {
          EmptyRow(
            message: board.settings.limit(platform) == 0 ? "신규 배정이 중지되었습니다." : "등록된 기기가 없습니다."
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
    let waiting = board.waiting
    let active = board.requests.filter { $0.reservation != nil }
    return Group {
      StandCard(title: "대기 중") {
        StandBadge(text: "\(waiting.count)건")
      } content: {
        if waiting.isEmpty { EmptyRow(message: "대기 중인 작업이 없습니다.") }
        ForEach(Array(waiting.enumerated()), id: \.element.id) { index, ticket in
          RequestRow(ticket: ticket, model: model, position: index + 1)
            .modifier(ListRow(first: index == 0))
        }
      }
      StandCard(title: "예약 중") {
        StandBadge(text: "\(active.count)건")
      } content: {
        if active.isEmpty { EmptyRow(message: "예약된 기기가 없습니다.") }
        ForEach(active) { ticket in
          RequestRow(ticket: ticket, model: model, position: nil)
            .modifier(ListRow(first: ticket.id == active.first?.id))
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
    .background(StandDesign.canvas)
  }

  @ViewBuilder private var overview: some View {
    PageHeading(title: page.title, subtitle: subtitle) {
      if page == .settings {
        StandSegments(title: "설정 탭", selection: $preferences.tab, label: \.rawValue)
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

  private var dashboard: some View {
    GeometryReader { window in
      let slide = reduceMotion ? nil : StandDesign.Sidebar.slide
      ZStack(alignment: .leading) {
        detail
          .padding(.leading, sidebarPinned ? sidebarEdge : 0)
          .padding(
            .top,
            max(StandDesign.Layout.inset, sidebarPinned ? 0 : window.safeAreaInsets.top)
          )
          .accessibilityHidden(previewing)
        if previewing {
          Button(action: dismissPreview) {
            Color.clear.contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("사이드바 닫기")
          .keyboardShortcut(.cancelAction)
        }
        navigationLayer
      }
      .ignoresSafeArea(.container, edges: .top)
      .animation(slide, value: sidebarPinned)
      .animation(slide, value: previewing)
    }
    .background(StandDesign.canvas)
    .toolbar {
      ToolbarItem(placement: .navigation) { sidebarToggle }
    }
    .toolbarBackground(.hidden, for: .windowToolbar)
  }

  var body: some View {
    dashboard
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
        BookingSheet(model: model, initial: destination.device ?? page.platform?.rawValue) {
          showQueueAfterBooking = true
        }
      }
      .alert(
        "작업을 완료하지 못했습니다",
        isPresented: Binding(
          get: { booking == nil && model.error != nil },
          set: { if !$0 { model.error = nil } }
        )
      ) {
        Button("확인") { model.error = nil }
      } message: {
        Text(model.error?.standLabel ?? "")
      }
  }
}

extension Platform {
  var symbol: String { self == .ios ? "iphone.gen3" : "smartphone" }

  fileprivate var deviceTitle: String {
    self == .ios ? "iOS 시뮬레이터" : "Android 에뮬레이터"
  }
}
