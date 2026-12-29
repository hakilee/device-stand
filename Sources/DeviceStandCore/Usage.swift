import Darwin
import Foundation

package struct UsageState: Codable, Equatable, Sendable {
  package static let preferenceKey = "idleMinutes"
  package static let defaultMinutes = 20
  package static let range = 1...1440
  static var minutes: Int {
    let saved =
      UserDefaults(suiteName: "dev.hakilee.DeviceStand")?.integer(forKey: preferenceKey) ?? 0
    return range.contains(saved) ? saved : defaultMinutes
  }

  package enum Phase: String, Codable, Sendable {
    case active, idle, prolonged, inactive
  }

  package let phase: Phase
  let seconds: TimeInterval
  let monitored: Bool

  package func title(_ lang: AppLanguage) -> String {
    switch phase {
    case .active: lang("Likely in use")
    case .idle: lang("Idle")
    case .prolonged: lang("Long idle")
    case .inactive: lang("Likely unused")
    }
  }

  package func detail(_ lang: AppLanguage) -> String {
    if monitored { return lang("Testing or debugging") }
    if seconds < 60 { return lang("Activity detected") }
    return lang("No activity for \(Int(seconds / 60)) min")
  }
}

struct ActivitySample: Codable, Equatable, Sendable {
  let identity: String
  var monitored = false
  var cpu: Double = 0
}

extension Device {
  mutating func observeActivity(_ sample: ActivitySample?) {
    guard booted, blocker == nil else { return }
    guard let sample else {
      blocker = "unknown"
      return
    }
    guard !sample.identity.isEmpty else { return }
    observation = sample
    blocker = "activity"
  }

  static func androidActivity(_ lines: [String]) -> ActivitySample? {
    let launchers = [
      "com.android.launcher", "com.android.launcher2", "com.android.launcher3",
      "com.google.android.apps.nexuslauncher", "com.android.tv.launcher",
      "com.google.android.tvlauncher",
    ]
    var apps = Set<String>()
    var home = false
    var input: UInt64 = 0
    for line in lines {
      if line.contains("ActiveInstrumentation{") || line.contains("InstrumentationRecord{") {
        return ActivitySample(identity: "instrumentation", monitored: true)
      }
      if let event = line.firstMatch(
        of: /(?:mLastUserActivityTime(?:\(excludingAttention\))?|lastUserActivityTime)=(?<time>\d+)/
      ),
        let time = UInt64(event.output.time)
      {
        input = max(input, time)
      }
      guard
        let match = line.firstMatch(
          of:
            /(?:mResumedActivity|topResumedActivity|ResumedActivity)[:=]\s*ActivityRecord\{[^}]*?\s(?<package>[\w.]+)\/(?<activity>[^ }]+)/
        )
      else { continue }
      if launchers.contains(String(match.output.package)) {
        home = true
      } else {
        apps.insert("\(match.output.package)/\(match.output.activity)")
      }
    }
    guard !apps.isEmpty else { return home ? ActivitySample(identity: "") : nil }
    return ActivitySample(
      identity: Request.digest(apps.sorted().joined(separator: ",") + ":" + String(input))
    )
  }

  mutating func respectLocks(_ locks: Set<String>) {
    guard !locks.isEmpty, blocker == nil || blocker == "activity" || blocker == "unknown" else {
      return
    }
    let keys =
      platform == .ios
      ? ["local:apple:ios:" + id, "local:ios:ios:" + id]
      : [
        "local:android:none:" + id, "local:android:none:avd:" + name, "local:android:none:" + name,
      ]
    guard keys.contains(where: { locks.contains(Request.digest($0) + ".json") }) else { return }
    blocker = "live-owner"
    externalOwner = "agent-device"
  }
}

extension Inventory {
  mutating func trackUsage(since previous: Inventory, idleMinutes: Int = UsageState.minutes) {
    let wall = checkedAt.timeIntervalSince(previous.checkedAt)
    let awake = (awakeTime ?? 0) - (previous.awakeTime ?? 0)
    let continuous =
      previous.awakeTime != nil && (0...60).contains(wall) && awake >= 0 && abs(awake - wall) < 2
    let timeout = Double(idleMinutes) * 60
    for index in devices.indices where devices[index].booted {
      let device = devices[index]
      let prior = previous.devices.first { $0.key == device.key && $0.id == device.id }
      if device.blocker == "activity", let sample = device.observation {
        let unchanged =
          prior?.releasedApp == true && prior?.observation?.identity == sample.identity
        if !sample.monitored && (previous.returnedKeys?.contains(device.key) == true || unchanged) {
          devices[index].releasedApp = true
          devices[index].blocker = nil
          devices[index].lastBusyAt = checkedAt
          continue
        }
        var seconds = 0.0
        if continuous, !sample.monitored, let old = prior?.observation,
          !old.monitored, old.identity == sample.identity, let usage = prior?.usage
        {
          seconds = usage.seconds + min(awake, wall)
        }
        let burst = sample.cpu >= 20 && sample.cpu >= (prior?.observation?.cpu ?? 0) + 15
        let score = (1 - seconds / timeout) * (burst ? 1.2 : 1)
        let phase: UsageState.Phase =
          switch score {
          case ...0: .inactive
          case ...0.5: .prolonged
          case ...0.85: .idle
          default: .active
          }
        devices[index].usage = UsageState(
          phase: phase,
          seconds: seconds,
          monitored: sample.monitored
        )
        if phase == .inactive { devices[index].blocker = nil }
      }
      if device.blocker != nil || prior?.blocker != nil || prior?.usage != nil
        || prior?.releasedApp == true
      {
        devices[index].lastBusyAt = checkedAt
      } else {
        devices[index].lastBusyAt = prior?.lastBusyAt
      }
    }
  }
}
