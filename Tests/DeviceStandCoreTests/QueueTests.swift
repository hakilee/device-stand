import Foundation
import Testing

@testable import DeviceStandCore

struct QueueTests {
  let phone = Device(platform: .ios, id: "a", name: "Phone", version: "iOS", booted: true)
  let tablet = Device(platform: .ios, id: "b", name: "Tablet", version: "iOS", booted: false)
  let avd = Device(
    platform: .android,
    id: "Test_AVD",
    name: "Test_AVD",
    version: "Android",
    booted: false
  )
  let now = Date()

  func ticket(
    _ owner: String,
    _ platform: Platform = .ios,
    target: Device? = nil,
    source: Source = .acquire,
    duration: Int = 30,
    start: Date? = nil,
    wait: TimeInterval = 60
  ) -> Request {
    Request(
      id: Request.digest(owner),
      owner: owner,
      source: source,
      platform: platform,
      target: target?.key,
      createdAt: start ?? now,
      deadline: (start ?? now).addingTimeInterval(wait),
      duration: duration
    )
  }

  @Test func cannotJumpAnOlderWaiterEvenIfTheLaterProcessPollsFirst() throws {
    var board = Board()
    board.inventory.devices = [phone, avd]
    let first = ticket("first")
    let second = ticket("second")
    let other = ticket("other", .android)
    board.requests = [first, second, other]
    board.admit(caller: second.id, now: now)
    #expect(board.holder(of: phone) == nil)
    board.admit(caller: other.id, now: now)
    #expect(board.holder(of: avd)?.id == other.id)
    board.admit(caller: first.id, now: now)
    board.admit(caller: second.id, now: now)
    #expect(board.holder(of: phone)?.id == first.id)
    try board.change(id: first.id, source: .acquire, extend: nil, now: now)
    board.admit(caller: second.id, now: now)
    #expect(board.holder(of: phone)?.id == second.id)
  }

  @Test func flexibleWaiterLeavesAFreePinnedDeviceForTheNextRequest() {
    var board = Board()
    board.inventory.devices = [phone, tablet]
    let any = ticket("first")
    let pinned = ticket("second", target: phone)
    board.requests = [any, pinned]
    board.admit(caller: any.id, now: now)
    board.admit(caller: pinned.id, now: now)
    #expect(board.holder(of: tablet)?.id == any.id)
    #expect(board.holder(of: phone)?.id == pinned.id)
  }

  @Test func waitingForABusyTargetDoesNotBlockAnotherDevice() {
    var board = Board()
    var busy = phone
    busy.blocker = "live-owner"
    board.inventory.devices = [busy, tablet]
    let pinned = ticket("specific", target: phone, source: .app)
    let any = ticket("any")
    board.requests = [pinned, any]
    board.admit(caller: any.id, now: now)
    #expect(board.waiting == [pinned])
    #expect(board.holder(of: tablet)?.id == any.id)
    board.inventory.devices = [phone, tablet]
    board.admit(caller: nil, now: now)
    #expect(board.holder(of: phone)?.id == pinned.id)
  }

