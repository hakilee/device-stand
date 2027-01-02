enum UnusedClaims {
  static let arguments = ["-c", script, "sh", request]

  private static let script = #"""
    dir="${AGENT_DEVICE_CLAIMS_DIR:-$HOME/.agent-device/device-claims}"
    [ -d "$dir" ] || exit 0
    stale=
    release() {
      "$@" device release --stale </dev/null >/dev/null 2>&1
    }
    for file in $(find "$dir" -name '*.json' -type f -mmin +1 -exec basename {} \;); do
      pid=$(sed -n 's/.*"ownerPid":\([0-9][0-9]*\).*/\1/p' "$dir/$file")
      [ -n "$pid" ] || continue
      command=$(ps -ww -o args= -p "$pid" 2>/dev/null)
      case "$command" in
        "") stale=1 ;;
        *agent-device*/daemon.js*)
          runtime=$(readlink "/proc/$pid/exe" 2>/dev/null) ||
            runtime=$(lsof -a -p "$pid" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1)
          [ -x "$runtime" ] || continue
          ELECTRON_RUN_AS_NODE=1 "$runtime" -e "$1" "$dir/$file" </dev/null >/dev/null 2>&1
          [ $? -eq 3 ] || continue
          stale=1
          cli="${command%%/dist/src/*}"
          cli="/${cli##* /}/bin/agent-device.mjs"
          [ ! -f "$cli" ] || ELECTRON_RUN_AS_NODE=1 release "$runtime" "$cli"
          ;;
      esac
    done
    [ -n "$stale" ] || exit 0
    if command -v agent-device >/dev/null; then
      release agent-device
    elif command -v node >/dev/null; then
      for cli in "$HOME"/.t3/tools/agent-device/*/node_modules/agent-device/bin/agent-device.mjs \
        "$HOME"/.t3/device/tools/*/node_modules/agent-device/bin/agent-device.mjs; do
        [ -f "$cli" ] || continue
        release node "$cli"
        break
      done
    fi
    exit 0
    """#

  private static let request = #"""
    const fs = require("node:fs"), http = require("node:http"), net = require("node:net");
    setTimeout(() => process.exit(1), 3000);
    const read = (file) => JSON.parse(fs.readFileSync(file, "utf8"));
    const claim = read(process.argv[1]);
    const daemon = read(require("node:path").join(claim.stateDir, "daemon.json"));
    const pid = claim.ownerPid, processStartTime = claim.ownerStartTime;
    if (daemon.pid !== pid || daemon.processStartTime !== processStartTime) process.exit(3);
    if (!processStartTime || !daemon.capabilities?.includes("quiesce")) process.exit(1);
    const id = require("node:crypto").randomUUID();
    const params = {
      token: daemon.token, session: "default", command: "daemon_quiesce", positionals: [],
      input: { pid, processStartTime }, meta: { requestId: id },
    };
    const settle = (text) => {
      const reply = JSON.parse(text);
      if ((reply.result ?? reply).data?.outcome !== "draining") process.exit(1);
      setInterval(() => {
        try { process.kill(pid, 0); } catch { process.exit(3); }
      }, 50);
    };
    let text = "";
    if (daemon.httpPort) {
      const body = JSON.stringify({ jsonrpc: "2.0", id, method: "agent_device.command", params });
      http.request({
        host: "127.0.0.1", port: daemon.httpPort, path: "/rpc", method: "POST", agent: false,
        headers: { "content-type": "application/json", "content-length": Buffer.byteLength(body) },
      }, (response) => {
        response.on("data", (chunk) => (text += chunk)).on("end", () => settle(text));
      }).end(body);
    } else {
      const socket = net.connect({ host: "127.0.0.1", port: daemon.port });
      socket.write(JSON.stringify(params) + "\n");
      socket.on("data", (chunk) => {
        text += chunk;
        if (!text.includes("\n")) return;
        socket.destroy();
        settle(text.slice(0, text.indexOf("\n")));
      });
    }
    """#
}
