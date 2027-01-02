import Foundation
import Testing

@testable import DeviceStandCore

struct UnusedClaimsTests {
  enum Owner: String, CaseIterable {
    case unused, busy, recent, outdated, replaced, exited, unrelated
  }

  @Test(arguments: Owner.allCases)
  func releasesOnlyClaimsWithoutSessions(_ owner: Owner) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let claims = root.appendingPathComponent("claims")
    let bin = root.appendingPathComponent("bin")
    let program = root.appendingPathComponent(owner == .unrelated ? "other" : "agent-device")
    let internals = program.appendingPathComponent("dist/src/internal")
    let bundled = program.appendingPathComponent("bin")
    for directory in [claims, bin, internals, bundled] {
      try files.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    let cli = bin.appendingPathComponent("agent-device")
    try #"""
    #!/bin/sh
    [ "$*" = "device release --stale" ] || exit 1
    rm "\#(claims.path)/claim.json"
    """#
    .write(to: cli, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)

    try #"""
    if (process.argv.slice(2).join(" ") !== "device release --stale") process.exit(1);
    import("node:fs").then((fs) => fs.rmSync(process.env.AGENT_DEVICE_CLAIMS_DIR + "/claim.json"));
    """#
    .write(
      to: bundled.appendingPathComponent("agent-device.mjs"),
      atomically: true,
      encoding: .utf8
    )

    let daemonScript = internals.appendingPathComponent("daemon.js")
    try #"""
    const fs = require("node:fs"), [, , root, mode] = process.argv;
    const server = require("node:net").createServer((socket) => socket.on("data", (data) => {
      const { token, command, input } = JSON.parse(data);
      const valid = token === "secret" && command === "daemon_quiesce"
        && input.pid === process.pid && input.processStartTime === "start";
      const leaves = valid && mode !== "busy";
      const reply = leaves ? { ok: true, data: { outcome: "draining" } } : { ok: false };
      socket.write(JSON.stringify(reply) + "\n");
      if (leaves) server.close(() => process.exit());
    }));
    server.listen(0, "127.0.0.1", () => {
      fs.writeFileSync(root + "/daemon.json", JSON.stringify({
        pid: process.pid, processStartTime: mode === "replaced" ? "later" : "start", token: "secret",
        port: server.address().port, capabilities: mode === "outdated" ? [] : ["quiesce"],
      }));
      console.log("ready");
    });
    setTimeout(() => process.exit(), 30000);
    """#
    .write(to: daemonScript, atomically: true, encoding: .utf8)

    let daemon = Process()
    let ready = Pipe()
    daemon.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    daemon.arguments = ["node", daemonScript.path, root.path, owner.rawValue]
    daemon.standardOutput = ready
    try daemon.run()
    defer { daemon.terminate() }
    #expect(!ready.fileHandleForReading.availableData.isEmpty)
    if owner == .exited {
      daemon.terminate()
      daemon.waitUntilExit()
    }

    let claim = claims.appendingPathComponent("claim.json")
    let pid = daemon.processIdentifier
    try #"{"stateDir":"\#(root.path)","ownerPid":\#(pid),"ownerStartTime":"start"}"#
      .write(to: claim, atomically: true, encoding: .utf8)
    if owner != .recent {
      try files.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -300)],
        ofItemAtPath: claim.path
      )
    }

    let release = Process()
    release.executableURL = URL(fileURLWithPath: "/bin/sh")
    release.arguments = UnusedClaims.arguments
    release.environment = ProcessInfo.processInfo.environment.merging([
      "AGENT_DEVICE_CLAIMS_DIR": claims.path,
      "HOME": root.path,
      "PATH": (owner == .unused ? "" : bin.path + ":") + "/usr/bin:/bin:/usr/sbin:/sbin",
    ]) { $1 }
    try release.run()
    release.waitUntilExit()
    #expect(release.terminationStatus == 0)
    let released = [.unused, .exited, .replaced].contains(owner)
    #expect(files.fileExists(atPath: claim.path) == !released)
    #expect(daemon.isRunning == (!released || owner == .replaced))
  }
}
