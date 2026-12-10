# ZXSwift

<p align="center">
    <img src="https://img.shields.io/badge/Swift-orange.svg" alt="Swift" />
    <a href="https://swift.org/package-manager">
        <img src="https://img.shields.io/badge/swiftpm-compatible-brightgreen.svg?style=flat" alt="Swift Package Manager" />
    </a>
</p>

Welcome to **ZXSwift**, a Swift package that emulates the Sinclair ZX Spectrum, accurately enough to run copy-protected software, border effects and multicolour demos as the real machines do.

ZXSwift is the emulator without a front end. It runs the machine and hands back pictures, sound and state; the host draws the pictures, plays the sound and passes in key presses. That keeps it free of any one platform: the same core runs in a Mac or iOS app, a command-line tool or, through its Embedded Swift core, on a microcontroller.

## Features

- **Models:** the 16K, 48K, 128K, grey +2, +2A and +3, with each model's ROMs, paging and memory contention.
- **Timing:** T-state accurate CPU and contention, and the screen drawn as the beam crosses it, 8 pixels at a time, so changes to the border or screen partway across a line show where they should. Screen snow on the 48K, 128K and +2.
- **Sound:** the beeper, and the AY-3-8912 on the 128K and later.
- **Tapes:** `.tap` and `.tzx`, played as a signal for custom loaders such as Speedlock, with fast loading through the ROM's routines where it's safe.
- **Disks:** the +3's disk drives, with standard and extended `.dsk` images, including copy-protected ones.
- **Snapshots:** `.sna`, `.z80` and `.szx`, and full save states of the machine.
- **Joysticks:** Kempston, Sinclair 1 and 2, and Cursor.
- **Recordings:** `.rzx` input recordings play back.

