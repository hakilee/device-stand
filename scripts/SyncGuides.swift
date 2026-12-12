import Foundation

let heading = "## DeviceStand · shared local simulators"
let start = "<!-- devicestand:start -->"
let end = "<!-- devicestand:end -->"

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("DeviceStand: \(message)\n".utf8))
  exit(1)
}

guard let home = ProcessInfo.processInfo.environment["HOME"], home.hasPrefix("/") else {
  fail("Expected an absolute HOME directory.")
}

do {
  let paragraphs = try String(contentsOfFile: "README.md", encoding: .utf8)
    .replacingOccurrences(of: "\r\n", with: "\n")
    .components(separatedBy: "\n\n")
  guard let index = paragraphs.firstIndex(of: heading), index == paragraphs.lastIndex(of: heading),
    let guide = paragraphs.dropFirst(index + 1).first?.trimmingCharacters(in: .newlines),
    guide.contains("devicestand acquire"), guide.contains("device_close"), guide.contains("release")
  else {
    fail("Missing or incomplete DeviceStand handoff in README.md.")
  }

  let files = FileManager.default
  var changes: [(url: URL, original: Data?, updated: Data)] = []
  for path in [".codex/AGENTS.md", ".claude/CLAUDE.md"] {
    let url = URL(fileURLWithPath: home).appendingPathComponent(path).resolvingSymlinksInPath()
    let data = files.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    guard let text = String(data: data ?? Data(), encoding: .utf8) else {
      fail("Not UTF-8: \(url.path)")
    }
    let newline = text.contains("\r\n") ? "\r\n" : "\n"
    let block = [start, heading, "", guide, end].joined(separator: newline)
    let lines = text.split(whereSeparator: \.isNewline)
    let markers = lines.filter { $0 == start || $0 == end }
    var updated = text
    if text.contains(start) || text.contains(end) {
      guard markers.count == 2,
        let first = markers.first, first == start,
        let last = markers.last, last == end,
        lines.filter({ $0 == heading }).count == 1,
        text[first.endIndex..<last.startIndex].contains(heading)
      else {
        fail("Ambiguous DeviceStand block in \(url.path). No guides changed.")
      }
      updated.replaceSubrange(first.startIndex..<last.endIndex, with: block)
    } else {
      guard !lines.contains(heading[...]) else {
        print("Preserved custom DeviceStand guidance: \(url.path)")
        continue
      }
      if !updated.isEmpty {
        if !updated.hasSuffix(newline) { updated += newline }
        if !updated.hasSuffix(newline + newline) { updated += newline }
      }
      updated += block + newline
    }
    if updated != text { changes.append((url, data, Data(updated.utf8))) }
  }

  for change in changes {
    try files.createDirectory(
      at: change.url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    if let original = change.original {
      guard try Data(contentsOf: change.url) == original else {
        fail("File changed during sync: \(change.url.path)")
      }
      try change.updated.write(to: change.url, options: .atomic)
    } else {
      try change.updated.write(to: change.url, options: .withoutOverwriting)
    }
    print("Synced DeviceStand guidance: \(change.url.path)")
  }
} catch {
  fail(error.localizedDescription)
}
