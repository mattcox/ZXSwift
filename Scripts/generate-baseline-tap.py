#!/usr/bin/env python3
"""Generate a deterministic, minimal ZX Spectrum TAP image for loader checks.

The tape contains one BASIC program block:
10 STOP

This is intentionally simple so ROM LOAD "" flow can be validated without
depending on third-party tape images.
"""

from __future__ import annotations

import argparse
from pathlib import Path


def xor_checksum(block: bytes) -> int:
    value = 0
    for byte in block:
        value ^= byte
    return value & 0xFF


def pack_tap_block(flag: int, payload: bytes) -> bytes:
    body = bytes([flag]) + payload
    checksum = xor_checksum(body)
    full = body + bytes([checksum])
    length = len(full).to_bytes(2, "little")
    return length + full


def build_program_data() -> bytes:
    # One BASIC line:
    #   10 STOP
    # Line format: [lineNumberBE][lineLengthLE][tokenizedContent][0x0D]
    # The ROM keeps line numbers high byte first, unlike everything else.
    line_number = (10).to_bytes(2, "big")
    tokenized = bytes([0xE2, 0x0D])  # STOP + ENTER
    line_length = len(tokenized).to_bytes(2, "little")
    return line_number + line_length + tokenized


def build_program_header(data_length: int) -> bytes:
    # Header payload format (17 bytes):
    # type, filename[10], length[2], param1[2], param2[2]
    # type=0 means BASIC program.
    # param1 autostart line (10), param2 offset of variables (=end of program).
    file_name = b"BASELINE  "  # 10 bytes padded.
    header = bytearray()
    header.append(0x00)  # Program.
    header.extend(file_name)
    header.extend(data_length.to_bytes(2, "little"))
    header.extend((10).to_bytes(2, "little"))  # Autostart line.
    header.extend(data_length.to_bytes(2, "little"))  # Vars start offset.
    return bytes(header)


def build_tap() -> bytes:
    program_data = build_program_data()
    program_header = build_program_header(len(program_data))
    return pack_tap_block(0x00, program_header) + pack_tap_block(0xFF, program_data)


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate a deterministic baseline TAP.")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("baseline.tap"),
        help="Output TAP path (default: baseline.tap)",
    )
    args = parser.parse_args()

    tap_data = build_tap()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(tap_data)
    print(f"Wrote baseline TAP: {args.output} ({len(tap_data)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