  @Test func keyAndSourceAreBothRequiredAndExpiryHonorsRenewal() throws {
    var board = Board()
    board.inventory.devices = [phone]
    let first = ticket("owner")
    board.requests = [first, ticket("waiter")]
    board.admit(caller: first.id, now: now)
    #expect(throws: StandError.self) {
      try board.change(id: first.id, source: .app, extend: nil, now: now)
    }
    #expect(throws: StandError.self) {
      try board.change(id: Request.digest("not-owner"), source: .acquire, extend: 60, now: now)
    }
    try board.change(id: first.id, source: .acquire, extend: 60, now: now)
    try board.prune(now: now.addingTimeInterval(61))
    #expect(board.waiting.isEmpty)
    #expect(board.pendingHistory == nil)
    #expect(board.holder(of: phone)?.reservation?.expiresAt == now.addingTimeInterval(90))
    try board.prune(now: now.addingTimeInterval(100))
    #expect(board.requests.isEmpty)
    #expect(board.pendingHistory?.map(\.reason) == [.expired])
    #expect(board.pendingHistory?.first?.endedAt == now.addingTimeInterval(90))
  }

  @Test func androidStaysReservedThroughBootAndSerialChange() {
    #expect(avd.commandEnvironment["ANDROID_SERIAL"] == "avd:Test_AVD")
    #expect(avd.commandEnvironment["IOS_UDID"] == nil)
    var board = Board()
    board.inventory.devices = [avd]
    let first = ticket("app", .android, target: avd, source: .app)
    let second = ticket("cli", .android)
    board.requests = [first, second]
    board.admit(caller: nil, now: now)
    let booted = Device(
      platform: .android,
      id: "emulator-5554",
      name: avd.name,
      version: "Android",
      booted: true
    )
    board.inventory.devices = [booted]
    #expect(booted.commandEnvironment["ANDROID_SERIAL"] == "emulator-5554")
    #expect(booted.commandEnvironment["DEVICESTAND_NAME"] == avd.name)
    #expect(booted.commandEnvironment["DEVICESTAND_ID"] == booted.id)
    board.admit(caller: second.id, now: now)
    #expect(board.holder(of: booted)?.id == first.id)
    #expect(board.waiting == [second])
  }

  @Test func displayNamesNeverSelectAnIOSDevice() {
    let renamed = Device(platform: .ios, id: phone.id, name: "Other", version: "iOS", booted: true)
    let pinned = ticket("assigned", target: phone)
    #expect(pinned.matches(renamed))
    #expect(
      renamed.commandEnvironment == [
        "DEVICESTAND_PLATFORM": "ios", "DEVICESTAND_ID": phone.id,
        "DEVICESTAND_NAME": "Other", "IOS_UDID": phone.id,
      ]
    )
    #expect(
      !pinned.matches(
        Device(
          platform: .ios,
          id: "b",
          name: phone.name,
          version: "iOS",
          booted: true
        )
      )
    )
  }

  @Test func unattendedAppDecaysAndCanBeAssignedButNotShutDown() throws {
    var previous = Inventory()
    for minute in 0...20 {
      var next = Inventory(
        devices: [phone],
        checkedAt: now.addingTimeInterval(Double(minute * 60)),
        awakeTime: Double(minute * 60)
      )
      next.devices[0].observeActivity(ActivitySample(identity: "stable", cpu: 40))
      next.trackUsage(since: previous, idleMinutes: 20)
      let expected: UsageState.Phase =
        switch minute {
        case 0..<3: .active
        case 3..<10: .idle
        case 10..<20: .prolonged
        default: .inactive
        }
      #expect(next.devices[0].usage?.phase == expected)
      #expect((next.devices[0].blocker == nil) == (minute == 20))
      previous = try JSONDecoder().decode(Inventory.self, from: JSONEncoder().encode(next))
    }
    var board = Board()
    board.inventory = previous
    #expect(board.idleDevices(before: .distantFuture, lastUse: ["ios/Phone": now]).isEmpty)
    let request = ticket("next", target: phone)
    board.requests = [request]
    board.admit(caller: request.id, now: now)
    #expect(board.holder(of: phone)?.id == request.id)
  }

  @Test func shortTimeoutResetsOnInputAndIgnoresSleepAndMissingObservations() throws {
    let app = "topResumedActivity=ActivityRecord{456 u0 example.app/.MainActivity t4}"
    var previous = Inventory()
    let running = Device(
      platform: .android,
      id: "emulator-5554",
      name: "Test",
      version: "Android",
      booted: true
    )
    for (wall, uptime, input, free) in [
      (0, 0, 1, false), (30, 30, 1, false), (60, 60, 1, true), (75, 75, 2, false),
      (120, 120, 2, false), (150, 125, 2, false), (240, 215, 2, false), (300, 275, 2, true),
    ] {
      var next = Inventory(
        devices: [running],
        checkedAt: now.addingTimeInterval(Double(wall)),
        awakeTime: Double(uptime)
      )
      next.devices[0]
        .observeActivity(Device.androidActivity([app, "mLastUserActivityTime=\(input)"]))
      next.trackUsage(since: previous, idleMinutes: 1)
      #expect((next.devices[0].blocker == nil) == free)
      previous = next
    }
    let sample = try #require(Device.androidActivity([app, "mLastUserActivityTime=2"]))
    #expect(!sample.identity.contains("example.app"))
    #expect(Device.androidActivity([app, "ActiveInstrumentation{test}"])?.monitored == true)
  }

  @Test func changingTimeoutReevaluatesWaitingWithoutOverridingAReservation() {
    var board = Board()
    board.inventory.devices = [phone]
    let owner = ticket("owner", target: phone)
    let next = ticket("next", target: phone)
    board.requests = [owner, next]
    board.admit(caller: owner.id, now: now)
    for tick in 0...5 {
      let elapsed = Double(tick * 30)
      var inventory = Inventory(
        devices: [phone],
        checkedAt: now.addingTimeInterval(elapsed),
        awakeTime: elapsed
      )
      inventory.devices[0]
        .observeActivity(ActivitySample(identity: "app", cpu: tick.isMultiple(of: 2) ? 80 : 0))
      inventory.trackUsage(since: board.inventory, idleMinutes: tick == 3 ? 20 : 1)
      board.inventory = inventory
      board.admit(caller: next.id, now: inventory.checkedAt)
      #expect(board.holder(of: phone)?.id == owner.id)
      #expect((inventory.devices[0].blocker == nil) == (tick >= 2 && tick != 3))
    }
  }

  @Test func testingLocksAndNewProcessesOverrideDecay() {
    var previous = Inventory()
    for minute in 0...6 {
      var next = Inventory(
        devices: [phone],
        checkedAt: now.addingTimeInterval(Double(minute * 60)),
        awakeTime: Double(minute * 60)
      )
      next.devices[0]
        .observeActivity(
          ActivitySample(identity: minute < 5 ? "old" : "new", monitored: minute == 2)
        )
      if minute == 6 {
        next.devices[0].respectLocks([Request.digest("local:apple:ios:a") + ".json"])
      }
      next.trackUsage(since: previous, idleMinutes: 1)
      if minute == 6 {
        #expect(next.devices[0].blocker == "live-owner")
      } else {
        #expect((next.devices[0].blocker == nil) == (minute == 1 || minute == 4))
      }
      previous = next
    }
  }

  @Test func returnedAppCanBeReassignedUntilActivityChanges() throws {
    let first = ticket("first", target: phone)
    let next = ticket("next", target: phone)
    var board = Board()
    board.inventory.devices = [phone]
    board.requests = [first, next]
    board.admit(caller: first.id, now: now)
    try board.change(id: first.id, source: .acquire, extend: nil, now: now)
    for tick in 1...2 {
      var scan = Inventory(devices: [phone], checkedAt: now.addingTimeInterval(Double(tick)))
      scan.devices[0].observeActivity(ActivitySample(identity: "left-open"))
      scan.trackUsage(
        since: try JSONDecoder().decode(Inventory.self, from: JSONEncoder().encode(board.inventory))
      )
      board.inventory = scan
      #expect(scan.devices[0].blocker == nil)
      #expect(board.idleDevices(before: .distantFuture, lastUse: ["ios/Phone": now]).isEmpty)
    }
    for sample in [
      ActivitySample(identity: "new"), ActivitySample(identity: "left-open", monitored: true),
    ] {
      var changed = Inventory(devices: [phone])
      changed.devices[0].observeActivity(sample)
      changed.trackUsage(since: board.inventory)
      #expect(changed.devices[0].blocker == "activity")
    }
    board.admit(caller: next.id, now: now)
    #expect(board.holder(of: phone)?.id == next.id)
    try board.prune(now: now.addingTimeInterval(31))
    var expired = Inventory(devices: [phone])
    expired.devices[0].observeActivity(ActivitySample(identity: "left-open"))
    expired.trackUsage(since: board.inventory)
    #expect(expired.devices[0].blocker == "activity")
  }

  @Test func releaseDoesNotResetOtherDevicesIdleTime() throws {
    var board = Board()
    board.inventory = Inventory(devices: [phone, tablet], checkedAt: now, awakeTime: 100)
    board.inventory.devices[0].observeActivity(ActivitySample(identity: "same"))
    board.inventory.trackUsage(since: Inventory())
    let request = ticket("other", target: tablet)
    board.requests = [request]
    board.admit(caller: request.id, now: now)
    try board.change(id: request.id, source: .acquire, extend: nil, now: now)
    var scan = Inventory(devices: [phone], checkedAt: now.addingTimeInterval(15), awakeTime: 115)
    scan.devices[0].observeActivity(ActivitySample(identity: "same"))
    scan.trackUsage(since: board.inventory)
    #expect(scan.devices[0].usage?.seconds == 15)
  }

  @Test(arguments: [
    "mLastUserActivityTime", "mLastUserActivityTime(excludingAttention)", "lastUserActivityTime",
  ])
  func androidInputsIncludeModernPowerFormats(field: String) throws {
    let app = "topResumedActivity=ActivityRecord{456 u0 example.app/.MainActivity t4}"
    let original = try #require(Device.androidActivity([app, "\(field)=8924474 (3844384 ms ago)"]))
    #expect(original == Device.androidActivity([app, "\(field)=8924474 (3844400 ms ago)"]))
    #expect(original != Device.androidActivity([app, "\(field)=8924475 (0 ms ago)"]))
  }

  @Test func activityBlocksAssignmentAndResetsReclaimClock() throws {
    var board = Board()
    board.inventory.devices = [phone, tablet]
    let local = ticket("local", target: phone, source: .app)
    let next = ticket("next", target: phone)
    board.requests = [local, next]
    board.admit(caller: nil, now: now)
    board.inventory.devices[0].observeActivity(ActivitySample(identity: "app"))
    try board.change(id: local.id, source: .app, extend: nil, now: now)
    board.admit(caller: next.id, now: now)
    #expect(board.waiting == [next])
    #expect(board.inventory.devices[0].blocker == "activity")
    board.requests = []
    board.pendingHistory = nil
    let history = ["ios/Phone": now.addingTimeInterval(-7200)]
    #expect(board.idleDevices(before: now, lastUse: history).isEmpty)
    var fresh = Inventory(devices: [phone], checkedAt: now)
    fresh.trackUsage(since: board.inventory)
    board.inventory = fresh
    #expect(board.idleDevices(before: now.addingTimeInterval(-3600), lastUse: history).isEmpty)
    #expect(
      board.idleDevices(before: now.addingTimeInterval(1), lastUse: history).first?.idleSince == now
    )
    board.requests = [next]
    board.admit(caller: next.id, now: now)
    #expect(board.holder(of: phone)?.id == next.id)
  }

  @Test func claimsProtectExactVirtualDevicesWithoutReadingSessionData() {
    var devices = [phone, tablet, avd]
    let locks = Set(
      ["local:apple:ios:a", "local:android:none:avd:Test_AVD", "local:apple:ios:other"]
        .map { Request.digest($0) + ".json" }
    )
    devices[0].observeActivity(ActivitySample(identity: "app"))
    for index in devices.indices { devices[index].respectLocks(locks) }
    #expect(devices.map(\.blocker) == ["live-owner", nil, "live-owner"])
    devices[0].blocker = "registration-required"
    devices[0].respectLocks(locks)
    #expect(devices[0].blocker == "registration-required")
  }

  @Test func unknownActivityIsIsolatedAndBootAloneIsNotUsage() {
    var board = Board()
    board.inventory.devices = [phone, tablet]
    board.inventory.devices[0].observeActivity(ActivitySample(identity: ""))
    #expect(board.inventory.devices[0].blocker == nil)
    board.inventory.devices[0].observeActivity(nil)
    board.inventory.devices[1].observeActivity(nil)
    #expect(board.inventory.devices.map(\.blocker) == ["unknown", nil])
    let request = ticket("next")
    board.requests = [request]
    board.admit(caller: request.id, now: now)
    #expect(board.holder(of: tablet)?.id == request.id)
  }

  @Test func androidDistinguishesHomeAppsAndUnavailableActivity() {
    let home =
      "mResumedActivity: ActivityRecord{123 u0 com.google.android.apps.nexuslauncher/.NexusLauncherActivity t3}"
    let app = "topResumedActivity=ActivityRecord{456 u0 example.app/.MainActivity t4}"
    #expect(Device.androidActivity([home])?.identity == "")
    #expect(Device.androidActivity([home, app])?.identity.isEmpty == false)
    #expect(Device.androidActivity(["mResumedActivity: null"]) == nil)
    #expect(Device.androidActivity([]) == nil)
  }

  @Test func foregroundCommandHoldsUntilProcessExitsAndDeadWaiterIsRemoved() throws {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/bin/cat")
    let pipe = Pipe()
    command.standardInput = pipe
    try command.run()
    defer { if command.isRunning { command.terminate() } }
    let client = try #require(try Client.lookup(command.processIdentifier))
    var board = Board()
    board.inventory.devices = [phone]
    var run = ticket("command", source: .run)
    run.client = client
    var pending = ticket("pending")
    pending.client = client
    board.requests = [run, pending]
    board.admit(caller: run.id, now: now)
    try board.prune(now: now.addingTimeInterval(40))
    #expect(board.holder(of: phone)?.id == run.id)
    #expect(board.waiting.count == 1)
    try pipe.fileHandleForWriting.close()
    command.waitUntilExit()
    try board.prune(now: now.addingTimeInterval(41))
    #expect(board.requests.isEmpty)
    #expect(board.pendingHistory?.map(\.reason) == [.commandEnded])
    #expect(board.pendingHistory?.first?.owner == "command")
    var scan = Inventory(devices: [phone])
    scan.devices[0].observeActivity(ActivitySample(identity: "left-open"))
    scan.trackUsage(since: board.inventory)
    #expect(scan.devices[0].blocker == nil)
  }

  @Test func borrowerExitEndsAnAcquiredLeaseWithoutTheReleaseException() throws {
    let terminal = Process()
    terminal.executableURL = URL(fileURLWithPath: "/bin/cat")
    let pipe = Pipe()
    terminal.standardInput = pipe
    try terminal.run()
    defer { if terminal.isRunning { terminal.terminate() } }
    var board = Board()
    board.inventory.devices = [phone]
    var request = ticket("borrower", duration: 600)
    request.client = try Client.lookup(getpid())
    request.borrower = try #require(try Client.lookup(terminal.processIdentifier))
    board.requests = [request]
    board.admit(caller: request.id, now: now)
    try board.prune(now: now.addingTimeInterval(40))
    #expect(board.holder(of: phone)?.id == request.id)
    try pipe.fileHandleForWriting.close()
    terminal.waitUntilExit()
    let end = now.addingTimeInterval(41)
    try board.prune(now: end)
    #expect(board.requests.isEmpty)
    #expect(board.pendingHistory?.map(\.reason) == [.borrowerExited])
    #expect(board.pendingHistory?.first?.endedAt == end)
    #expect(board.inventory.returnedKeys?.contains(phone.key) != true)
  }

  @Test func pluginReturnsOnlyItsRequestersDeviceAfterTheSessionStaysClosed() throws {
    let manifest = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Plugins/t3.json")
    let plugin = try Plugin.read(manifest)
    func observe(_ board: inout Board, _ seconds: TimeInterval, _ blocker: String?) {
      for index in board.inventory.devices.indices {
        board.inventory.devices[index].blocker = blocker
      }
      board.inventory.checkedAt = now.addingTimeInterval(seconds)
      board.endClosedSessions(using: [plugin])
    }
    var board = Board()
    board.inventory.devices = [phone, tablet]
    var mine = ticket("mine", target: phone, duration: 3600)
    mine.requestApp = .t3
    var other = ticket("other", target: tablet, duration: 3600)
    other.requestApp = .claude
    board.requests = [mine, other]
    board.admit(caller: mine.id, now: now)
    board.admit(caller: other.id, now: now)
    observe(&board, 0, nil)
    observe(&board, 600, nil)
    #expect(board.holder(of: phone)?.id == mine.id)
    observe(&board, 610, "live-owner")
    observe(&board, 620, "activity")
    observe(&board, 790, "live-owner")
    observe(&board, 800, nil)
    observe(&board, 979, nil)
    observe(&board, 990, "unknown")
    #expect(board.holder(of: phone)?.id == mine.id)

    var renewed = board
    try renewed.change(
      id: mine.id,
      source: .acquire,
      extend: 60,
      now: now.addingTimeInterval(990)
    )
    observe(&renewed, 1000, nil)
    #expect(renewed.holder(of: phone)?.id == mine.id)

    observe(&board, 1000, nil)
    #expect(board.holder(of: phone) == nil)
    #expect(board.holder(of: tablet)?.id == other.id)
    #expect(board.pendingHistory?.map(\.reason) == [.sessionClosed])
    #expect(board.inventory.returnedKeys == [phone.key])
  }

  @Test func managementNeverTouchesReservedSessionOrAwaitedDevices() throws {
    var board = Board()
    board.inventory.devices = [phone, tablet]
    func allowed(_ action: DeviceAction, _ index: Int, override: Bool = false) -> Bool {
      (try? board.checkManagement(
        action,
        of: board.inventory.devices[index],
        overridingActivity: override
      )) != nil
    }
    #expect(allowed(.shutdown, 0))
    #expect(!allowed(.delete, 0))
    #expect(allowed(.delete, 1))
    for blocker in ["activity", "unknown"] {
      board.inventory.devices[0].blocker = blocker
      #expect(!allowed(.shutdown, 0))
      #expect(allowed(.shutdown, 0, override: true))
    }
    board.inventory.failedPlatforms = Platform.allCases
    #expect(!allowed(.shutdown, 0, override: true))
    board.inventory.failedPlatforms = []
    board.inventory.devices[0].blocker = "live-owner"
    #expect(!allowed(.shutdown, 0, override: true))

    let waiting = ticket("waiting", target: tablet)
    board.requests = [waiting]
    #expect(allowed(.start, 1))
    #expect(!allowed(.delete, 1, override: true))
    board.admit(caller: waiting.id, now: now)
    #expect(!allowed(.start, 1, override: true))
  }

  @Test func historyOnlyIncludesAssignedWorkAndPaginatesAfterFiltering() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("queue.json")
    var board = Board()
    board.inventory.devices = [phone, avd]
    let cancelled = ticket("cancelled", source: .app)
    board.requests = [cancelled]
    try board.change(id: cancelled.id, source: .app, extend: nil, now: now)
    #expect(board.pendingHistory == nil)
    for index in 0..<45 {
      let platform: Platform = index.isMultiple(of: 2) ? .ios : .android
      let source: Source = index.isMultiple(of: 3) ? .app : .acquire
      let start = now.addingTimeInterval(TimeInterval(index * 60))
      var request = ticket("작업 \(index)", platform, source: source, start: start)
      if source == .acquire { request.requestApp = .codex }
      board.requests = [request]
      board.admit(caller: request.id, now: start)
      try board.change(
        id: request.id,
        source: source,
        extend: nil,
        now: start.addingTimeInterval(5)
      )
    }
    try board.persist(to: file, replacing: Board())
    let saved = try JSONDecoder().decode(Board.self, from: Data(contentsOf: file))
    #expect(saved.pendingHistory == nil)
    #expect(saved.requests.isEmpty)
    #expect(saved.availableSlots(.ios) == 2)
    let store = try HistoryStore(directory: directory)
    let preview = try store.read(HistoryQuery())
    #expect(preview.total == 45)
    #expect(preview.records.map(\.owner) == (40...44).reversed().map { "작업 \($0)" })
    #expect(saved.historyRevision == preview.records.first?.id)
    #expect(preview.records.first?.deviceName == phone.name)
    #expect(preview.records.first?.reason == .returned)
    let payload = try JSONEncoder().encode(preview.records)
    let rows = try #require(JSONSerialization.jsonObject(with: payload) as? [[String: Any]])
    for row in rows {
      #expect(
        Set(row.keys) == [
          "id", "owner", "platform", "requester", "deviceName", "since", "endedAt", "reason",
        ]
      )
    }
    var query = HistoryQuery(page: 1)
    let first = try store.read(query)
    #expect(first.pages == 3)
    #expect(first.records.count == 20)
    query.page = 2
    let second = try store.read(query)
    #expect(second.records.count == 20)
    #expect(Set(first.records.map(\.id)).isDisjoint(with: second.records.map(\.id)))
    query.page = 3
    #expect(try store.read(query).records.count == 5)
    query.requester = .codex
    let codex = try store.read(query)
    #expect(codex.page == 2 && codex.total == 30 && codex.records.count == 10)
    query.platform = .android
    let both = try store.read(query)
    #expect(both.page == 1 && both.total == 15)
    #expect(both.records.allSatisfy { $0.platform == .android && $0.requester == .codex })
    query.requester = .deviceStand
    #expect(try store.read(query).total == 7)
    query.requester = .t3
    #expect(try store.read(query).records.isEmpty)
  }

  @Test func reclaimListsOnlyUnusedDevicesWithAKnownLastReservation() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    var board = Board()
    board.inventory.devices = [phone]
    let request = ticket("owner")
    board.requests = [request]
    board.admit(caller: request.id, now: now)
    #expect(board.idleDevices(before: .distantFuture, lastUse: ["ios/Phone": now]).isEmpty)
    let end = now.addingTimeInterval(5)
    try board.change(id: request.id, source: .acquire, extend: nil, now: end)
    #expect(board.idleDevices(before: now, lastUse: ["ios/Phone": .distantPast]).isEmpty)
    #expect(board.idleDevices(before: end, lastUse: [:]).map(\.device) == [phone])
    try board.persist(to: directory.appendingPathComponent("queue.json"), replacing: Board())
    let lastUse = try HistoryStore(directory: directory).lastUse()
    #expect(board.idleDevices(before: end, lastUse: lastUse).map(\.idleSince) == [end])
    #expect(board.idleDevices(before: now, lastUse: lastUse).isEmpty)
    #expect(board.idleDevices(before: end, lastUse: [:]).isEmpty)

    var changed = board
    changed.requests = [ticket("waiter", start: Date())]
    #expect(changed.idleDevices(before: end, lastUse: lastUse).isEmpty)
    changed = board
    changed.inventory.devices[0].blocker = "live-owner"
    #expect(changed.idleDevices(before: end, lastUse: lastUse).isEmpty)
    let twin = Device(platform: .ios, id: "c", name: "Phone", version: "iOS", booted: false)
    changed.inventory.devices = [phone, twin]
    #expect(changed.idleDevices(before: end, lastUse: lastUse).isEmpty)
    changed.inventory.devices = [twin]
    #expect(changed.idleDevices(before: end, lastUse: lastUse).isEmpty)
  }

  @Test func archiveFailureDoesNotHoldADeviceAndReplayingDoesNotDuplicateHistory() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = directory.appendingPathComponent("queue.json")
    let unavailable = directory.appendingPathComponent("history.sqlite")
    try FileManager.default.createDirectory(at: unavailable, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    var board = Board()
    board.inventory.devices = [phone]
    let request = ticket("owner")
    board.requests = [request]
    board.admit(caller: request.id, now: now)
    let before = board
    try board.change(id: request.id, source: .acquire, extend: nil, now: now)
    try board.persist(to: file, replacing: before)
    var retry = try JSONDecoder().decode(Board.self, from: Data(contentsOf: file))
    #expect(retry.holder(of: phone) == nil)
    #expect(retry.warnings.count == 1)
    let batch = try #require(retry.pendingHistory)
    #expect(batch.first?.requester == .cli)
    let encoded = String(decoding: try JSONEncoder().encode(batch), as: UTF8.self)
    #expect(!encoded.contains(request.id))
    try FileManager.default.removeItem(at: unavailable)
    let store = try HistoryStore(directory: directory)
    try store.append(batch)
    try retry.persist(to: file, replacing: board)
    #expect(retry.warnings.isEmpty)
    #expect(retry.pendingHistory == nil)
    #expect(try store.read(HistoryQuery()).records == batch)
  }

  @Test func requesterPrefersTheHostOverAnEmbeddedAgent() {
    #expect(RequestApp.detect(in: [:]) == .cli)
    #expect(RequestApp.detect(in: ["CLAUDECODE": "1"]) == .claude)
    #expect(RequestApp.detect(in: ["CODEX_THREAD_ID": "test"]) == .codex)
    #expect(RequestApp.detect(in: ["T3CODE_THREAD_ID": "host", "CODEX_THREAD_ID": "agent"]) == .t3)
  }

  @Test func priorQueueWithoutLimitsDecodesAndPreservesLeases() throws {
    var original = Board()
    original.inventory.devices = [phone]
    let current = ticket("in progress")
    original.requests = [current]
    original.admit(caller: current.id, now: now)
    let loaded = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(original))
    #expect(loaded.settings.iosLimit == 2)
    #expect(loaded.settings.androidLimit == 2)
    #expect(loaded.settings.policy == .balanced)
    #expect(loaded.holder(of: phone)?.id == current.id)
    var changed = loaded
    changed.settings.iosLimit = 1
    changed.settings.androidLimit = 4
    changed.settings.policy = .fifo
    let restored = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(changed))
    #expect(restored == changed)
    changed.settings.androidLimit = -1
    #expect(throws: StandError.self) { try changed.settings.validate() }
  }

  @Test func shorterJobWinsButFIFOKeepsOrderAndDoesNotPreempt() {
    var board = Board()
    board.inventory.devices = [phone]
    let long = ticket("long", duration: 1800)
    let short = ticket("short", duration: 120)
    board.requests = [long, short]
    #expect(board.waiting == [short, long])
    var fifo = board
    fifo.settings.policy = .fifo
    #expect(fifo.waiting == [long, short])
    fifo.admit(caller: short.id, now: now)
    #expect(fifo.holder(of: phone) == nil)
    fifo.admit(caller: long.id, now: now)
    #expect(fifo.holder(of: phone)?.id == long.id)

    board.admit(caller: long.id, now: now)
    #expect(board.holder(of: phone) == nil)
    #expect(board.requests.first?.bypasses == nil)
    board.admit(caller: short.id, now: now)
    board.settings.policy = .fifo
    board.admit(caller: long.id, now: now)
    #expect(board.holder(of: phone)?.id == short.id)
    #expect(board.waiting.first?.bypasses == 1)
  }

  @Test func protectsAfterThreeCompatibleOvertakesEvenAcrossReload() throws {
    var board = Board()
    board.inventory.devices = [phone, avd]
    let long = ticket("long", duration: 3600)
    let unrelated = ticket("other", .android, duration: 10)
    board.requests = [long, unrelated]
    board.admit(caller: unrelated.id, now: now)
    #expect(board.waiting.first?.bypasses == nil)
    for n in 1...3 {
      let next = ticket("short-\(n)", duration: 60)
      board.requests.append(next)
      board.admit(caller: next.id, now: now)
      #expect(board.holder(of: phone)?.id == next.id)
      #expect(board.waiting.first?.bypasses == n)
      try board.change(id: next.id, source: .acquire, extend: nil, now: now)
    }
    var restored = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    let extra = ticket("short 4", duration: 1)
    restored.requests.append(extra)
    restored.admit(caller: extra.id, now: now)
    #expect(restored.holder(of: phone) == nil)
    #expect(restored.waiting.first?.id == long.id)
    restored.admit(caller: long.id, now: now)
    #expect(restored.holder(of: phone)?.id == long.id)
  }

  @Test func aDifferentPinnedDeviceNeverCountsAsAnOvertake() throws {
    var board = Board()
    var busy = phone
    busy.blocker = "live-owner"
    board.inventory.devices = [busy, tablet]
    let pinned = ticket("pinned", target: phone, duration: 1800)
    let short = ticket("other", target: tablet, duration: 30)
    board.requests = [pinned, short]
    board.admit(caller: short.id, now: now)
    #expect(board.holder(of: tablet)?.id == short.id)
    #expect(board.waiting.first?.bypasses == nil)
    try board.change(id: short.id, source: .acquire, extend: nil, now: now)
    board.inventory.devices = [phone, tablet]
    board.admit(caller: pinned.id, now: now)
    #expect(board.holder(of: phone)?.id == pinned.id)
  }

  @Test func longWaitIsProtectedAndTiesUseArrivalOrder() {
    var board = Board()
    board.settings.agingMinutes = 2
    board.inventory.devices = [phone]
    let first = ticket("first", duration: 3600, wait: 300)
    let second = ticket("second", duration: 900, wait: 300)
    let new = ticket("new", duration: 60, start: now.addingTimeInterval(115))
    board.requests = [first, second, new]
    board.admit(caller: new.id, now: now.addingTimeInterval(120))
    #expect(board.holder(of: phone) == nil)
    board.admit(caller: first.id, now: now.addingTimeInterval(120))
    #expect(board.holder(of: phone)?.id == first.id)
  }

  @Test func priorityIsReevaluatedWithinOneBatch() {
    var board = Board()
    board.settings.maxBypasses = 1
    board.inventory.devices = [phone, tablet]
    let long = ticket("old", source: .app, duration: 1200)
    let first = ticket("first", source: .app, duration: 60)
    let second = ticket("second", source: .app, duration: 60)
    board.requests = [long, first, second]
    board.admit(caller: nil, now: now)
    #expect(board.waiting.map(\.id) == [second.id])
    #expect(board.requests.first?.reservation != nil)
  }

  @Test func capsApplyPerPlatformWithoutCountingHostAndLeaseTwice() {
    var board = Board()
    board.inventory.devices = [phone, tablet, avd]
    let first = ticket("first")
    board.requests = [first]
    board.admit(caller: first.id, now: now)
    board.inventory.devices[0].blocker = "live-owner"
    #expect(board.availableSlots(.ios) == 1)
    board.settings.iosLimit = 1
    #expect(board.availableSlots(.ios) == 0)
    let next = ticket("next")
    board.requests.append(next)
    board.requests.append(ticket("android", .android, source: .app))
    #expect(board.admit(caller: next.id, now: now) == nil)
    #expect(board.holder(of: tablet) == nil)
    #expect(board.holder(of: avd) != nil)
    board.settings.iosLimit = 0
    #expect(board.holder(of: phone)?.id == first.id)
    board.settings.iosLimit = 2
    board.admit(caller: next.id, now: now)
    #expect(board.holder(of: tablet)?.id == next.id)
  }

  @Test func growsOnlyOnRealDemandWithinCapWithCompleteInventory() {
    var board = Board()
    let flexible = ticket("flexible")
    board.requests = [flexible]
    #expect(board.admit(caller: flexible.id, now: now) == .ios)
    #expect(board.admit(caller: flexible.id, now: flexible.deadline) == nil)
    board.creationFailures = [
      "ios": CreationFailure(message: "retry", retryAt: now.addingTimeInterval(60))
    ]
    #expect(board.admit(caller: flexible.id, now: now) == nil)
    board.creationFailures = nil
    board.inventory.failedPlatforms = [.ios]
    #expect(board.admit(caller: flexible.id, now: now) == nil)
    board.inventory.failedPlatforms = []
    var busy = phone
    busy.blocker = "live-owner"
    board.inventory.devices = [busy]
    #expect(board.admit(caller: flexible.id, now: now) == .ios)
    board.settings.iosLimit = 1
    #expect(board.admit(caller: flexible.id, now: now) == nil)
    board.settings.iosLimit = 2
    board.inventory.unavailableIOS = 1
    #expect(board.admit(caller: flexible.id, now: now) == nil)
    board.inventory.unavailableIOS = 0
    board.inventory.devices[0].blocker = "unknown"
    #expect(board.admit(caller: flexible.id, now: now) == nil)
    board.inventory.devices = [busy]
    let pinned = ticket("specific", target: phone)
    board.requests = [pinned]
    #expect(board.admit(caller: pinned.id, now: now) == nil)
    board.requests = [flexible]
    board.inventory.devices.append(tablet)
    #expect(board.admit(caller: flexible.id, now: now) == nil)
    #expect(board.holder(of: tablet)?.id == flexible.id)
  }
}
