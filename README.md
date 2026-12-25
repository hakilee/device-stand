# DeviceStand

```sh
./scripts/install.sh --guides
open "$HOME/Applications/DeviceStand.app"
~/.local/bin/devicestand --help
```

Running devices keep their memory after a reservation ends. `devicestand reclaim` lists devices with no reservation, waiting request or host session for 60 minutes. Add `--apply` to shut them down. Devices that DeviceStand never reserved are not listed.

## DeviceStand · shared local simulators

Reserve once: `~/.local/bin/devicestand acquire <ios|android> --minutes <estimate> --json`. T3: device_list → acquire → device_list → device_open only the assigned device. Never bypass the queue or host locks. Keep the lease private. Always close only your session (device_close, no shutdown), then release your lease.
