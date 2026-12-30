import Darwin
import Foundation

package struct Order: Sendable {
  package static let defaultWait = 1800
  package static let defaultMinutes = 30
  package static let minuteRange = 1...1440
  static let durationRange = 1...(minuteRange.upperBound * 60)

  package var platform: Platform
  package var device: String?
  package var owner: String
  package var source: Source
  package var requester: RequestApp?
  package var wait = defaultWait
  package var duration = defaultMinutes * 60
  package let token = UUID().uuidString.lowercased()

  package init(_ platform: Platform, device: String? = nil, owner: String, source: Source) {
    self.platform = platform
    self.device = device
    self.owner = owner
    self.source = source
  }
}

package enum Stand {
  private enum Refresh { case force, poll, enqueue, none }

  private static func directory() throws -> URL {
    let files = FileManager.default
    let directory =
      try files.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )
      .appendingPathComponent("DeviceStand", isDirectory: true)
    let queueDirectory =
      RemoteHost.current.map {
        directory.appendingPathComponent("hosts", isDirectory: true)
          .appendingPathComponent($0.hostId, isDirectory: true)
      } ?? directory
    try files.createDirectory(
      at: queueDirectory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    return queueDirectory
  }

  package static func history(_ query: HistoryQuery) throws -> HistoryPage {
    try HistoryStore(directory: directory()).read(query)
  }

  @discardableResult
  private static func transaction<T>(
    _ refresh: Refresh,
    serveApp: Bool = false,
    caller: String? = nil,
    _ body: (inout Board, Date) throws -> T
  ) throws -> (value: T, board: Board) {
    let directory = try directory()
    let lock = open(
      directory.appendingPathComponent("queue.lock").path,
      O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
      0o600
    )
    guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { close(lock) }
    guard flock(lock, LOCK_EX) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    if let selected = RemoteHost.current {
      guard let registered = try? RemoteHost.load(selected.sshAlias),
        registered.hostId == selected.hostId, registered.t3HostId == selected.t3HostId
      else {
        throw StandError(AppLanguage.current("This connection has changed. Select the host again."))
      }
    }

    let file = directory.appendingPathComponent("queue.json")
    let previous: Board
    if FileManager.default.fileExists(atPath: file.path) {
      previous = try JSONDecoder().decode(Board.self, from: Data(contentsOf: file))
    } else {
      previous = Board()
    }
    var board = previous
    try board.prune(now: Date())
    let age = -board.inventory.checkedAt.timeIntervalSinceNow
    let waitingOnHost = board.waiting.contains { ticket in
      board.inventory.devices.contains { ticket.matches($0) && board.holder(of: $0) == nil }
    }
    let scheduling =
      caller != nil
      || (serveApp && board.requests.contains { $0.source == .app && $0.reservation == nil })
    var refreshNeeded =
      refresh == .force || (refresh == .enqueue && board.settings.policy == .fifo)
      || (refresh != .none
        && (board.inventory.needsRefresh == true || age < 0 || age >= (waitingOnHost ? 3 : 15)))
    if scheduling && !refreshNeeded {
      var proposal = board
      refreshNeeded =
        proposal.admit(caller: caller, now: Date()) != nil || proposal.requests != board.requests
    }
    if refreshNeeded {
      let host = Discovery()
      board.inventory = host.scan(previous: board.inventory)
      if RemoteHost.current != nil {
        board.settings.iosLimit = board.inventory.devices.count { $0.platform == .ios }
        board.settings.androidLimit = board.inventory.devices.count { $0.platform == .android }
        board.creationFailures = nil
      }
      do {
        board.endClosedSessions(using: try Plugin.installed())
      } catch {
        board.inventory.warnings.append(error.localizedDescription)
      }
      try board.prune(now: Date())
      if scheduling, let platform = board.admit(caller: caller, now: Date()),
        RemoteHost.current == nil
      {
        try provision(platform, on: host, board: &board, caller: caller)
      }
    }
    let result = try body(&board, Date())
    if board.inventory.returnedKeys?.isEmpty == false {
      board.inventory = Discovery().scan(previous: board.inventory)
    }
    if let failures = board.creationFailures {
      for key in failures.keys
      where !board.requests.contains(where: {
        $0.reservation == nil && $0.platform.rawValue == key && $0.target == nil
      }) {
        board.creationFailures?[key] = nil
      }
    }
    try board.persist(to: file, replacing: previous)
    return (result, board)
  }

  static func withConnectionLock(requireIdle: Bool, _ change: () throws -> Void) throws {
    try transaction(.none) { board, _ in
      if requireIdle && !board.requests.isEmpty {
        throw StandError(
          AppLanguage.current(
            "Finish or cancel reservations and waiting requests before changing this connection."
          )
        )
      }
      try change()
      board.inventory.needsRefresh = true
    }
  }

  @discardableResult
  package static func configure(_ update: (inout PoolSettings) throws -> Void) throws
    -> PoolSettings
  {
    try transaction(.none) { board, _ in
      var next = board.settings
      try update(&next)
      try next.validate()
      if next != board.settings {
        board.settings = next
        board.creationFailures = nil
        board.inventory.needsRefresh = true
      }
      return next
    }
    .value
  }

  private static func provision(
    _ platform: Platform,
    on host: Discovery,
    board: inout Board,
    caller: String?
  ) throws {
    var failure: String?
    do {
      let id = try host.create(platform, inventory: board.inventory)
      board.inventory = host.scan(previous: board.inventory)
      if !board.inventory.devices.contains(where: {
        $0.platform == platform && ($0.id == id || ($0.platform == .android && $0.name == id))
      }) {
        failure = AppLanguage.current("The new device isn’t listed yet.")
      }
    } catch {
      failure = error.localizedDescription
      board.inventory = host.scan(previous: board.inventory)
    }
    if let failure {
      if board.creationFailures == nil { board.creationFailures = [:] }
      board.creationFailures?[platform.rawValue] = CreationFailure(
        message: AppLanguage.current(
          "Couldn’t prepare a device for \(platform.title). Retrying in 60 seconds: \(failure)"
        ),
        retryAt: Date().addingTimeInterval(60)
      )
    } else {
      board.creationFailures?[platform.rawValue] = nil
    }
    try board.prune(now: Date())
    board.admit(caller: caller, now: Date())
  }

  package static func status(refresh: Bool = false, serveApp: Bool = false) throws -> Board {
    var snapshot = try transaction(refresh ? .force : .poll, serveApp: serveApp) { _, _ in }.board
    for index in snapshot.requests.indices {
      snapshot.requests[index].client = nil
      snapshot.requests[index].borrower = nil
      snapshot.requests[index].session = nil
    }
    return snapshot
  }

  package static func join(_ order: Order) throws -> Request {
    let owner = order.owner.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...80).contains(owner.count), owner.rangeOfCharacter(from: .controlCharacters) == nil
    else {
      throw StandError(
        AppLanguage.current("Use 1–80 characters for the task name, with no line breaks.")
      )
    }
    guard (0...86400).contains(order.wait), Order.durationRange.contains(order.duration) else {
      throw StandError(
        AppLanguage.current("Wait time must be 0–86400 seconds and duration 1–86400 seconds.")
      )
    }
    let immediate = order.wait == 0 || order.source == .app
    return try transaction(immediate || order.device != nil ? .force : .enqueue) { board, now in
      let choices = board.inventory.devices.filter { $0.platform == order.platform }
      if choices.isEmpty && board.inventory.cannotProvision(order.platform) {
        throw StandError(
          ([AppLanguage.current("Couldn’t check \(order.platform.title) devices.")] + board.warnings)
            .joined(separator: " ")
        )
      }
      var target: String?
      if let device = order.device {
        let matches = choices.filter { $0.id == device || $0.name == device || $0.key == device }
        guard matches.count == 1, let match = matches.first else {
          throw StandError(
            AppLanguage.current(
              "Device missing or name not unique. Check the ID with devicestand status."
            )
          )
        }
        target = match.key
      }
      guard let client = try Client.lookup(getpid()) else {
        throw StandError(AppLanguage.current("Couldn’t identify the requesting process."))
      }
      let id = Request.digest(order.token)
      let detected = RequestApp.detect(in: ProcessInfo.processInfo.environment)
      board.requests.append(
        Request(
          id: id,
          owner: owner,
          source: order.source,
          platform: order.platform,
          target: target,
          createdAt: now,
          deadline: now.addingTimeInterval(Double(order.wait)),
          duration: order.duration,
          client: client,
          borrower: order.source == .acquire ? try Client.borrower(for: detected) : nil,
          requestApp: order.source == .app
            ? nil : order.requester ?? detected
        )
      )
      if immediate || board.settings.policy == .fifo {
        board.admit(caller: id, now: now)
      }
      let ticket = board.requests[board.requests.count - 1]
      if ticket.reservation == nil, order.wait == 0 {
        throw StandError(
          AppLanguage.current("No devices available now. Check devicestand status."),
          code: EX_TEMPFAIL
        )
      }
      return ticket
    }
    .value
  }

  package static func poll(_ order: Order) throws -> Request? {
    let id = Request.digest(order.token)
    return try transaction(.poll, caller: id) { board, _ in
      board.requests.first { $0.id == id }
    }
    .value
  }

  package static func change(token: String, extend: Int? = nil) throws -> Request? {
    try transaction(.none) { board, now in
      let id = Request.digest(token)
      try board.change(id: id, source: .acquire, extend: extend, now: now)
      return board.requests.first { $0.id == id }
    }
    .value
  }

  package static func reclaim(idleMinutes: Int, apply: Bool) throws -> [IdleDevice] {
    let lastUse = try HistoryStore(directory: directory()).lastUse()
    return try transaction(.force) { board, now in
      var idle = board.idleDevices(
        before: now.addingTimeInterval(-Double(idleMinutes) * 60),
        lastUse: lastUse
      )
      guard apply else { return idle }
      for index in idle.indices {
        do {
          try Discovery().shutDown(idle[index].device)
          idle[index].stopped = true
        } catch {
          idle[index].error = error.localizedDescription
        }
      }
      board.inventory.needsRefresh = true
      return idle
    }
    .value
  }

  package static func changeManual(id: String, extend: Int? = nil) throws {
    try transaction(.none) { board, now in
      try board.change(id: id, source: .app, extend: extend, now: now)
    }
  }
}

extension Board {
  mutating func persist(to file: URL, replacing previous: Board) throws {
    let encoder = JSONEncoder()
    if self != previous {
      try encoder.encode(self).write(to: file, options: .atomic)
    }
    guard let pendingHistory else { return }
    do {
      try HistoryStore(directory: file.deletingLastPathComponent()).append(pendingHistory)
      var archived = self
      archived.historyRevision = pendingHistory.last?.id
      archived.pendingHistory = nil
      try encoder.encode(archived).write(to: file, options: .atomic)
      self = archived
    } catch {
      return
    }
  }
}
