# ``ZXSwift``

The Sinclair ZX Spectrum.

## Overview

``ZXSpectrum`` emulates the 16K, 48K, 128K, +2, +2A and +3, accurately to
the T-state. It runs the machine and hands back pictures, sound and state;
the host draws the pictures, plays the sound and passes in key presses.

It loads tapes, +3 disks and snapshots, saves and restores the whole
machine, and plays RZX input recordings. The machine itself is ZXCore,
which builds in Embedded Swift; ZXSwift wraps it for desktop hosts.

## Topics

### The machine

- ``ZXSpectrum``
- ``ZXInputEvent``
- ``ZXError``

### ROMs

- ``ROMProvider``
- ``BundleROMProvider``
- ``StaticROMProvider``

### Tapes

- ``ZXFastTapeTrapPolicy``
- ``ZXTapeRuntimeDiagnostics``

### Recordings

- ``ZXInputRecording``

### Start-up

- ``ZXStartupKeyboardInputReadiness``
