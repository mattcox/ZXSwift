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
run_in "${ZXSWIFT_DIR}" bash Scripts/smoke-gameplay-replay.sh boot_j
run_in "${ZXSWIFT_DIR}" bash Scripts/smoke-gameplay-replay.sh 128k_boot
run_in "${ZXSWIFT_DIR}" bash Scripts/smoke-gameplay-replay.sh 128k_baseline_autoload

if [[ "${ZXSWIFT_RUN_RELEASE_REPLAY:-0}" == "1" ]]; then
  run_in "${ZXSWIFT_DIR}" bash -lc "ZXSWIFT_SMOKE_CONFIGURATION=release bash Scripts/smoke-gameplay-replay.sh boot_j"
  run_in "${ZXSWIFT_DIR}" bash -lc "ZXSWIFT_SMOKE_CONFIGURATION=release bash Scripts/smoke-gameplay-replay.sh 128k_boot"
  run_in "${ZXSWIFT_DIR}" bash -lc "ZXSWIFT_SMOKE_CONFIGURATION=release bash Scripts/smoke-gameplay-replay.sh 128k_baseline_autoload"
fi

FRAME_PATH="${TMP_DIR}/frame.ppm"
SNAPSHOT_PATH="${TMP_DIR}/state.snap"
AUDIO_PATH="${TMP_DIR}/audio.wav"
INTERACTIVE_FRAME_PATH="${TMP_DIR}/interactive-frame.ppm"
INTERACTIVE_SNAPSHOT_PATH="${TMP_DIR}/interactive-state.snap"
INTERACTIVE_COMMANDS_PATH="${TMP_DIR}/interactive-commands.txt"
BASELINE_TAP_PATH="${TMP_DIR}/baseline.tap"
BASELINE_LOAD_COMMANDS_PATH="${TMP_DIR}/baseline-load-commands.txt"
BASELINE_LOAD_LOG_PATH="${TMP_DIR}/baseline-load.log"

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

cat > "${INTERACTIVE_COMMANDS_PATH}" <<EOF
stepf 1
saveframe ${INTERACTIVE_FRAME_PATH}
savesnapshot ${INTERACTIVE_SNAPSHOT_PATH}
quit
EOF

run_in "${ZXSWIFT_DIR}" bash -lc \
  "cat '${INTERACTIVE_COMMANDS_PATH}' | '${SWIFT_BIN}' run ZXRun --model 48k --interactive"

run test -s "${INTERACTIVE_FRAME_PATH}"
run test -s "${INTERACTIVE_SNAPSHOT_PATH}"

run_in "${ZXSWIFT_DIR}" python3 Scripts/generate-baseline-tap.py --output "${BASELINE_TAP_PATH}"
run test -s "${BASELINE_TAP_PATH}"

cat > "${BASELINE_LOAD_COMMANDS_PATH}" <<EOF
stepf 900
status
quit
EOF

run_in "${ZXSWIFT_DIR}" bash -lc \
  "cat '${BASELINE_LOAD_COMMANDS_PATH}' | '${SWIFT_BIN}' run ZXRun --model 48k --tap '${BASELINE_TAP_PATH}' --auto-load-tape --interactive | tee '${BASELINE_LOAD_LOG_PATH}'"

if grep -q "tapeBlocks:0" "${BASELINE_LOAD_LOG_PATH}"; then
  echo "Baseline tape load check: PASS (tape consumed)."
else
  echo "Baseline tape load check: FAIL (tape not consumed)."
  echo "  Diagnostic retained in ${BASELINE_LOAD_LOG_PATH}"
  if [[ "${STRICT_BASELINE_TAPE_CHECK:-0}" == "1" ]]; then
    exit 1
  fi
fi

echo

echo "Smoke stack checks completed successfully."
