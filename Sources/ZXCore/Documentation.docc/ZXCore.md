# ``ZXCore``

The ZX Spectrum's hardware, for any host.

## Overview

ZXCore is the machine without any host: the memory and its contention, the
ULA's screen and beam, the ports, the beeper and the AY, the tape player and
the +3's disk drive. It has no dependency on Foundation and builds in
Embedded Swift, so it runs on microcontrollers as well as desktops.

Most hosts use ZXSwift's `ZXSpectrum`, which wraps ``ZXMachine`` with file
formats, save states and the ROMs.

## Topics

### The machine

- ``ZXMachine``
- ``Model``
- ``Paging``
- ``ZXBus``
- ``ZXMemory``
- ``ZXContention``

### Video

- ``ZXVideo``
- ``ZXBeam``
- ``ZXVideoRow``
- ``ZXRowRenderer``
- ``ZXScreen``

### Sound

- ``ZXSound``

### Input

- ``ZXKey``
- ``ZXJoystick``
- ``ZXJoystickState``

### Tapes

- ``ZXTapeImage``
- ``ZXTapeBlock``
- ``ZXTapeError``
- ``ZXTapePlayer``
- ``ZXTapeSignal``
- ``ZXTapeSignalEvent``
- ``ZXTapeSignalKind``
- ``ZXTapeSignalAction``
- ``ZXTapeDataTimings``
- ``ZXTapeTrap``

### Snapshots

- ``ZXSnapshotFile``
- ``ZXSnapshotFileError``
