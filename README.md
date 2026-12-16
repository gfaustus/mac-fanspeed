# FanSpeed

FanSpeed is a macOS menu bar app for monitoring temperatures and controlling Mac fan speeds.

![FanSpeed temperature graph](docs/fanspeed-screenshot.png)

## Install

Download `dist/FanSpeed-1.0.0.dmg`, open it, and drag `FanSpeed.app` into Applications.

You can also install a local build:

```sh
make install
open /Applications/FanSpeed.app
```

The app asks for administrator approval once to install its privileged fan control helper.

On first run, FanSpeed turns on Launch at Login so it starts automatically each time you log in. Change this anytime with the Launch at Login checkbox in the popover.

## Use

Open FanSpeed from the macOS menu bar.

1. Choose Auto for automatic fan control.
2. Choose Custom for a temperature graph or fixed RPM target.
3. Select a temperature source and smoothing level.
4. Customize the menu bar to show temperature, fan speed, or both.
5. Adjust **Background Opacity** at the bottom of the popover. The default of 100% gives you a solid background for easier reading over dark windows and wallpapers. FanSpeed remembers your choice, and macOS Reduce Transparency keeps the background solid when enabled.

Fanless Macs run in temperature only mode.

Verified on 2020 M1 Macbook pro.

Use at your own risk. FanSpeed changes low level thermal hardware behavior.

## Develop

```sh
swift build
swift test
make app
make dmg
```

## Contribute

Create a feature branch, make a focused change, run `swift test`, and open a pull request.
