import Darwin
import DeviceStandCore
import Foundation

private let lang = AppLanguage.current
private let defaults = PoolSettings()
private let usage = """
  DeviceStand · \(lang("Local queue for iOS simulators and Android emulators"))

    devicestand [--host SSH_ALIAS] status [--json]
    devicestand status --all [--json]
    devicestand config [--ios N] [--android N] [--policy balanced|fifo]
                       [--aging-minutes MIN] [--max-bypasses N] [--json]
    devicestand acquire ios|android [OPTIONS] [--ttl SEC] [--json]
    devicestand renew <LEASE> [--minutes MIN | --ttl SEC] [--json]
    devicestand release <LEASE> [--json]
    devicestand run ios|android [OPTIONS] -- <COMMAND> [ARGS ...]
    devicestand reclaim [--idle-minutes MIN] [--apply] [--json]
    devicestand device add ios|android
    devicestand device start|shutdown <ID|NAME>
    devicestand device delete <ID|NAME> --yes
    devicestand plugin list|add <FILE>|remove <ID> [--json]

  \(lang("Options"))
    --device ID|NAME   \(lang("Select an existing device. Default: first available."))
    --owner NAME       \(lang("Task name. Default: current directory."))
    --requester APP    \(lang("Requesting app: t3, codex, claude or cli. Detected automatically if omitted."))
    --wait SEC         \(lang("Wait up to \(Order.defaultWait) seconds by default. Use 0 to try once."))
    --minutes MIN      \(lang("Reservation or estimated run time in minutes. Default: \(Order.defaultMinutes). Maximum: \(Order.minuteRange.upperBound)."))
    --ttl SEC          \(lang("Duration in seconds for acquire or renew. Use instead of --minutes."))

  \(lang("Default limits: iOS \(defaults.iosLimit), Android \(defaults.androidLimit). Set 0 to pause new assignments."))
  balanced: \(defaults.prioritySummary(in: lang))
  fifo: \(lang("The oldest compatible request gets the next available device."))
  \(lang("Running tasks are never interrupted."))

  \(lang("For multiple steps, use acquire, open and close your host session, then use release."))
  \(lang("If the borrowing terminal, or Claude Code or Codex running in it, exits, acquire releases the device automatically. In T3 Code, unreleased devices return when the reservation expires."))
  \(lang("For one command, run releases the device automatically. Press Ctrl+C to stop waiting."))
  \(lang("reclaim lists running devices with no reservation or session since their last reservation ended. Add --apply to shut them down."))
  \(lang("Use device to add, start, shut down or delete devices on this Mac."))
  \(lang("Plugins are optional JSON files that release a device after its host session closes."))
  \(lang("New devices are created within the limit. Only new iOS simulators boot once for registration."))
  """

