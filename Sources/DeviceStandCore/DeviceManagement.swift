import Foundation

package enum DeviceAction: String, Sendable {
  case start, shutdown, delete
}

extension Inventory {
  func device(matching name: String, on platform: Platform? = nil) throws -> Device {
    let matches = devices.filter {
      (platform == nil || $0.platform == platform)
        && ($0.id == name || $0.name == name || $0.key == name)
    }
    guard matches.count == 1, let match = matches.first else {
      throw StandError(
        AppLanguage.current(
          "Device missing or name not unique. Check the ID with devicestand status."
        )
      )
    }
    return match
  }
}

extension Board {
  func checkManagement(_ action: DeviceAction, of device: Device, overridingActivity: Bool) throws {
    let lang = AppLanguage.current
    let interruptible = overridingActivity && ["activity", "unknown"].contains(device.blocker)
    guard holder(of: device) == nil, device.blocker == nil || interruptible,
      inventory.failedPlatforms != Platform.allCases
    else {
      throw StandError(lang("This device is in use. Release it and close its sessions first."))
    }
    guard action == .delete else { return }
    guard !device.booted else { throw StandError(lang("Shut down the device first.")) }
    guard !requests.contains(where: { $0.target == device.key }) else {
      throw StandError(lang("A waiting task needs this device. Cancel the request first."))
    }
  }
}

extension Stand {
  private static func requireLocal() throws {
    guard RemoteHost.current == nil else {
      throw StandError(AppLanguage.current("Only devices on this Mac can be managed."))
    }
  }

  package static func manage(
    _ action: DeviceAction,
    device name: String,
    overridingActivity: Bool = false
  ) throws {
    try requireLocal()
    try transaction(.force) { board, _ in
      let device = try board.inventory.device(matching: name)
      try board.checkManagement(action, of: device, overridingActivity: overridingActivity)
      board.inventory.needsRefresh = true
      let host = Discovery()
      switch action {
      case .start: if !device.booted { try host.start(device) }
      case .shutdown: if device.booted { try host.shutDown(device) }
      case .delete: try host.delete(device)
      }
    }
  }

  package static func addDevice(_ platform: Platform) throws {
    try requireLocal()
    try transaction(.force) { board, _ in
      guard board.deviceCount(platform) < board.settings.limit(platform) else {
        throw StandError(
          AppLanguage.current("The device limit is reached. Raise the limit in Settings first.")
        )
      }
      board.inventory.needsRefresh = true
      _ = try Discovery().create(platform, inventory: board.inventory)
    }
  }
}
