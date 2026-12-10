#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
SWIFT_CONFIGURATION="${ZXSWIFT_SMOKE_CONFIGURATION:-debug}"

SCENARIO="${1:-boot_j}"

MODEL="48k"
FRAMES="120"
MOVIE_PATH="${ROOT_DIR}/Fixtures/Movies/boot_j.movie.json"
EXPECTATIONS_PATH="${ROOT_DIR}/Fixtures/Expectations/boot_j.48k.framehashes.txt"
EXTRA_ARGS=()
EXPECT_HASH=""

case "${SCENARIO}" in
  boot_j)
    ;;

  128k_boot)
    MODEL="128k"
    MOVIE_PATH="${ROOT_DIR}/Fixtures/Movies/boot_idle.movie.json"
    EXPECTATIONS_PATH="${ROOT_DIR}/Fixtures/Expectations/boot_idle.128k.framehashes.txt"
    ;;

  128k_baseline_autoload)
    MODEL="128k"
    FRAMES="400"
    MOVIE_PATH="${ROOT_DIR}/Fixtures/Movies/boot_idle.movie.json"
    EXPECTATIONS_PATH="${ROOT_DIR}/Fixtures/Expectations/baseline_autoload.128k.framehashes.txt"
    TAPE_PATH="${ROOT_DIR}/Fixtures/Tapes/baseline.tap"
    if [[ ! -f "${TAPE_PATH}" ]]; then
      echo "Missing tape fixture: ${TAPE_PATH}" >&2
      exit 1
    fi
    EXTRA_ARGS+=(--tap "${TAPE_PATH}" --auto-load-tape)
    EXPECT_HASH="7FBA520470EE0A63"
    ;;

  dizzy_autoload)
    MOVIE_PATH="${ROOT_DIR}/Fixtures/Movies/dizzy_autoload.movie.json"
    EXPECTATIONS_PATH="${ROOT_DIR}/Fixtures/Expectations/dizzy_autoload.48k.framehashes.txt"
    FRAMES="3495"

    TAPE_PATH="${ZXSWIFT_DIZZY_TZX_PATH:-}"
    if [[ -z "${TAPE_PATH}" || ! -f "${TAPE_PATH}" ]]; then
      echo "Missing tape fixture: ${TAPE_PATH}" >&2
      echo "Set ZXSWIFT_DIZZY_TZX_PATH to a local Dizzy .tzx path." >&2
      exit 1
    fi
    EXTRA_ARGS+=(--tap "${TAPE_PATH}")
    ;;

  *)
    echo "Unknown scenario '${SCENARIO}'. Supported: boot_j, 128k_boot, 128k_baseline_autoload, dizzy_autoload" >&2
    exit 1
    ;;
esac

if [[ ! -f "${MOVIE_PATH}" ]]; then
  echo "Missing movie fixture: ${MOVIE_PATH}" >&2
  exit 1
fi

if [[ ! -f "${EXPECTATIONS_PATH}" ]]; then
  echo "Missing expectations fixture: ${EXPECTATIONS_PATH}" >&2
  exit 1
fi

EXPECT_ARGS=()
while IFS= read -r line; do
  line="${line%%#*}"
  line="$(echo "${line}" | tr -d '[:space:]')"
  [[ -z "${line}" ]] && continue
  EXPECT_ARGS+=(--expect-frame-hash "${line}")
done < "${EXPECTATIONS_PATH}"

if [[ ${#EXPECT_ARGS[@]} -eq 0 ]]; then
  echo "No expectations parsed from ${EXPECTATIONS_PATH}" >&2
  exit 1
fi

CMD=(
  xcrun swift run --configuration "${SWIFT_CONFIGURATION}" ZXRun
  --model "${MODEL}"
  --frames "${FRAMES}"
  --input-movie "${MOVIE_PATH}"
)
if [[ ${#EXTRA_ARGS[@]} -gt 0 ]]; then
  CMD+=("${EXTRA_ARGS[@]}")
fi
CMD+=("${EXPECT_ARGS[@]}")
if [[ -n "${EXPECT_HASH}" ]]; then
  CMD+=(--expect-hash "${EXPECT_HASH}")
fi
CMD+=(--checkpoint-hash)

cd "${ROOT_DIR}"

set -x
"${CMD[@]}"
set +x

echo "Gameplay replay smoke passed for scenario '${SCENARIO}'."
