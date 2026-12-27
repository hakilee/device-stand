import Foundation

struct Discovery {
  private let files = FileManager.default
  private let home = FileManager.default.homeDirectoryForCurrentUser
  private var environment = ProcessInfo.processInfo.environment
  private let remote = RemoteHost.current

  private func remoteOutput(_ command: String, _ arguments: [String]) throws -> Data {
    guard let remote else {
      throw StandError(AppLanguage.current("Remote device host is not configured."))
    }
    let quoted = arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    return try output(
      "/usr/bin/ssh",
      [
        "-o", "BatchMode=yes", "-o", "ConnectTimeout=4", "--", remote.alias,
        #"""
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH";
        if [ -z "$ANDROID_HOME" ]; then
          if [ -n "$ANDROID_SDK_ROOT" ]; then ANDROID_HOME="$ANDROID_SDK_ROOT";
          elif [ "$(uname -s)" = Darwin ]; then ANDROID_HOME="$HOME/Library/Android/sdk";
          else ANDROID_HOME="$HOME/Android/Sdk"; fi;
        fi;
        export ANDROID_HOME;
        """# + " " + ([command] + quoted).joined(separator: " "),
      ]
    )
  }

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
          + " (\(process.terminationStatus))"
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
        from: remote == nil
          ? output("/usr/bin/xcrun", ["simctl", "list", "devices", "--json"])
          : remoteOutput("/usr/bin/xcrun", ["simctl", "list", "devices", "--json"])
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
          inventory.warnings.append(
            AppLanguage.current(
              "\(simulator.name) won’t be assigned until its first startup finishes."
            )
          )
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
    let adb = "/platform-tools/adb"
    let emulator = "/emulator/emulator"
    if remote == nil,
      !files.isExecutableFile(atPath: sdk + adb) || !files.isExecutableFile(atPath: sdk + emulator)
    {
      throw StandError(AppLanguage.current("Check adb and emulator in the Android SDK."))
    }
    func lines(_ path: String, _ args: [String]) throws -> [String] {
      let data =
        try remote == nil
        ? output(sdk + path, args)
        : remoteOutput("\"$ANDROID_HOME\"" + path, args)
      return String(decoding: data, as: UTF8.self)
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
        throw StandError(
          AppLanguage.current("Couldn’t verify the running emulator’s AVD name or connection.")
        )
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
      guard success else {
        throw StandError(AppLanguage.current("Couldn’t check agent-device status."))
      }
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
    if let remote {
      let reports = try remoteOutput(
        #"""
        sh -ec '
        if ! command -v agent-device >/dev/null 2>&1; then
          [ ! -d "$HOME/.agent-device/device-claims" ] || exit 1
          [ ! -d "$HOME/.t3/userdata/device/agent-device" ] || exit 1
          [ ! -d "$HOME/.t3/device/hosts" ] || exit 1
          printf "standalone"
          exit 0
        fi
        agent-device device status --json
        printf "\036"
        for state in "$HOME/.t3/userdata/device/agent-device" "$HOME/.t3/device/hosts/"*; do
          [ -d "$state" ] || continue
          AGENT_DEVICE_STATE_DIR="$state" agent-device device status --json
          printf "\036"
        done
        '
        """#,
        []
      )
      if reports == Data("standalone".utf8) {
        guard remote.t3HostId == nil else {
          throw StandError(
            AppLanguage.current(
              "Install agent-device on the linked SSH host to check device ownership."
            )
          )
        }
        return
      }
      for report in reports.split(separator: 30) {
        try JSONDecoder().decode(HostStatus.self, from: Data(report)).apply(to: &inventory.devices)
      }
      return
    }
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
        throw StandError(AppLanguage.current("The agent-device executable is missing."))
      }
      inventory.warnings.append(
        AppLanguage.current(
          "agent-device isn’t installed. Only DeviceStand reservations are checked."
        )
      )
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
    guard remote == nil else {
      throw StandError(AppLanguage.current("Remote hosts use existing virtual devices only."))
    }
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
      else { throw StandError(AppLanguage.current("No iPhone simulator runtime is installed.")) }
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
        throw StandError(AppLanguage.current("Couldn’t verify the new simulator’s ID."))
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
        throw StandError(
          AppLanguage.current("avdmanager is missing from Android SDK Command-line Tools.")
        )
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
      throw StandError(
        AppLanguage.current("No Android phone system image is installed for \(abi).")
      )
    }
  }

  func shutDown(_ device: Device) throws {
    switch device.platform {
    case .ios:
      let arguments = ["simctl", "shutdown", device.id]
      if remote != nil {
        _ = try remoteOutput("/usr/bin/xcrun", arguments)
      } else {
        _ = try output("/usr/bin/xcrun", arguments, creating: true)
      }
    case .android:
      let arguments = ["-s", device.id, "emu", "kill"]
      if remote != nil {
        _ = try remoteOutput("\"$ANDROID_HOME/platform-tools/adb\"", arguments)
      } else {
        _ = try output(sdk + "/platform-tools/adb", arguments, creating: true)
      }
    }
  }

  func scan() -> Inventory {
    var result = Inventory()
    result.failedPlatforms = []
    let remoteOS = remote == nil ? nil : try? remoteOutput("uname", ["-s"])
    if remote != nil
      && remoteOS.map({
        String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
      }) != "Darwin"
    {
      result.failedPlatforms?.append(.ios)
    } else {
      do { try ios(&result) } catch {
        result.failedPlatforms?.append(.ios)
        result.warnings.append(
          AppLanguage.current("Couldn’t check iOS: \(error.localizedDescription)")
        )
      }
    }
    do { result.devices += try android() } catch {
      result.failedPlatforms?.append(.android)
      result.warnings.append(
        AppLanguage.current("Couldn’t check Android: \(error.localizedDescription)")
      )
    }
    do { try ownership(&result) } catch {
      result.failedPlatforms = Platform.allCases
      result.warnings.append(
        AppLanguage.current(
          "Can’t verify device usage. New assignments paused: \(error.localizedDescription)"
        )
      )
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
