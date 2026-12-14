<p align="center">
  <img src="docs/icon.png" width="112" alt="sTimer icon">
</p>

<h1 align="center">sTimer</h1>

<p align="center">A timer for macOS made to be shared on screen.</p>

---

When I share my screen during a study session or a lesson I want people to see the timer, not my whole desktop with twenty windows open. So sTimer opens two windows: one with only the timer, which is the one you share in the call, and a control panel that stays on your side.

## What it does

- Sequences of timers for study cycles, for example 50 minutes of focus and 10 of break, one after the other
- You choose the proportions of the shared window (16:9, 16:10, 21:9, 4:3, 1:1, 9:16) so it fits the layout of the call
- The shared window has a neutral Apple look, the control panel uses my own colors

## How it's built

The whole app is one SwiftUI file of about 830 lines, `sTimer.swift`, with no Xcode project. `Crea sTimer.command` compiles it with `swiftc`, builds the `.app` bundle with its icon in `~/Applications` and opens it.

## Run it

Double click `Crea sTimer.command`, or from the terminal:

```sh
./"Crea sTimer.command"
```

You need the Xcode command line tools and macOS 13 or newer.

## License

MIT
