#!/usr/bin/env bash
#
# Builds the core modules in Embedded Swift for a 32-bit Arm microcontroller, so
# anything that isn't allowed there (Foundation, existentials, Codable,
# untyped throws, ...) fails here rather than on the device.
#
# Needs a swift.org toolchain that includes the embedded standard library
# (Xcode's doesn't). Set SWIFTC to choose one; by default the newest in
# ~/Library/Developer/Toolchains is used.
#
# Usage: Scripts/check-embedded.sh [module ...]   (default: all of them)

set -euo pipefail

# The packages are checked out side by side, as their manifests expect.
root="$(cd "$(dirname "$0")/../.." && pwd)"

# Module name and source directory, in dependency order.
modules=(
	"EmulatorKit:$root/EmulatorKit/Sources/EmulatorKit"
	"AY38910:$root/AY38910/Sources/AY38910"
	"UPD765:$root/UPD765/Sources/UPD765"
	"Z80Core:$root/Z80/Sources/Z80Core"
	# Z80Core is generic, so this specialises it for a flat-RAM bus: the
	# size reported is the whole CPU's code.
	"Z80CoreProbe:$root/ZXSwift/Scripts/EmbeddedProbes"
	# The whole Spectrum, with the CPU specialised for its bus.
	"ZXCore:$root/ZXSwift/Sources/ZXCore"
)

if [[ -z "${SWIFTC:-}" ]]; then
	SWIFTC="$(ls -d "$HOME"/Library/Developer/Toolchains/swift-*.xctoolchain 2>/dev/null | sort -V | tail -1)/usr/bin/swiftc"
fi
if [[ ! -x "$SWIFTC" ]]; then
	echo "error: no swiftc with Embedded Swift support found; set SWIFTC" >&2
	exit 2
fi

# Cortex-M33 microcontrollers run armv7em code; the embedded stdlib ships for it.
target="armv7em-none-none-eabi"
output="$(mktemp -d)"
trap 'rm -rf "$output"' EXIT

flags=(
	-enable-experimental-feature Embedded
	-wmo
	-parse-as-library
	-Osize
	-target "$target"
	-I "$output"
	# Lets modules use `package` access, as SwiftPM builds do.
	-package-name zxswift
)

wanted=("$@")
failed=0
for entry in "${modules[@]}"; do
	name="${entry%%:*}"
	directory="${entry#*:}"
	if [[ ${#wanted[@]} -gt 0 && ! " ${wanted[*]} " =~ " $name " ]]; then
		continue
	fi

	sources=()
	while IFS= read -r -d '' file; do
		sources+=("$file")
	done < <(find "$directory" -name '*.swift' -print0 | sort -z)

	if "$SWIFTC" "${flags[@]}" \
		-module-name "$name" \
		-emit-module -emit-module-path "$output/$name.swiftmodule" \
		-c -o "$output/$name.o" \
		"${sources[@]}" > "$output/$name.log" 2>&1
	then
		# The machine code itself: the .o file also holds symbols and
		# relocations, which never reach flash.
		size=$(xcrun llvm-size -A "$output/$name.o" | awk '$1 == ".text" { print $2 }')
		echo "ok      $name ($size bytes of code)"
	else
		echo "FAILED  $name"
		grep -E 'error:' "$output/$name.log" | sed 's/^/        /' | sort -u | head -40
		failed=1
	fi
done

exit $failed
