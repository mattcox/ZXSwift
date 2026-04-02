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
- `loadsnapshot <path>` / `savesnapshot <path>`
- `hash`
- `quit`

## Stack smoke check

Run full stack validation (EmulatorKit + Z80 + ZXSwift tests, then ZXRun frame/audio/snapshot smoke checks):

```bash
./Scripts/smoke-stack.sh
```
