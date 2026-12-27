# DeviceStand

Reserve and share local or SSH-hosted iOS simulators and Android emulators from macOS.

![DeviceStand dashboard showing local and SSH device pools, with host and device names anonymized](Design/Screenshots/dashboard.jpg)

```sh
./scripts/install.sh --guides
open "$HOME/Applications/DeviceStand.app"
~/.local/bin/devicestand --help
```

Running devices keep their memory after a reservation ends. `devicestand reclaim` lists devices with no reservation, waiting request or host session for 60 minutes. Add `--apply` to shut them down. Devices that DeviceStand never reserved are not listed.

## DeviceStand · shared local simulators

Reserve once: `~/.local/bin/devicestand acquire <ios|android> --minutes <estimate> --json`. T3: device_list → acquire → device_list → device_open only the assigned device. Never bypass the queue or host locks. Keep the lease private. Always close only your session (device_close, no shutdown), then release your lease.

### Devices on an SSH host

Choose **Settings → Connections → Add SSH Host** in DeviceStand, enter an existing SSH alias or hostname,
and optionally set a display name. DeviceStand checks the connection and
locates existing simulators and emulators before saving. The SSH user needs
non-interactive access. For hosts shared with T3 or agent-device, install a
compatible agent-device on the remote PATH so DeviceStand can check its locks.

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