private func log(_ message: String) {
  FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func printJSON(_ value: some Encodable) throws {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  encoder.dateEncodingStrategy = .iso8601
  FileHandle.standardOutput.write(try encoder.encode(value) + Data([10]))
}

private struct HostReport: Encodable {
  let host: String
  let hostId: String
  let devices: [Device]
  let settings: PoolSettings
  let availableSlots: [String: Int]
  let protectedRequests: [String]
  let requests: [Request]
  let warnings: [String]
  let checkedAt: Date

  init(board: Board) {
    let remote = RemoteHost.current
    host = remote?.name ?? "local"
    hostId = remote?.hostId ?? "local"
    devices = board.inventory.devices
    settings = board.settings
    availableSlots = ["ios": board.availableSlots(.ios), "android": board.availableSlots(.android)]
    protectedRequests = board.waiting.filter { $0.protected(by: board.settings) }.map(\.id)
    requests = board.requests.filter { $0.reservation != nil } + board.waiting
    warnings = board.warnings
    checkedAt = board.inventory.checkedAt
  }
}

private func status(json: Bool) throws {
  let board = try Stand.status(refresh: true)
  let waiting = board.waiting
  if json { return try printJSON(HostReport(board: board)) }
  print(
    lang("Registered / limit") + "  iOS \(board.deviceCount(.ios))/\(board.settings.iosLimit)"
      + " · Android \(board.deviceCount(.android))/\(board.settings.androidLimit)"
      + " · \(board.settings.policy.title(in: lang))"
  )
  for message in board.warnings { print("! " + message) }
  for device in board.inventory.devices {
    let holder = board.holder(of: device)
    var state: [String] = []
    if let holder {
      let end =
        holder.reservation?.expiresAt.map { lang("Until \(lang.time($0))") }
        ?? lang("Until command ends")
      state.append(lang("In use by \(holder.owner)") + " (\(end))")
    }
    if let usage = device.usage {
      if holder == nil { state.append(usage.title(lang) + " · " + usage.detail(lang)) }
    } else if let blocker = device.blocker {
      state.append(lang("Host: \(device.externalOwner ?? blocker)"))
    }
    if state.isEmpty {
      state.append(
        board.availableSlots(device.platform) == 0 ? lang("At limit") : lang("Available")
      )
    }
    print(
      "\(device.platform.title)  \(device.name)  \(device.booted ? lang("Running") : lang("Off"))"
        + "  \(state.joined(separator: " / "))"
    )
    print("  \(device.id)")
  }
  for request in board.requests {
    if let reservation = request.reservation,
      !board.inventory.devices.contains(where: { board.holder(of: $0)?.id == request.id })
    {
      print(
        lang("Device in use no longer listed: \(reservation.device.name)") + " · \(request.owner)"
      )
    }
  }
  print(lang("Waiting: \(waiting.count)"))
  for (index, ticket) in waiting.enumerated() {
    let priority = ticket.protected(by: board.settings) ? " · " + lang("Priority") : ""
    print(
      "  \(index + 1). \(ticket.owner) · \(ticket.targetLabel)"
        + " · " + lang("\(ticket.estimatedMinutes) min") + priority
        + " · " + lang("Waiting until \(lang.time(ticket.deadline))")
    )
  }
}

private func receipt(_ reservation: Reservation, key: String, json: Bool) throws {
  struct Receipt: Encodable {
    let lease: String
    let hostId: String?
    let poolId: String?
    let sshAlias: String?
    let device: Device
    let expiresAt: Date?
  }
  if json {
    let remote = RemoteHost.current
    try printJSON(
      Receipt(
        lease: key,
        hostId: remote == nil ? "local" : remote?.t3HostId,
        poolId: remote?.hostId,
        sshAlias: remote?.sshAlias,
        device: reservation.device,
        expiresAt: reservation.expiresAt
      )
    )
  } else {
    print(
      "\(reservation.device.name)  \(reservation.device.id)  (\(RemoteHost.current?.name ?? "local"))"
    )
    if let end = reservation.expiresAt { print(lang("Expires: \(lang.time(end))")) }
    let cli = "devicestand" + (RemoteHost.current.map { " --host \($0.sshAlias)" } ?? "")
    print(lang("Extend") + ": \(cli) renew \(key)")
    print(lang("Release") + ": \(cli) release \(key)")
  }
}

private func execute(_ command: String, argc: Int, on device: Device) throws -> Never {
  for (key, value) in device.commandEnvironment {
    guard setenv(key, value, 1) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }
  execvp(command, CommandLine.unsafeArgv.advanced(by: Int(CommandLine.argc) - argc))
  let failure = errno
  throw StandError(
    "\(command): \(String(cString: strerror(failure)))",
    code: failure == ENOENT ? 127 : 126
  )
}

private func main() throws {
  var args = CommandLine.arguments.dropFirst()
  if args.first == "--host" {
    _ = args.popFirst()
    guard let name = args.popFirst() else { throw StandError("Missing SSH host.", code: EX_USAGE) }
    return try RemoteHost.$current.withValue(RemoteHost.load(name)) {
      try run(args)
    }
  }
  try run(args)
}

private func run(_ arguments: ArraySlice<String>) throws {
  var args = arguments
  let action = args.popFirst() ?? "help"
  if RemoteHost.current != nil
    && !["status", "acquire", "renew", "release", "reclaim", "help"].contains(action)
  {
    throw StandError(
      "For remote devices use status, acquire, renew, release or reclaim.",
      code: EX_USAGE
    )
  }
  if ["help", "--help", "-h"].contains(action) || args.first == "--help" {
    print(usage)
    return
  }
  let invalid = StandError(lang("For usage, run devicestand --help."), code: EX_USAGE)
  guard
    ["status", "config", "acquire", "run", "renew", "release", "reclaim", "plugin", "device"]
      .contains(action)
  else {
    throw invalid
  }
  var json = false
  if action == "status", args.contains("--all") {
    guard RemoteHost.current == nil,
      args.filter({ $0 == "--all" }).count == 1,
      args.allSatisfy({ ["--all", "--json"].contains($0) })
    else { throw invalid }
    let remotes = try RemoteHost.registered()
    var reports = [HostReport(board: try Stand.status(refresh: true))]
    for remote in remotes {
      try RemoteHost.$current.withValue(remote) {
        reports.append(HostReport(board: try Stand.status(refresh: true)))
      }
    }
    if args.contains("--json") { return try printJSON(reports) }
    for report in reports {
      print(
        "\(report.host): iOS \(report.availableSlots["ios", default: 0]) free / Android \(report.availableSlots["android", default: 0]) free"
      )
      for device in report.devices {
        let state =
          if report.requests.contains(where: { $0.reservation?.device.key == device.key }) {
            lang("In Use")
          } else if let usage = device.usage {
            usage.title(lang)
          } else if device.blocker == "unknown" {
            lang("Unknown")
          } else if device.externalOwner != nil {
            lang("In use elsewhere")
          } else if device.blocker != nil {
            lang("Preparing")
          } else {
            device.booted ? lang("Running") : lang("Off")
          }
        print("  \(device.name) · \(state)")
      }
      for warning in report.warnings { print("! " + warning) }
    }
    return
  }
  if action == "config" {
    let settings = try Stand.configure { settings in
      while let option = args.popFirst() {
        if option == "--json" {
          json = true
          continue
        }
        guard let value = args.popFirst() else { throw invalid }
        if option == "--policy" {
          guard let policy = QueuePolicy(rawValue: value) else { throw invalid }
          settings.policy = policy
          continue
        }
        guard let count = Int(value) else { throw invalid }
        switch option {
        case "--ios": settings.iosLimit = count
        case "--android": settings.androidLimit = count
        case "--aging-minutes": settings.agingMinutes = count
        case "--max-bypasses": settings.maxBypasses = count
        default: throw invalid
        }
      }
    }
    if json { return try printJSON(settings) }
    print("iOS: \(settings.iosLimit) · Android: \(settings.androidLimit)")
    print(lang("Scheduling") + ": \(settings.policy.title(in: lang)) (\(settings.policy.rawValue))")
    if settings.policy == .balanced {
      print(settings.prioritySummary(in: lang))
    }
    return
  }
  if action == "device" {
    guard let verb = args.popFirst(), let value = args.popFirst() else { throw invalid }
    if verb == "add" {
      guard let platform = Platform(rawValue: value), args.isEmpty else { throw invalid }
      try Stand.addDevice(platform)
    } else {
      guard let change = DeviceAction(rawValue: verb) else { throw invalid }
      if change == .delete {
        guard args.popFirst() == "--yes" else {
          throw StandError(
            lang("Add --yes to permanently delete the device and its data."),
            code: EX_USAGE
          )
        }
      }
      guard args.isEmpty else { throw invalid }
      try Stand.manage(change, device: value)
    }
    return try status(json: false)
  }
  if action == "plugin" {
    if args.last == "--json" {
      json = true
      args.removeLast()
    }
    let plugins: [Plugin]
    switch (args.popFirst(), args.popFirst(), args.isEmpty) {
    case ("list", nil, true): plugins = try Plugin.installed()
    case ("add", let path?, true): plugins = [try Plugin.add(path)]
    case ("remove", let id?, true):
      try Plugin.remove(id)
      plugins = try Plugin.installed()
    default: throw invalid
    }
    if json { return try printJSON(plugins) }
    if plugins.isEmpty { print(lang("No plugins installed.")) }
    for plugin in plugins {
      print("\(plugin.id)  \(plugin.name)  \(plugin.releaseAfterSessionCloseSeconds)s")
    }
    return
  }
  if action == "reclaim" {
    var idleMinutes = 60
    var apply = false
    while let option = args.popFirst() {
      switch option {
      case "--json": json = true
      case "--apply": apply = true
      case "--idle-minutes":
        guard let minutes = args.popFirst().flatMap(Int.init), Order.minuteRange.contains(minutes)
        else { throw invalid }
        idleMinutes = minutes
      default: throw invalid
      }
    }
    let idle = try Stand.reclaim(idleMinutes: idleMinutes, apply: apply)
    if json {
      try printJSON(idle)
    } else if idle.isEmpty {
      print(lang("No idle devices."))
    }
    for entry in idle where !json {
      let since = lang("Idle since \(entry.idleSince.formatted(.dateTime.locale(lang.locale)))")
      let state = entry.error ?? lang(entry.stopped ? "Shut down" : "Running")
      print("\(entry.device.platform.title)  \(entry.device.name)  \(state) · \(since)")
    }
    if idle.contains(where: { $0.error != nil }) { exit(1) }
    return
  }
  let target = action == "status" ? nil : args.popFirst()
  var device: String?
  var requester: RequestApp?
  var owner = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).lastPathComponent
  var wait = Order.defaultWait
  var duration: Int?
  var command: String?
  let joining = ["run", "acquire"].contains(action)
  options: while let option = args.popFirst() {
    switch option {
    case "--json" where action != "run": json = true
    case "--device" where joining:
      guard let value = args.popFirst() else { throw invalid }
      device = value
    case "--owner" where joining:
      guard let value = args.popFirst() else { throw invalid }
      owner = value
    case "--requester" where joining:
      guard requester == nil, let value = args.popFirst().flatMap(RequestApp.init(rawValue:)),
        value != .deviceStand
      else { throw invalid }
      requester = value
    case "--wait" where joining:
      guard let value = args.popFirst().flatMap(Int.init) else { throw invalid }
      wait = value
    case "--minutes" where joining || action == "renew":
      guard duration == nil, let minutes = args.popFirst().flatMap(Int.init),
        Order.minuteRange.contains(minutes)
      else { throw invalid }
      duration = minutes * 60
    case "--ttl" where ["renew", "acquire"].contains(action):
      guard duration == nil, let value = args.popFirst().flatMap(Int.init) else { throw invalid }
      duration = value
    case "--" where action == "run":
      command = args.first
      break options
    default: throw invalid
    }
  }
  if action == "status" { return try status(json: json) }
  guard let target else { throw invalid }
  if !joining {
    if let updated = try Stand.change(
      token: target,
      extend: action == "renew" ? (duration ?? Order.defaultMinutes * 60) : nil
    ),
      let reservation = updated.reservation
    {
      try receipt(reservation, key: target, json: json)
    } else if json {
      try printJSON(["released": true])
    } else {
      print(lang("Released"))
    }
    return
  }
  guard let platform = Platform(rawValue: target), action != "run" || command != nil else {
    throw invalid
  }
  var order = Order(
    platform,
    device: device,
    owner: owner,
    source: action == "run" ? .run : .acquire
  )
  order.requester = requester
  order.wait = wait
  if let duration { order.duration = duration }
  var ticket = try Stand.join(order)
  var announced = false
  while ticket.reservation == nil {
    Thread.sleep(forTimeInterval: announced ? 0.5 : 0.15)
    guard let next = try Stand.poll(order) else {
      throw StandError(lang("The wait timed out. No device was assigned."), code: EX_TEMPFAIL)
    }
    ticket = next
    if ticket.reservation == nil, !announced {
      log(
        lang(
          "Waiting for \(ticket.targetLabel) until \(lang.time(ticket.deadline)). Press Ctrl+C to cancel."
        )
      )
      for warning in try Stand.status().warnings { log(warning) }
      announced = true
    }
  }
  guard let reservation = ticket.reservation else { throw invalid }
  if let command {
    try execute(command, argc: args.count, on: reservation.device)
  }
  try receipt(reservation, key: order.token, json: json)
}

do {
  try main()
} catch {
  log("devicestand: " + error.localizedDescription)
  exit((error as? StandError)?.code ?? 1)
}
