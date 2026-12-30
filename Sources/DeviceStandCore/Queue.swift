import CryptoKit
import Darwin
import Foundation

package enum Platform: String, CaseIterable, Codable, Sendable {
  case ios, android

  package var title: String { self == .ios ? "iOS" : "Android" }
}

package enum QueuePolicy: String, Codable, Sendable, CaseIterable {
  case balanced, fifo

  package func title(in lang: AppLanguage) -> String {
    self == .balanced ? lang("Shortest first") : lang("Arrival order")
  }
}

package struct PoolSettings: Codable, Equatable, Sendable {
  package static let agingRange = 1...1440

  package var iosLimit = 2
  package var androidLimit = 2
  package var policy = QueuePolicy.balanced
  package var agingMinutes = 5
  package var maxBypasses = 3

  package init() {}

  package func limit(_ platform: Platform) -> Int {
    platform == .ios ? iosLimit : androidLimit
  }

  package func prioritySummary(in lang: AppLanguage) -> String {
    if maxBypasses == 1 {
      return lang("Shortest first. Priority after \(agingMinutes) min or one skip.")
    }
    return lang("Shortest first. Priority after \(agingMinutes) min or \(maxBypasses) skips.")
  }

  func validate() throws {
    guard iosLimit >= 0, androidLimit >= 0 else {
      throw StandError(
        AppLanguage.current("Limits cannot be negative. Use 0 to pause new assignments.")
      )
    }
    guard Self.agingRange.contains(agingMinutes), maxBypasses > 0 else {
      throw StandError(
        AppLanguage.current("Set a wait threshold of 1–1440 minutes and allow at least one skip.")
      )
    }
  }
}

struct CreationFailure: Codable, Equatable, Sendable {
  let message: String
  let retryAt: Date
}

package struct Device: Codable, Sendable, Equatable {
  package let platform: Platform
  package let id: String
  package let name: String
  package let version: String
  package let booted: Bool
  package var blocker: String?
  package var externalOwner: String?
  var lastBusyAt: Date?
  var observation: ActivitySample?
  var releasedApp: Bool?
  package var usage: UsageState?

  package var key: String { platform.rawValue + "/" + (platform == .ios ? id : name) }

  package var commandEnvironment: [String: String] {
    var values = [
      "DEVICESTAND_PLATFORM": platform.rawValue,
      "DEVICESTAND_ID": id,
      "DEVICESTAND_NAME": name,
    ]
    switch platform {
    case .ios: values["IOS_UDID"] = id
    case .android: values["ANDROID_SERIAL"] = booted ? id : "avd:" + name
    }
    return values
  }
}

package struct Inventory: Codable, Equatable, Sendable {
  package var devices: [Device] = []
  package var warnings: [String] = []
  package var checkedAt = Date.distantPast
  var awakeTime: TimeInterval?
  var needsRefresh: Bool?
  var returnedKeys: Set<String>?
  var unavailableIOS: Int?
  var failedPlatforms: [Platform]?

  func cannotProvision(_ platform: Platform) -> Bool {
    failedPlatforms?.contains(platform) == true
      || devices.contains {
        $0.platform == platform && $0.blocker != nil && $0.blocker != "live-owner"
          && $0.blocker != "activity"
      }
  }
}

package struct StandError: LocalizedError, Sendable {
  package let message: String
  package let code: Int32
  package var errorDescription: String? { message }

  package init(_ message: String, code: Int32 = 1) {
    self.message = message
    self.code = code
  }
}

package enum Source: String, Codable, Sendable {
  case app, acquire, run
}

package enum RequestApp: String, Codable, CaseIterable, Sendable {
  case deviceStand, t3, codex, claude, cli

  package var title: String {
    switch self {
    case .deviceStand: "DeviceStand"
    case .t3: "T3 Code"
    case .codex: "Codex"
    case .claude: "Claude Code"
    case .cli: "CLI"
    }
  }

  static func detect(in environment: [String: String]) -> Self {
    if environment["T3CODE_THREAD_ID"] != nil { return .t3 }
    if environment["CLAUDECODE"] == "1" { return .claude }
    if environment["CODEX_THREAD_ID"] != nil || environment["CODEX_SESSION_ID"] != nil {
      return .codex
    }
    return .cli
  }
}

struct Client: Codable, Equatable, Sendable {
  let pid: pid_t
  let started: Int64

  static func lookup(_ pid: pid_t) throws -> Client? {
    guard let info = try process(pid) else { return nil }
    let date = info.kp_proc.p_starttime
    return Client(pid: pid, started: Int64(date.tv_sec) * 1_000_000 + Int64(date.tv_usec))
  }

