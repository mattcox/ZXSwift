# ZXSwift
ZX Spectrum emulator written in Swift

## CLI runner

Run the headless emulator:

```bash
xcrun swift run ZXRun --model 48k --frames 2 --checkpoint-hash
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

## Stack smoke check

Run full stack validation (EmulatorKit + Z80 + ZXSwift tests, then ZXRun frame/audio/snapshot smoke checks):

```bash
./Scripts/smoke-stack.sh
```
