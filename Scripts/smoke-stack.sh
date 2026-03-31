#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"

EMULATORKIT_DIR="${WORKSPACE_DIR}/EmulatorKit"
Z80_DIR="${WORKSPACE_DIR}/Z80"
ZXSWIFT_DIR="${WORKSPACE_DIR}/ZXSwift"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

SWIFT_BIN="$(xcrun --find swift)"

run() {
  echo
  echo "==> $*"
  "$@"
}

run_in() {
  local dir="$1"
  shift
  echo
  echo "==> (cd ${dir} && $*)"
  (
    cd "${dir}"
    "$@"
  )
}

run_in "${EMULATORKIT_DIR}" "${SWIFT_BIN}" test
run_in "${Z80_DIR}" "${SWIFT_BIN}" test
run_in "${ZXSWIFT_DIR}" "${SWIFT_BIN}" test

FRAME_PATH="${TMP_DIR}/frame.ppm"
SNAPSHOT_PATH="${TMP_DIR}/state.snap"
AUDIO_PATH="${TMP_DIR}/audio.wav"

run_in "${ZXSWIFT_DIR}" "${SWIFT_BIN}" run ZXRun \
  --model 48k \
  --frames 2 \
  --dump-frame "${FRAME_PATH}" \
  --dump-audio "${AUDIO_PATH}" \
  --checkpoint-hash

run test -s "${FRAME_PATH}"
run test -s "${AUDIO_PATH}"

run_in "${ZXSWIFT_DIR}" "${SWIFT_BIN}" run ZXRun \
  --model 48k \
  --frames 2 \
  --save-snapshot "${SNAPSHOT_PATH}" \
  --checkpoint-hash

run test -s "${SNAPSHOT_PATH}"

run_in "${ZXSWIFT_DIR}" "${SWIFT_BIN}" run ZXRun \
  --model 48k \
  --load-snapshot "${SNAPSHOT_PATH}" \
  --frames 2 \
  --repeat 2 \
  --checkpoint-hash

echo

echo "Smoke stack checks completed successfully."
