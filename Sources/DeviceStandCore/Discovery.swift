import Foundation

struct Discovery {
  private let files = FileManager.default
  private let home = FileManager.default.homeDirectoryForCurrentUser
  private var environment = ProcessInfo.processInfo.environment

  private var sdk: String {
    environment["ANDROID_HOME"] ?? environment["ANDROID_SDK_ROOT"] ?? home.path
      + "/Library/Android/sdk"
  }

  init() {
    environment["PATH"] = [
      "/usr/bin", "/bin", "/usr/sbin", "/sbin", home.path + "/.local/bin",
      "/opt/homebrew/bin", "/usr/local/bin", home.path + "/.asdf/shims",
      environment["PATH"] ?? "",
    ]
    .joined(separator: ":")
  }

  private func output(_ path: String, _ arguments: [String], creating: Bool = false) throws -> Data
  {
    let process = Process()
    let pipe = Pipe()
    let executable = URL(fileURLWithPath: path)
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = home
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = creating ? pipe : FileHandle.nullDevice
    try process.run()
    let timeout = DispatchWorkItem {
      if process.isRunning { process.terminate() }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + (creating ? 30 : 6), execute: timeout)
    defer { timeout.cancel() }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      if creating, !data.isEmpty {
        let detail = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
          .suffix(3).joined(separator: " ")
        throw StandError(String(detail.prefix(320)).replacingOccurrences(of: home.path, with: "~"))
      }
      throw StandError(
        "\(executable.lastPathComponent) \(arguments.joined(separator: " "))"
          + " (종료 \(process.terminationStatus))"
      )
    }
    return data
  }

  private func ios(_ inventory: inout Inventory) throws {
    struct Simulator: Decodable {
      let udid: String
      let name: String
      let state: String
      let isAvailable: Bool
      let lastUsedAt: String?
      let lastBootedAt: String?
    }
    struct Listing: Decodable {
      let devices: [String: [Simulator]]
    }
    let result = try JSONDecoder()
      .decode(
        Listing.self,
        from: output("/usr/bin/xcrun", ["simctl", "list", "devices", "--json"])
      )
    for (runtime, simulators) in result.devices {
      guard let range = runtime.range(of: ".SimRuntime.iOS-") else { continue }
      let version = runtime[range.upperBound...].replacingOccurrences(of: "-", with: ".")
      for simulator in simulators {
        guard simulator.isAvailable else {
          inventory.unavailableIOS = (inventory.unavailableIOS ?? 0) + 1
          continue
        }
        var blocker = ["Booted", "Shutdown"].contains(simulator.state) ? nil : simulator.state
        if simulator.state == "Shutdown", simulator.lastUsedAt == nil,
          simulator.lastBootedAt == nil,
          simulator.name.contains(" · DeviceStand ")
        {
          blocker = "registration-required"
          inventory.warnings.append("\(simulator.name) · 최초 부팅이 완료되지 않아 배정을 보류합니다.")
        }
        inventory.devices.append(
          Device(
            platform: .ios,
            id: simulator.udid,
            name: simulator.name,
            version: "iOS " + version,
            booted: simulator.state == "Booted",
            blocker: blocker
          )
        )
      }
    }
  }

  private func android() throws -> [Device] {
    let adb = sdk + "/platform-tools/adb"
    let emulator = sdk + "/emulator/emulator"
    guard files.isExecutableFile(atPath: adb), files.isExecutableFile(atPath: emulator) else {
      throw StandError("Android SDK의 adb와 emulator를 확인하세요.")
    }
    func lines(_ path: String, _ args: [String]) throws -> [String] {
      try String(decoding: output(path, args), as: UTF8.self)
        .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }
    var names = Set(try lines(emulator, ["-list-avds"]))
    var active: [String: String] = [:]
    for device in try lines(adb, ["devices"]) where device.hasPrefix("emulator-") {
      let parts = device.split(whereSeparator: \.isWhitespace)
      guard let serial = parts.first.map(String.init),
        parts.dropFirst().first == "device",
        let name = try lines(adb, ["-s", serial, "emu", "avd", "name"]).first,
        !name.isEmpty,
        !name.hasPrefix("KO"),
        name != "OK",
        active[name] == nil
      else {
        throw StandError("실행 중인 에뮬레이터의 AVD 이름 또는 연결 상태가 불확실합니다.")
      }
      names.insert(name)
      active[name] = serial
    }
    return names.map { name in
      Device(
        platform: .android,
        id: active[name] ?? name,
        name: name,
        version: "Android",
        booted: active[name] != nil
      )
    }
  }

  struct HostStatus: Decodable {
    struct Status: Decodable {
      struct Entry: Decodable {
        struct Target: Decodable {
          let id: String
          let name: String?
          let platform: String
          let kind: String
        }
        struct Owner: Decodable {
          let session: String?
          let workspace: String?
        }
        let device: Target
        let acquirable: Bool
        let blockedBy: String?
        let owner: Owner?
      }
      let devices: [Entry]
    }
    let success: Bool
    let data: Status

    func apply(to devices: inout [Device]) throws {
      guard success else { throw StandError("agent-device 상태 조회에 실패했습니다.") }
      for entry in data.devices where !entry.acquirable {
        let target = entry.device
        let platform: Platform
        switch (target.platform, target.kind) {
        case ("ios", "simulator"), ("apple", "simulator"): platform = .ios
        case ("android", "emulator"): platform = .android
        default: continue
        }
        let candidates = devices.indices.filter { devices[$0].platform == platform }
        var matches = candidates.filter { devices[$0].id == target.id }
        if matches.isEmpty, platform == .android, let name = target.name {
          matches = candidates.filter { devices[$0].name == name }
          if matches.isEmpty {
            matches = candidates.filter {
              devices[$0].name.replacingOccurrences(of: "_", with: " ") == name
            }
          }
        }
        guard !matches.isEmpty else { continue }
        let owner = entry.owner
        let source = owner?.session?.hasPrefix("t3-") == true ? "T3" : "agent-device"
        let project = owner?.workspace.map { URL(fileURLWithPath: $0).lastPathComponent }
        let label = [source, project].compactMap { $0 }.joined(separator: " · ")
        let blocker = entry.blockedBy ?? "host"
        for index in matches {
          if blocker == "live-owner", let existing = devices[index].blocker,
            existing != "live-owner"
          {
            continue
          }
          devices[index].blocker = blocker
          devices[index].externalOwner = label
        }
      }
    }
  }

  private func ownership(_ inventory: inout Inventory) throws {
    let t3 =
      environment["T3CODE_HOME"].map { URL(fileURLWithPath: $0) }
      ?? home.appendingPathComponent(".t3")
    let tools = t3.appendingPathComponent("tools/agent-device")
    var candidates: [String] = []
    if files.fileExists(atPath: tools.path) {
      candidates = try files.contentsOfDirectory(atPath: tools.path)
        .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        .map { tools.appendingPathComponent($0).path + "/node_modules/.bin/agent-device" }
    }
    candidates += (environment["PATH"] ?? "").split(separator: ":")
      .filter { $0.hasPrefix("/") }.map { $0 + "/agent-device" }
    guard let cli = candidates.first(where: files.isExecutableFile(atPath:)) else {
      if files.fileExists(atPath: tools.path)
        || files.fileExists(atPath: home.path + "/.agent-device/device-claims")
      {
        throw StandError("agent-device 실행 파일이 없습니다.")
      }
      inventory.warnings.append("agent-device 미설치 · DeviceStand 예약만 확인합니다.")
      return
    }
    let result = try JSONDecoder()
      .decode(
        HostStatus.self,
        from: output(cli, ["device", "status", "--json"])
      )
    try result.apply(to: &inventory.devices)
  }

  func create(_ platform: Platform, inventory: Inventory) throws -> String {
    let names = Set(inventory.devices.filter { $0.platform == platform }.map(\.name))
    func uniqueName(_ prefix: String) -> String {
      var number = names.count + 1
      while names.contains(prefix + String(number)) { number += 1 }
      return prefix + String(number)
    }

    switch platform {
    case .ios:
      struct Runtime: Decodable {
        struct DeviceType: Decodable {
          let name: String
          let identifier: String
          let productFamily: String?
        }
        let identifier: String
        let version: String
        let isAvailable: Bool
        let supportedDeviceTypes: [DeviceType]?
      }
      struct Listing: Decodable { let runtimes: [Runtime] }
      let list = try JSONDecoder()
        .decode(
          Listing.self,
          from: output("/usr/bin/xcrun", ["simctl", "list", "runtimes", "--json"])
        )
      let phones = list.runtimes.filter {
        $0.isAvailable && $0.identifier.contains(".SimRuntime.iOS-")
          && $0.supportedDeviceTypes?.contains { $0.productFamily == "iPhone" } == true
      }
      guard
        let runtime = phones.max(by: {
          $0.version.compare($1.version, options: .numeric) == .orderedAscending
        }), let type = runtime.supportedDeviceTypes?.first(where: { $0.productFamily == "iPhone" })
      else { throw StandError("설치된 iPhone 시뮬레이터 런타임이 없습니다.") }
      let name = uniqueName(type.name + " · DeviceStand ")
      let data = try output(
        "/usr/bin/xcrun",
        ["simctl", "create", name, type.identifier, runtime.identifier],
        creating: true
      )
      let ids = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        .compactMap { UUID(uuidString: String($0)) }
      guard ids.count == 1, let udid = ids.first?.uuidString,
        !inventory.devices.contains(where: {
          $0.platform == .ios && $0.id.caseInsensitiveCompare(udid) == .orderedSame
        })
      else {
        throw StandError("생성된 시뮬레이터 ID를 확인할 수 없습니다.")
      }
      _ = try output("/usr/bin/xcrun", ["simctl", "boot", udid], creating: true)
      return udid

    case .android:
      let name = uniqueName("DeviceStand_Android_")
      let tools = sdk + "/cmdline-tools"
      let versions = (try? files.contentsOfDirectory(atPath: tools)) ?? []
      let candidates =
        (["latest"] + versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending })
        .map { tools + "/" + $0 + "/bin/avdmanager" }
      guard let manager = candidates.first(where: files.isExecutableFile(atPath:)) else {
        throw StandError("Android SDK Command-line Tools의 avdmanager가 없습니다.")
      }
      #if arch(arm64)
        let abi = "arm64-v8a"
      #else
        let abi = "x86_64"
      #endif
      let images = sdk + "/system-images"
      let levels = try files.contentsOfDirectory(atPath: images)
        .filter { $0.hasPrefix("android-") }
        .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
      for level in levels {
        for tag in ["google_apis_playstore", "google_apis", "default"]
        where files.fileExists(atPath: "\(images)/\(level)/\(tag)/\(abi)/system.img") {
          _ = try output(
            manager,
            [
              "--silent", "create", "avd", "--name", name, "--device", "pixel_8",
              "--package", "system-images;\(level);\(tag);\(abi)",
            ],
            creating: true
          )
          return name
        }
      }
      throw StandError("설치된 Android 휴대전화 시스템 이미지(\(abi))가 없습니다.")
    }
  }

  func scan() -> Inventory {
    var result = Inventory()
    result.failedPlatforms = []
    do { try ios(&result) } catch {
      result.failedPlatforms?.append(.ios)
      result.warnings.append("iOS 조회 실패: " + error.localizedDescription)
    }
    do { result.devices += try android() } catch {
      result.failedPlatforms?.append(.android)
      result.warnings.append("Android 조회 실패: " + error.localizedDescription)
    }
    do { try ownership(&result) } catch {
      result.failedPlatforms = Platform.allCases
      result.warnings.append("점유 확인 실패 · 신규 배정 중지: " + error.localizedDescription)
      for index in result.devices.indices { result.devices[index].blocker = "unknown" }
    }
    result.devices.sort { left, right in
      if left.platform != right.platform { return left.platform == .ios }
      if left.booted != right.booted { return left.booted }
      if left.name != right.name {
        return left.name.localizedStandardCompare(right.name) == .orderedAscending
      }
      return left.id < right.id
    }
    result.checkedAt = Date()
    return result
  }
}
