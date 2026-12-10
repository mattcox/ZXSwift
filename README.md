# ZXSwift
ZX Spectrum emulator written in Swift

## CLI runner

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
