import Foundation

package struct RemoteHost: Hashable, Sendable {
  @TaskLocal package static var current: RemoteHost?
  let alias: String
  package let hostId: String
  package var t3HostId: String? = nil
  private var displayName: String? = nil

  private struct Registration: Codable {
    let hostId: UUID
    var name: String?
    var t3HostId: UUID?
    var version: Int?
  }

  private static var directory: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      ".config/devicestand/hosts"
    )
  }

  package static func registered() throws -> [Self] {
    guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
    return try FileManager.default
      .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "json" }
      .map { $0.deletingPathExtension().lastPathComponent }
      .sorted()
      .map(load)
  }

  private static func file(for alias: String) throws -> URL {
    guard !alias.isEmpty, !alias.hasPrefix("-"),
      alias.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0)
          || (97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95
      }),
      alias != ".", alias != ".."
    else { throw StandError(AppLanguage.current("Use an SSH alias or hostname without spaces.")) }
    return directory.appendingPathComponent("\(alias).json")
  }

  package static func load(_ alias: String) throws -> Self {
    let registration = try JSONDecoder()
      .decode(Registration.self, from: Data(contentsOf: file(for: alias)))
    let t3ID = registration.version == nil ? registration.hostId : registration.t3HostId
    return Self(
      alias: alias,
      hostId: registration.hostId.uuidString.lowercased(),
      t3HostId: t3ID?.uuidString.lowercased(),
      displayName: registration.name
    )
  }

  package static func save(
    editing previous: Self?,
    alias: String,
    name: String,
    deviceHostID: String
  ) throws -> Self {
    let lang = AppLanguage.current
    let url = try file(for: alias)
    if alias != previous?.alias, FileManager.default.fileExists(atPath: url.path) {
      throw StandError(lang("This SSH alias is already registered."))
    }
    let integrationID = UUID(uuidString: deviceHostID)
    if !deviceHostID.isEmpty && integrationID == nil {
      throw StandError(lang("The T3 device host ID must be a UUID."))
    }
    let id = previous.flatMap { UUID(uuidString: $0.hostId) } ?? UUID()
    let poolID = id.uuidString.lowercased()
    let host = Self(
      alias: alias,
      hostId: poolID,
      t3HostId: integrationID?.uuidString.lowercased(),
      displayName: name.isEmpty ? nil : name
    )
    if let t3HostId = host.t3HostId,
      try registered().contains(where: { $0.t3HostId == t3HostId && $0.hostId != poolID })
    {
      throw StandError(lang("This T3 device host is already registered."))
    }

    let changesTarget = previous?.alias != alias || previous?.t3HostId != host.t3HostId
    if changesTarget {
      let inventory = Self.$current.withValue(host) { Discovery().scan() }
      guard inventory.devices.contains(where: { $0.blocker != "unknown" }) else {
        throw StandError(
          inventory.warnings.first ?? lang("No usable devices found on the SSH host.")
        )
      }
    }

    let data = try JSONEncoder()
      .encode(
        Registration(
          hostId: id,
          name: host.displayName,
          t3HostId: integrationID,
          version: 1
        )
      )
    if let previous {
      try Self.$current.withValue(previous) {
        try Stand.withConnectionLock(requireIdle: changesTarget) {
          let previousURL = try file(for: previous.alias)
          if previous.alias == alias {
            try data.write(to: url, options: .atomic)
          } else {
            try data.write(to: url, options: .withoutOverwriting)
            do {
              try FileManager.default.removeItem(at: previousURL)
            } catch {
              try? FileManager.default.removeItem(at: url)
              throw error
            }
          }
        }
      }
    } else {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: url, options: .withoutOverwriting)
    }
    return host
  }

  package func remove() throws {
    try Self.$current.withValue(self) {
      try Stand.withConnectionLock(requireIdle: true) {
        try FileManager.default.removeItem(at: Self.file(for: alias))
      }
    }
  }

  package static var localName: String {
    Host.current().localizedName ?? "This Mac"
  }

  package var name: String { displayName ?? alias }
  package var sshAlias: String { alias }
}
