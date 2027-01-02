# DeviceStand

Reserve and share local or SSH-hosted iOS simulators and Android emulators from macOS.

![DeviceStand dashboard showing local and SSH device pools, with host and device names anonymized](Design/Screenshots/dashboard.jpg)

```sh
./scripts/install.sh --guides
open "$HOME/Applications/DeviceStand.app"
~/.local/bin/devicestand --help
```

After release or command exit, an unchanged app left open does not delay the next reservation. New activity, tests, debugging and host locks still block assignment. Reservations that expire or end because the borrower exited do not get this exception.

If you forget to release a device, closing the terminal that ran `acquire` returns it. When Claude Code or Codex runs in a terminal, exiting the agent is enough. Pressing Ctrl+C at a shell prompt does not close the terminal, so use `devicestand run` to return a device when a command stops. T3 Code replaces agent processes during a thread, so its reservations, like those made without an interactive terminal, last until `release` or expiry, unless you add the T3 Code plugin.

### Manage devices

Choose **Add Device** above a device list, or open a device's menu to start, shut down or delete it. The CLI does the same:

```sh
~/.local/bin/devicestand device add android
~/.local/bin/devicestand device start <ID|NAME>
~/.local/bin/devicestand device shutdown <ID|NAME>
~/.local/bin/devicestand device delete <ID|NAME> --yes
```

Deleting a device permanently removes its apps and data. A device must be off before you delete it. Reserved devices and devices with a host session cannot be changed. The app asks before it shuts down a device that looks active, and the CLI refuses. Adding a device stops at the device limit, and a waiting task can create a new device while there is room under that limit. Only devices on this Mac can be managed.

### Plugins

Plugins are optional and off until you add them. For T3 Code:

```sh
~/.local/bin/devicestand plugin add Plugins/t3.json
~/.local/bin/devicestand plugin list
~/.local/bin/devicestand plugin remove t3
```

With this plugin, a T3 Code reservation returns about 3 minutes after its device session closes. The countdown starts only after DeviceStand has seen an open session, and reopening the device cancels it. `renew` also cancels it until the device is opened again. A session left open is never ended, so its reservation still lasts until expiry. Keep DeviceStand running so that closed sessions are noticed promptly.

A plugin is a JSON file with an `id`, `name`, `requester` (`t3`, `codex`, `claude` or `cli`) and `releaseAfterSessionCloseSeconds` (30–3600). It cannot run code, and it applies only to reservations made by its requester. Sessions are recognized from agent-device claim files. DeviceStand honors those locks with or without plugins.

Running devices keep their memory after a reservation ends. `devicestand reclaim` lists devices with no reservation, waiting request or host session for 60 minutes. Add `--apply` to shut them down. Devices that DeviceStand never reserved are not listed.

In **Settings → General → Idle timeout**, choose 1–1440 minutes (default 20) for local and SSH pools. With the default, an unchanged app moves from **Likely in use** to **Idle** at 3 minutes, **Long idle** at 10, and **Likely unused** at 20. The last state permits reassignment, not shutdown. Reservations and host locks always take priority.

DeviceStand observes simulator app process changes, debugging and test runners on iOS, and resumed activities, user activity timestamps and instrumentation on Android. A CPU spike is only a weak signal. Sleep or a gap over a minute restarts observation. Keep DeviceStand running for continuous monitoring. Use a reservation for unattended work: not every interaction is visible, especially on iOS.

Existing agent-device claims are honored when present. The app and CLI show **External lock** for a claimed device, and the idle timer does not override a claim.

DeviceStand releases a claim automatically when no session uses it. On each refresh, it asks the agent-device daemon that owns a claim older than about a minute to exit. The daemon refuses while it has any session, running request or lease, so an open session keeps its device, even if it looks idle. When the owner has exited, DeviceStand runs `agent-device device release --stale`, which verifies that before it clears the claim. This works for local and SSH pools, and agent-device starts a new daemon at the next command. DeviceStand reads the claim and the daemon's local connection details for this, and sends them nowhere else.

A claim stays locked in these cases:

- The owning daemon still has a session on another device. The claim is released after that session closes.
- The daemon predates the `quiesce` capability.
- The owner has already exited, and the host has neither `agent-device` on its `PATH` nor a copy installed by T3 Code that `node` can run.

To investigate a lock that stays, run `agent-device device status` on the device host. List the owner's sessions with `agent-device session list --state-dir <owner-state-dir>`, and close the ones you no longer need.

## DeviceStand · shared local simulators

Reserve once: `~/.local/bin/devicestand acquire <ios|android> --minutes <estimate> --json`. T3: device_list → acquire → device_list → device_open only the assigned device. Never bypass the queue or host locks. Keep the lease private. Always close only your session (device_close, no shutdown), then release your lease.

### Devices on an SSH host

Choose **Settings → Connections → Add SSH Host** in DeviceStand, enter an existing SSH alias or hostname,
and optionally set a display name. DeviceStand checks the connection and
locates existing simulators and emulators before saving. The SSH user needs
non-interactive access. No agent or additional daemon is required.

For Android, the remote SDK is resolved from ANDROID_HOME, ANDROID_SDK_ROOT, or
the host OS's default SDK directory. iOS requires macOS with Xcode. Remote
pools use existing virtual devices and do not provision new ones. Add each
machine only once so all its reservations use the same queue. Remote capacity
is based on the discovered devices, not on the local pool's limits.

If you also use T3, expand **T3 Code integration** and supply the device host UUID.
DeviceStand keeps its own pool ID; only integrated reservations report a remote
T3 host ID. You can skip this step when using DeviceStand independently.

Use the host selector or `devicestand status --all` for the combined view, and
`devicestand --host <ssh-alias>` for host-specific `status`, `acquire`, `renew`,
`release`, and `reclaim`. Remote reservations do not occupy local slots. Run
DeviceStand and its CLI on the same managing Mac to share a queue; SSH access
does not synchronize queues between multiple managing Macs.
