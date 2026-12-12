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

## Use

Open FanSpeed from the macOS menu bar.

1. Choose Auto for automatic fan control.
2. Choose Custom for a temperature graph or fixed RPM target.
3. Select a temperature source and smoothing level.
4. Customize the menu bar to show temperature, fan speed, or both.

Fanless Macs run in temperature only mode.

Verified on a 2020 MacBook Pro with M1 Pro.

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
