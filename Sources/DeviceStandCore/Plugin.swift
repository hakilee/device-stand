import Foundation

package struct Plugin: Codable, Equatable, Sendable {
  static let delayRange = 30...3600

  package let id: String
  package let name: String
  package let requester: RequestApp
  package let releaseAfterSessionCloseSeconds: Int

  private static var directory: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      ".config/devicestand/plugins"
    )
  }

  static func read(_ url: URL) throws -> Self {
    let plugin: Self
    do {
      plugin = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    } catch {
      throw StandError(AppLanguage.current("Couldn’t read plugin \(url.lastPathComponent)."))
    }
    guard plugin.id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil,
      (1...80).contains(plugin.name.count),
      plugin.name.rangeOfCharacter(from: .controlCharacters) == nil,
      plugin.requester != .deviceStand,
      delayRange.contains(plugin.releaseAfterSessionCloseSeconds)
    else {
      throw StandError(AppLanguage.current("Couldn’t read plugin \(url.lastPathComponent)."))
    }
    return plugin
  }

  private static func files() throws -> [URL] {
    guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
    return try FileManager.default
      .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "json" }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  package static func installed() throws -> [Self] {
    try files().map(read)
  }

  package static func add(_ path: String) throws -> Self {
    let plugin = try read(URL(fileURLWithPath: path))
    if let other = try installed()
      .first(where: { $0.id != plugin.id && $0.requester == plugin.requester })
    {
      throw StandError(AppLanguage.current("Remove plugin \(other.id) first."))
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(plugin)
      .write(to: directory.appendingPathComponent(plugin.id + ".json"), options: .atomic)
    return plugin
  }

  package static func remove(_ id: String) throws {
    guard let file = try files().first(where: { $0.lastPathComponent == id + ".json" }) else {
      throw StandError(AppLanguage.current("Plugin not found: \(id)"))
    }
    try FileManager.default.removeItem(at: file)
  }
}

extension Board {
  mutating func endClosedSessions(using plugins: [Plugin]) {
    let now = inventory.checkedAt
    for index in requests.indices.reversed() {
      let request = requests[index]
      guard request.source == .acquire, let lease = request.reservation,
        let plugin = plugins.first(where: { $0.requester == request.requester }),
        let device = inventory.devices.first(where: lease.covers)
      else { continue }
      if device.blocker == "live-owner" {
        requests[index].session = HostSession()
      } else if device.blocker == nil || device.blocker == "activity", let session = request.session
      {
        let closed = session.closedAt ?? now
        requests[index].session?.closedAt = closed
        if now.timeIntervalSince(closed) >= Double(plugin.releaseAfterSessionCloseSeconds) {
          finish(at: index, now: now, reason: .sessionClosed)
        }
      }
    }
  }
}
