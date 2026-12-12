# DeviceStand

```sh
./scripts/install.sh --guides
open "$HOME/Applications/DeviceStand.app"
~/.local/bin/devicestand --help
```

## DeviceStand · shared local simulators

Reserve once: `~/.local/bin/devicestand acquire <ios|android> --minutes <estimate> --json`. T3: device_list → acquire → device_list → device_open only the assigned device. Never bypass the queue or host locks. Keep the lease private. Always close only your session (device_close, no shutdown), then release your lease.
