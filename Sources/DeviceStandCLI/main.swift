import Darwin
import DeviceStandCore
import Foundation

private let defaults = PoolSettings()
private let usage = """
  DeviceStand · 이 Mac의 iOS Simulator / Android Emulator 대기열

    devicestand status [--json]
    devicestand config [--ios 수] [--android 수] [--policy balanced|fifo]
                       [--aging-minutes 분] [--max-bypasses 횟수] [--json]
    devicestand acquire ios|android [옵션] [--ttl 초] [--json]
    devicestand renew <예약 키> [--minutes 분 | --ttl 초] [--json]
    devicestand release <예약 키> [--json]
    devicestand run ios|android [옵션] -- <명령> [인자 ...]

  옵션
    --device ID|이름   기존 기기 지정 (기본: 먼저 쓸 수 있는 기기)
    --owner 작업명     대기열 표시 이름 (기본: 현재 디렉터리)
    --requester 앱     요청 앱 표시 (t3, codex, claude, cli, 생략 시 자동 판별)
    --wait 초          최대 대기 시간 (기본: \(Order.defaultWait), 0: 한 번만 시도)
    --minutes 분       예약 시간 또는 run 예상 시간 \
  (기본: \(Order.defaultMinutes)분, 최대: \(Order.minuteRange.upperBound)분)
    --ttl 초           acquire / renew의 예약 시간을 초로 지정 (--minutes와 택일)

  상한은 기본 iOS \(defaults.iosLimit)대, Android \(defaults.androidLimit)대입니다. 0은 해당 플랫폼의 신규 배정을 멈춥니다.
  balanced는 짧은 요청을 우선하되 기본 \(defaults.agingMinutes)분 대기 또는 \
  \(defaults.maxBypasses)번 추월 후 접수순으로 보호합니다.
  fifo는 사용 가능한 기기에 접수순으로 배정합니다. 실행 중인 작업은 중단하지 않습니다.

  여러 단계 작업에는 acquire → 호스트에서 열기 → 호스트에서 닫기 → release.
  단일 명령은 run으로 실행하면 종료 시 자동 반납합니다. 대기는 Ctrl+C로 취소합니다.
  상한 안에서 새 기기가 필요하면 생성합니다. 새 iOS 기기만 최초 등록을 위해 한 번 부팅합니다.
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

private func time(_ date: Date) -> String {
  date.formatted(date: .omitted, time: .standard)
}

private func status(json: Bool) throws {
  let board = try Stand.status(refresh: true)
  let waiting = board.waiting
  if json {
    struct Report: Encodable {
      let devices: [Device]
      let settings: PoolSettings
      let availableSlots: [String: Int]
      let protectedRequests: [String]
      let requests: [Request]
      let warnings: [String]
      let checkedAt: Date
    }
    try printJSON(
      Report(
        devices: board.inventory.devices,
        settings: board.settings,
        availableSlots: [
          "ios": board.availableSlots(.ios), "android": board.availableSlots(.android),
        ],
        protectedRequests: waiting.filter { $0.protected(by: board.settings) }.map(\.id),
        requests: board.requests.filter { $0.reservation != nil } + waiting,
        warnings: board.warnings,
        checkedAt: board.inventory.checkedAt
      )
    )
    return
  }
  print(
    "등록 / 상한  iOS \(board.deviceCount(.ios))/\(board.settings.iosLimit)"
      + " · Android \(board.deviceCount(.android))/\(board.settings.androidLimit)"
      + " · \(board.settings.policy.title)"
  )
  for message in board.warnings { print("! " + message) }
  for device in board.inventory.devices {
    let holder = board.holder(of: device)
    var state: [String] = []
    if let holder {
      let end = holder.reservation?.expiresAt.map { time($0) + "까지" } ?? "명령 실행 중"
      state.append("예약: \(holder.owner) (\(end))")
    }
    if let blocker = device.blocker { state.append("호스트: \(device.externalOwner ?? blocker)") }
    if state.isEmpty {
      state.append(board.availableSlots(device.platform) == 0 ? "상한 도달" : "사용 가능")
    }
    print(
      "\(device.platform.title)  \(device.name)  \(device.booted ? "실행 중" : "꺼짐")"
        + "  \(state.joined(separator: " / "))"
    )
    print("  \(device.id)")
  }
  for request in board.requests {
    if let reservation = request.reservation,
      !board.inventory.devices.contains(where: { board.holder(of: $0)?.id == request.id })
    {
      print("목록에서 사라진 기기 예약: \(reservation.device.name) · \(request.owner)")
    }
  }
  print("대기 \(waiting.count)건")
  for (index, ticket) in waiting.enumerated() {
    let priority = ticket.protected(by: board.settings) ? " · 대기 보호" : ""
    print(
      "  \(index + 1). \(ticket.owner) · \(ticket.targetLabel)"
        + " · 예상 \(ticket.estimatedMinutes)분\(priority) · \(time(ticket.deadline))까지 대기"
    )
  }
}

private func receipt(_ reservation: Reservation, key: String, json: Bool) throws {
  struct Receipt: Encodable {
    let lease: String
    let hostId = "local"
    let device: Device
    let expiresAt: Date?
  }
  if json {
    try printJSON(Receipt(lease: key, device: reservation.device, expiresAt: reservation.expiresAt))
  } else {
    print("\(reservation.device.name)  \(reservation.device.id)  (local)")
    if let end = reservation.expiresAt { print("예약 만료: \(time(end))") }
    print("연장: devicestand renew \(key)")
    print("반납: devicestand release \(key)")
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
  let action = args.popFirst() ?? "help"
  if ["help", "--help", "-h"].contains(action) || args.first == "--help" {
    print(usage)
    return
  }
  let invalid = StandError("사용법을 확인하세요: devicestand --help", code: EX_USAGE)
  guard ["status", "config", "acquire", "run", "renew", "release"].contains(action) else {
    throw invalid
  }
  var json = false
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
    print("iOS 상한 \(settings.iosLimit)대 · Android 상한 \(settings.androidLimit)대")
    print("배정: \(settings.policy.title) (\(settings.policy.rawValue))")
    if settings.policy == .balanced {
      print("대기 보호: \(settings.agingMinutes)분 대기 또는 \(settings.maxBypasses)번 추월")
    }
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
      print("반납했습니다.")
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
      throw StandError("대기 시간이 끝났습니다. 배정된 기기가 없습니다.", code: EX_TEMPFAIL)
    }
    ticket = next
    if ticket.reservation == nil, !announced {
      log("\(ticket.targetLabel) 대기 중 · \(time(ticket.deadline))까지 · Ctrl+C로 취소")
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
