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
    guard inventory.devices.contains(where: { $0.booted }) else { return }
    let args = [
      "-o", "pipefail", "-c",
      #"""
      LC_ALL=C /bin/ps -Aww -o pid=,flags=,pcpu=,comm= | /usr/bin/awk -F '/CoreSimulator/Devices/' '
        NF == 2 && $2 !~ /[.]appex\// && $2 ~ /^[[:xdigit:]-]+\/data\/Containers\/Bundle\/Application\/.*\.app\// {
          split($2, parts, "/"); split($1, fields, " ")
          print parts[1], fields[1], fields[2], fields[3], ($2 ~ /-Runner\.app\// ? 1 : 0)
        }'
      """#,
    ]
    let data = try? remote == nil ? output("/bin/bash", args) : remoteOutput("/bin/bash", args)
    var running: [String: [ActivitySample]] = [:]
    if let data {
      for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
        let parts = line.split(separator: " ")
        guard parts.count == 5, let flags = Int32(parts[2], radix: 16), let cpu = Double(parts[3])
        else {
          throw StandError(AppLanguage.current("Unknown"))
        }
        running[parts[0].uppercased(), default: []]
          .append(
            ActivitySample(
              identity: String(parts[1]),
              monitored: flags & P_TRACED != 0 || parts[4] == "1",
              cpu: cpu
            )
          )
      }
    }
    for index in inventory.devices.indices where inventory.devices[index].platform == .ios {
      let apps = running[inventory.devices[index].id.uppercased()] ?? []
      inventory.devices[index]
        .observeActivity(
          data == nil
            ? nil
            : ActivitySample(
              identity: apps.map(\.identity).sorted().joined(separator: ","),
              monitored: apps.contains(where: \.monitored),
              cpu: apps.reduce(0) { $0 + $1.cpu }
            )
        )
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
    var preparing = Set<String>()
    var unidentified = Set<String>()
    for device in try lines(adb, ["devices"]) where device.hasPrefix("emulator-") {
      let parts = device.split(whereSeparator: \.isWhitespace)
      guard let serial = parts.first.map(String.init) else { continue }
      let online = parts.dropFirst().first == "device"
      guard let name = try? lines(adb, ["-s", serial, "emu", "avd", "name"]).first,
        !name.isEmpty, !name.hasPrefix("KO"), name != "OK"
      else {
        unidentified.insert(serial)
        continue
      }
      if !online || active[name] != nil { preparing.insert(name) }
      names.insert(name)
      active[name] = serial
    }
    if !unidentified.isEmpty {
      let unresolved = names.subtracting(active.keys)
      if unresolved.count == 1 && unidentified.count == 1 {
        preparing.formUnion(unresolved)
      } else {
        names.subtract(unresolved)
        names.formUnion(unidentified)
        preparing.formUnion(unidentified)
      }
    }
    return names.map { name in
      var device = Device(
        platform: .android,
        id: active[name] ?? name,
        name: name,
        version: "Android",
        booted: active[name] != nil,
        blocker: preparing.contains(name) ? "preparing" : nil
      )
      if device.booted && device.blocker == nil {
        let activities = try? lines(
          adb,
          [
            "-s", device.id, "shell",
            "dumpsys activity activities | grep -E '(^|[[:space:]])(mResumedActivity|topResumedActivity|ResumedActivity)[:=]'; dumpsys power | grep -E 'mLastUserActivityTime|lastUserActivityTime='; dumpsys activity processes | grep -E 'ActiveInstrumentation\\{|InstrumentationRecord\\{' || true",
          ]
        )
        device.observeActivity(activities.flatMap(Device.androidActivity))
      }
      return device
    }
  }

  private func ownership(_ inventory: inout Inventory) throws {
    let script = #"""
      dir="${AGENT_DEVICE_CLAIMS_DIR:-$HOME/.agent-device/device-claims}"
      if [ -d "$dir" ]; then
        [ -r "$dir" ] && [ -x "$dir" ] || exit 1
        for file in "$dir"/*.json "$dir"/*.json.lock; do
          [ -e "$file" ] || continue
          name=${file##*/}
          printf '%s\n' "${name%.lock}"
        done
      fi
      """#
    let args = ["-c", script]
    let data = try remote == nil ? output("/bin/sh", args) : remoteOutput("/bin/sh", args)
    let locks = Set(
      String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    )
    for index in inventory.devices.indices {
      inventory.devices[index].respectLocks(locks)
    }
  }

  private func releaseUnusedClaims() {
    _ =
      try? remote == nil
      ? output("/bin/sh", UnusedClaims.arguments) : remoteOutput("/bin/sh", UnusedClaims.arguments)
  }

  private func avdManager() throws -> String {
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
    return manager
  }

  func start(_ device: Device) throws {
    switch device.platform {
    case .ios:
      _ = try output("/usr/bin/xcrun", ["simctl", "boot", device.id], creating: true)
    case .android:
      let script = #"""
        nohup "$0" -avd "$1" </dev/null >/dev/null 2>&1 &
        sleep 2
        kill -0 "$!"
        """#
      do {
        _ = try output("/bin/sh", ["-c", script, sdk + "/emulator/emulator", device.name])
      } catch {
        throw StandError(
          AppLanguage.current("\(device.name) stopped right after starting. Try Android Studio.")
        )
      }
    }
  }

  func delete(_ device: Device) throws {
    switch device.platform {
    case .ios:
      _ = try output("/usr/bin/xcrun", ["simctl", "delete", device.id], creating: true)
    case .android:
      _ = try output(
        avdManager(),
        ["--silent", "delete", "avd", "--name", device.name],
        creating: true
      )
    }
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
      let manager = try avdManager()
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

  func scan(previous: Inventory = Inventory()) -> Inventory {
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
    releaseUnusedClaims()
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
    result.awakeTime = ProcessInfo.processInfo.systemUptime
    result.trackUsage(since: previous)
    return result
  }
}
