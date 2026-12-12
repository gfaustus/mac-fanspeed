# FanSpeed

FanSpeed is a native macOS menu bar application for monitoring thermal sensors and controlling MacBook fan speed through AppleSMC.

## Capabilities

1. **Automatic Mode**: Delegates thermal fan management to macOS and displays live CPU, GPU, and system temperatures alongside current fan RPM.
2. **Manual Mode**: Locks fan speed to a fixed RPM target using direct numeric entry, a continuous RPM slider, or quick percentage presets (`Min`, `25%`, `50%`, `75%`, `Max`).
3. **Temp Graph Mode**: Adjusts fan speed dynamically along a customizable temperature versus speed graph with draggable nodes, live operating point crosshair, sensor source selection (`CPU Peak`, `CPU Average`, `GPU Peak`, `System Warmest`), thermal and RPM smoothing presets (`Fast`, `Smooth`, `Ultra Smooth`), and one click curve presets (`Quiet`, `Balanced`, `Cooling`, `Max Cooling`).
4. **Menu Bar Telemetry**: Shows live temperature and fan RPM directly in the macOS menu bar status item.
5. **Privileged Helper Setup**: Installs a standalone root daemon at `/Library/PrivilegedHelperTools/local.fanspeed.helper` managed by `/Library/LaunchDaemons/local.fanspeed.helper.plist` after a single macOS administrator prompt so ongoing curve and manual adjustments apply immediately over `/var/run/fanspeed.sock`.

## Build and Test

Run the test suite and build the signed application bundle from `/Users/nathan/src/fanspeed`:

```sh
make test
make app
```

To package a disk image or install directly into `/Applications`:

```sh
make dmg
make install
open "/Applications/FanSpeed.app"
```