Pictures and recordings are checked against [Fuse](https://fuse-emulator.sourceforge.net) frame by frame.

## Usage

```swift
import ZXSwift

let spectrum = try ZXSpectrum(model: .spectrum48K)
try spectrum.insertTape(data: Data(contentsOf: tapeURL))

// Once for each 60 Hz host frame:
_ = try spectrum.stepHostFrame60Hz()
if let frame = spectrum.consumeFrameIfReady() {
	// frame.pixels: frame.width × frame.height 32-bit pixels
}
if let audio = spectrum.consumeAudioIfReady() {
	// audio.samples at audio.sampleRate
}

// Input:
spectrum.keyDown(.j)
spectrum.keyUp(.j)
spectrum.setJoystickState([.left, .fire], on: .kempston)
```

Snapshots load with `ZXSpectrum(snapshotFile:)`, disks go in with `insertDisk(data:drive:)` on the +3, and `play(_:)` plays an `.rzx` recording. `makeSnapshot()` and `restore(snapshot:)` save and restore the whole machine.

### Packages

ZXSwift is built from separate packages, each usable on its own:

| Package | What it is |
|---|---|
| [Z80](https://github.com/mattcox/Z80) | The Zilog Z80 CPU, and a disassembler. |
| [AY38910](https://github.com/mattcox/AY38910) | The AY-3-8910 sound chip. |
| [UPD765](https://github.com/mattcox/UPD765) | The µPD765 floppy disk controller and `.dsk` images. |
| [EmulatorKit](https://github.com/mattcox/EmulatorKit) | Paged memory, keyboard matrices, clock division and shared types. |

Within ZXSwift, `ZXCore` is the machine itself, with no Foundation, and builds in Embedded Swift. `ZXSwift` wraps it for desktop hosts, adding file formats, save states and the ROMs. `Scripts/check-embedded.sh` builds every core module in Embedded Swift for a 32-bit Arm target.

## Documentation

The documentation is at [mattcox.github.io/ZXSwift](https://mattcox.github.io/ZXSwift/).

## Installation

ZXSwift is distributed using the [Swift Package Manager](https://swift.org/package-manager). To install it within another Swift package, add it as a dependency within your `Package.swift` manifest:

```swift
let package = Package(
    // . . .
    dependencies: [
        .package(url: "https://github.com/mattcox/ZXSwift.git", branch: "main")
    ],
    // . . .
)
```

Import ZXSwift wherever you'd like to use it:

```swift
import ZXSwift
```

ZXSwift requires a Swift 6 toolchain.

## ZXRun

`ZXRun` is a headless command-line runner, for trying software, scripting checks and reporting bugs.

Run the headless emulator:

```bash
xcrun swift run ZXRun --model 48k --frames 2 --checkpoint-hash
```

Choose a specific TZX Select-block option (0-based):

```bash
xcrun swift run ZXRun --model 48k --tap /path/to/game.tzx --tzx-select-index 1 --frames 600
```

Disable fast ROM tape traps to exercise pure signal-level loading:

```bash
xcrun swift run ZXRun --model 48k --tap /path/to/game.tzx --disable-fast-tape-traps --frames 600
```

Explicit fast-trap policy (`automatic`, `enabled`, `disabled`):

```bash
xcrun swift run ZXRun --model 48k --tap /path/to/game.tzx --fast-tape-traps automatic --frames 600
```

Replay a deterministic frame-indexed input movie:

```bash
xcrun swift run ZXRun --model 48k --tap /path/to/game.tzx --frames 1200 --input-movie /path/to/movie.json --checkpoint-hash
```

Assert milestone frame hashes during replay:

```bash
xcrun swift run ZXRun \
  --model 48k \
  --frames 1200 \
  --input-movie /path/to/movie.json \
  --expect-frame-hash 300:0123ABCD \
  --expect-frame-hash 900:89DEF001
```

Record an interactive session to an input movie:

```bash
xcrun swift run ZXRun --model 48k --interactive --record-input-movie /path/to/movie.json
```

Input movie JSON format:

```json
{
  "version": 1,
  "events": [
    { "frame": 120, "action": "keyDown", "key": "j" },
    { "frame": 132, "action": "keyUp", "key": "j" },
    { "frame": 180, "action": "keysDown", "keys": ["symbol-shift", "p"] },
    { "frame": 204, "action": "keysUp", "keys": ["symbol-shift", "p"] },
    { "frame": 260, "action": "setKempston", "joystick": ["left", "fire"] },
    { "frame": 300, "action": "clearAllKeys" }
  ]
}
```

Gameplay replay smoke scenarios (fixtures + expected milestones):

```bash
./Scripts/smoke-gameplay-replay.sh boot_j
./Scripts/smoke-gameplay-replay.sh 128k_boot
./Scripts/smoke-gameplay-replay.sh 128k_baseline_autoload
./Scripts/smoke-gameplay-replay.sh dizzy_autoload
```

Run replay smoke scenarios in release configuration:

```bash
ZXSWIFT_SMOKE_CONFIGURATION=release ./Scripts/smoke-gameplay-replay.sh 128k_baseline_autoload
```

`dizzy_autoload` requires a local TZX path (`ZXSWIFT_DIZZY_TZX_PATH`), for example:

```bash
ZXSWIFT_DIZZY_TZX_PATH=/path/to/Dizzy.tzx \
  ./Scripts/smoke-gameplay-replay.sh dizzy_autoload
```

Instruction trace run:

```bash
xcrun swift run ZXRun --model 48k --cycles 256 --trace
```

Dump a frame and audio buffer:

```bash
xcrun swift run ZXRun \
  --model 48k \
  --frames 2 \
  --dump-frame /tmp/zx-frame.ppm \
  --dump-audio /tmp/zx-audio.wav
```

Save and load machine snapshots:

```bash
xcrun swift run ZXRun --model 48k --frames 2 --save-snapshot /tmp/zx.snap
xcrun swift run ZXRun --model 48k --load-snapshot /tmp/zx.snap --frames 2 --repeat 2
```

Load a `.sna`, `.z80` or `.szx` snapshot from another emulator (`--model` must match the snapshot's):

```bash
xcrun swift run ZXRun --model 128k --load-snapshot /path/to/game.z80 --interactive
```

Run in interactive REPL mode:

```bash
xcrun swift run ZXRun --model 48k --interactive
```

Quick-load a TAP directly into memory (debug fallback when ROM keyboard/tape flow is unstable):

```bash
xcrun swift run ZXRun --model 48k --tap /path/to/game.tap --quick-load-tape --frames 120
```

Optional jump after quick-load:

```bash
xcrun swift run ZXRun --model 48k --tap /path/to/game.tap --quick-load-tape --quick-load-jump 0xF8D4 --frames 120
```

Generate a deterministic baseline tape (for ROM-loader regression checks):

```bash
python3 Scripts/generate-baseline-tap.py --output /tmp/baseline.tap
xcrun swift run ZXRun --model 48k --tap /tmp/baseline.tap --auto-load-tape --frames 900
```

Load from a disk on the +3, picking the loader from its start-up menu, and write the disk back with anything saved to it:

```bash
xcrun swift run ZXRun --model +3 --disk /path/to/game.dsk --auto-load-disk --frames 900 --save-disk /tmp/game.dsk
```

`--disk-b` puts a second disk in drive B.

Interactive commands:

- `status`
- `stepf [count]`
- `stepc <cycles>`
- `setpc <address>`
- `quickload`
- `keydown <key>` / `keyup <key>` / `keytap <key> [frames]`
- `joystick none|up|down|left|right|fire ...`
- `saveframe <path>`
- `loadtap <path>` / `savetap <path>`
- `loaddisk <path> [a|b]`
- `loadsnapshot <path>` / `savesnapshot <path>`
- `hash`
- `quit`

## Stack smoke check

Run full stack validation (EmulatorKit + Z80 + ZXSwift tests, then ZXRun frame/audio/snapshot smoke checks):

```bash
./Scripts/smoke-stack.sh
```

Include release-configuration replay validation in stack smoke:

```bash
ZXSWIFT_RUN_RELEASE_REPLAY=1 ./Scripts/smoke-stack.sh
```

## Acknowledgements

- [Fuse](https://fuse-emulator.sourceforge.net), the Free Unix Spectrum Emulator, by Philip Kendall and contributors, and its library libspectrum. Fuse was the reference throughout: for timing, contention, the +3's disk drive, and the formats of snapshots, tapes and recordings. Its pictures and recordings are what ZXSwift is checked against.
- The timing and contention research collected by the World of Spectrum community.
- Chris Smith's *The ZX Spectrum ULA: How to Design a Microcomputer*, for the ULA.
- Weiv's measurements of screen snow on real machines, made for the Spectramine emulator.
- The file formats: TZX, devised by Tomaž Kac; SZX, by Jonathan Needle for Spectaculator; and RZX, by Ramsoft.

## License

ZXSwift is available under the MIT License. See [LICENSE](LICENSE).

The ROMs in `Sources/ZXSwift/ROMs` are not covered by that licence. They are © Amstrad, who allow them to be distributed and keep their copyright; see [their notice](Sources/ZXSwift/ROMs/LICENSE.txt).
