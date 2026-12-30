# DeviceStand

Reserve and share local or SSH-hosted iOS simulators and Android emulators from macOS.

![DeviceStand dashboard showing local and SSH device pools, with host and device names anonymized](Design/Screenshots/dashboard.jpg)

```sh
./scripts/install.sh --guides
open "$HOME/Applications/DeviceStand.app"
~/.local/bin/devicestand --help
```

After release or command exit, an unchanged app left open does not delay the next reservation. New activity, tests, debugging and host locks still block assignment. Reservations that expire or end because the borrower exited do not get this exception.

If you forget to release a device, closing the terminal that ran `acquire` returns it. When Claude Code or Codex runs in a terminal, exiting the agent is enough. Pressing Ctrl+C at a shell prompt does not close the terminal, so use `devicestand run` to return a device when a command stops. T3 Code replaces agent processes during a thread, so its reservations, like those made without an interactive terminal, last until `release` or expiry.

Running devices keep their memory after a reservation ends. `devicestand reclaim` lists devices with no reservation, waiting request or host session for 60 minutes. Add `--apply` to shut them down. Devices that DeviceStand never reserved are not listed.

In **Settings → General → Idle timeout**, choose 1–1440 minutes (default 20) for local and SSH pools. With the default, an unchanged app moves from **Likely in use** to **Idle** at 3 minutes, **Long idle** at 10, and **Likely unused** at 20. The last state permits reassignment, not shutdown. Reservations and host locks always take priority.

DeviceStand observes simulator app process changes, debugging and test runners on iOS, and resumed activities, user activity timestamps and instrumentation on Android. A CPU spike is only a weak signal. Sleep or a gap over a minute restarts observation. Keep DeviceStand running for continuous monitoring. Use a reservation for unattended work: not every interaction is visible, especially on iOS.

Existing agent-device claim filenames are honored when present, without running the CLI or reading session contents. Stale locks must be cleared by their owner.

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