  static func borrower(for app: RequestApp) throws -> Client? {
    let name: String
    switch app {
    case .claude: name = "claude"
    case .codex: name = "codex"
    case .t3, .deviceStand: return nil
    case .cli:
      let session = getsid(0)
      guard session > 0, session != getpgrp(), try process(session)?.hasTerminal == true else {
        return nil
      }
      return try lookup(session)
    }
    var pid = getppid()
    while pid > 1, let info = try process(pid) {
      if info.hasTerminal, info.name == name { return try lookup(pid) }
      pid = info.kp_eproc.e_ppid
    }
    return nil
  }

  private static func process(_ pid: pid_t) throws -> kinfo_proc? {
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    if sysctl(&mib, 4, &info, &size, nil, 0) != 0 {
      if errno == ESRCH { return nil }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    guard size > 0, info.kp_proc.p_stat != SZOMB else { return nil }
    return info
  }
}

extension kinfo_proc {
  fileprivate var hasTerminal: Bool { kp_eproc.e_tdev != -1 }

  fileprivate var name: String {
    withUnsafeBytes(of: kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
  }
}

package struct Reservation: Codable, Equatable, Sendable {
  package let device: Device
  package let since: Date
  package var expiresAt: Date?

  func covers(_ candidate: Device) -> Bool {
    device.key == candidate.key
      || (device.platform == candidate.platform && device.id == candidate.id)
  }
}

struct HostSession: Codable, Equatable, Sendable {
  var closedAt: Date?
}

package struct Request: Codable, Identifiable, Equatable, Sendable {
  package let id: String
  package let owner: String
  package let source: Source
  package let platform: Platform
  package let target: String?
  package let createdAt: Date
  package let deadline: Date
  package let duration: Int
  package var reservation: Reservation?
  var client: Client?
  var borrower: Client?
  var session: HostSession?
  package var bypasses: Int?
  var requestApp: RequestApp?

  package var requester: RequestApp {
    source == .app ? .deviceStand : requestApp ?? .cli
  }

  package var estimatedMinutes: Int { (duration + 59) / 60 }

  func matches(_ device: Device) -> Bool {
    platform == device.platform && (target == nil || target == device.key)
  }

  package func protected(by settings: PoolSettings, at now: Date = Date()) -> Bool {
    settings.policy == .balanced && reservation == nil
      && (now.timeIntervalSince(createdAt) >= Double(settings.agingMinutes) * 60
        || (bypasses ?? 0) >= settings.maxBypasses)
  }

  static func digest(_ token: String) -> String {
    SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  package var targetLabel: String {
    target.map { String($0.dropFirst(platform.rawValue.count + 1)) } ?? platform.title
  }
}

package struct IdleDevice: Encodable, Equatable, Sendable {
  package let device: Device
  package let idleSince: Date
  package var stopped = false
  package var error: String?
}

package struct Board: Codable, Equatable, Sendable {
  package var inventory = Inventory()
  package var requests: [Request] = []

  package init() {}

  private var configuration: PoolSettings?
  var creationFailures: [String: CreationFailure]?
  var pendingHistory: [CompletedReservation]?
  package internal(set) var historyRevision: UUID?

  package var settings: PoolSettings {
    get { configuration ?? PoolSettings() }
    set { configuration = newValue }
  }

  package var warnings: [String] {
    var messages =
      inventory.warnings
      + Platform.allCases.compactMap {
        creationFailures?[$0.rawValue]?.message
      }
    if pendingHistory != nil {
      messages.append(
        AppLanguage.current("Couldn’t save reservation history. Will retry on the next refresh.")
      )
    }
    return messages
  }

  package var waiting: [Request] {
    ranked(at: Date()).map { requests[$0] }
  }

  private func ranked(at now: Date) -> [Int] {
    let pending = requests.indices.filter { requests[$0].reservation == nil }
    guard settings.policy == .balanced else { return pending }
    return pending.sorted { a, b in
      let first = requests[a].protected(by: settings, at: now)
      let second = requests[b].protected(by: settings, at: now)
      if first != second { return first }
      if first || requests[a].duration == requests[b].duration { return a < b }
      return requests[a].duration < requests[b].duration
    }
  }

  package func deviceCount(_ platform: Platform) -> Int {
    inventory.devices.filter { $0.platform == platform }.count
      + (platform == .ios ? inventory.unavailableIOS ?? 0 : 0)
  }

  package func availableSlots(_ platform: Platform) -> Int {
    let leases = requests.filter { $0.platform == platform && $0.reservation != nil }.count
    let external = inventory.devices
      .filter {
        $0.platform == platform && $0.blocker != nil && holder(of: $0) == nil
      }
      .count
    return max(0, settings.limit(platform) - leases - external)
  }

  package func holder(of device: Device) -> Request? {
    requests.first { $0.reservation?.covers(device) == true }
  }

  func idleDevices(before cutoff: Date, lastUse: [String: Date]) -> [IdleDevice] {
    var used = lastUse
    for entry in pendingHistory ?? [] {
      used[entry.deviceKey] = max(entry.endedAt, used[entry.deviceKey] ?? .distantPast)
    }
    return inventory.devices.compactMap { device in
      guard device.booted, device.blocker == nil, device.observation == nil, device.usage == nil,
        holder(of: device) == nil,
        !waiting.contains(where: { $0.matches(device) }),
        inventory.devices.filter({ $0.platform == device.platform && $0.name == device.name })
          .count == 1,
        let end = used[device.platform.rawValue + "/" + device.name],
        max(end, device.lastBusyAt ?? .distantPast) <= cutoff
      else { return nil }
      return IdleDevice(device: device, idleSince: max(end, device.lastBusyAt ?? .distantPast))
    }
  }

  mutating func finish(
    at index: Int,
    now: Date,
    reason: CompletedReservation.Reason = .returned
  ) {
    let request = requests.remove(at: index)
    inventory.needsRefresh = true
    guard let lease = request.reservation else { return }
    if pendingHistory == nil { pendingHistory = [] }
    let entry = CompletedReservation(
      request: request,
      lease: lease,
      now: now,
      reason: reason
    )
    pendingHistory?.append(entry)
    let key = lease.device.key
    if [.expired, .borrowerExited].contains(entry.reason) {
      inventory.returnedKeys?.remove(key)
      for index in inventory.devices.indices where inventory.devices[index].key == key {
        inventory.devices[index].releasedApp = nil
        inventory.devices[index].usage = nil
      }
    } else {
      if inventory.returnedKeys == nil { inventory.returnedKeys = [] }
      inventory.returnedKeys?.insert(key)
    }
  }

  mutating func prune(now: Date) throws {
    for index in requests.indices.reversed() {
      let request = requests[index]
      if let expiry = request.reservation?.expiresAt, expiry <= now {
        finish(at: index, now: now)
      } else if request.reservation == nil, request.deadline <= now {
        finish(at: index, now: now)
      } else if let client = request.client,
        try Client.lookup(client.pid)?.started != client.started
      {
        finish(at: index, now: now, reason: .borrowerExited)
      }
    }
  }

  @discardableResult
  mutating func admit(caller: String?, now: Date) -> Platform? {
    var free = inventory.devices.filter { $0.blocker == nil && holder(of: $0) == nil }
    var slots = Dictionary(uniqueKeysWithValues: Platform.allCases.map { ($0, availableSlots($0)) })
    var order = ranked(at: now)
    var growth: Platform?
    while let index = order.first {
      order.removeFirst()
      let request = requests[index]
      let platform = request.platform
      guard slots[platform, default: 0] > 0 else { continue }
      let accepts = request.id == caller || request.source == .app
      let pins = order.compactMap { requests[$0].target }
      let candidates = free.indices.filter { request.matches(free[$0]) }
      guard
        let slot = candidates.max(by: {
          (pins.firstIndex(of: free[$0].key) ?? Int.max)
            < (pins.firstIndex(of: free[$1].key) ?? Int.max)
        })
      else {
        if accepts,
          growth == nil,
          request.target == nil,
          request.deadline > now,
          deviceCount(platform) < settings.limit(platform),
          !inventory.cannotProvision(platform),
          !requests.contains(where: { other in
            guard other.platform == platform, let lease = other.reservation else { return false }
            return !inventory.devices.contains(where: lease.covers)
          }),
          (creationFailures?[platform.rawValue]?.retryAt ?? .distantPast) <= now
        {
          growth = platform
        }
        continue
      }
      let device = free.remove(at: slot)
      slots[platform, default: 0] -= 1
      guard accepts else { continue }
      requests[index].reservation = Reservation(
        device: device,
        since: now,
        expiresAt: request.source == .run ? nil : now.addingTimeInterval(Double(request.duration))
      )
      if request.source != .run { requests[index].client = request.borrower }
      if settings.policy == .balanced {
        var rerank = false
        for other in order where other < index && requests[other].matches(device) {
          requests[other].bypasses = (requests[other].bypasses ?? 0) + 1
          if requests[other].bypasses == settings.maxBypasses { rerank = true }
        }
        if rerank {
          let remaining = Set(order)
          order = ranked(at: now).filter { remaining.contains($0) }
        }
      }
    }
    return growth
  }

  mutating func change(id: String, source: Source, extend: Int?, now: Date) throws {
    guard let index = requests.firstIndex(where: { $0.id == id && $0.source == source }) else {
      throw StandError(
        AppLanguage.current(
          "Reservation not found. It was released, expired or the key is incorrect."
        )
      )
    }
    if let extend {
      guard let end = requests[index].reservation?.expiresAt,
        Order.durationRange.contains(extend)
      else {
        throw StandError(
          AppLanguage.current("Only timed reservations can be extended, by 1–86400 seconds.")
        )
      }
      requests[index].reservation?.expiresAt = max(end, now).addingTimeInterval(Double(extend))
      requests[index].session = nil
    } else {
      finish(at: index, now: now)
    }
  }
}
