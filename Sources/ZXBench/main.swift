//
//  main.swift
//  ZXBench
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//
//  Measures how fast the emulator runs. Always build in release:
//
//      swift run -c release ZXBench
//      swift run -c release ZXBench --repeat 5
//      swift run -c release ZXBench --dump-frames /tmp/frames   # PPM of each scenario's last frame
//

import EmulatorKit
import EmulatorTesting
import Foundation
import ZXScenarios
import ZXSwift

struct Options {
	var repeats = 3
	var dumpDirectory: URL?
	var showFingerprints = false
	var onlyScenario: String?

	/// Whether to run the scenario with this name.
	func includes(_ name: String) -> Bool {
		onlyScenario == nil || onlyScenario == name
	}

	init(arguments: [String]) {
		var remaining = arguments.dropFirst()
		while let argument = remaining.popFirst() {
			switch argument {
				case "--repeat":
					repeats = max(1, Int(remaining.popFirst() ?? "") ?? repeats)
				case "--dump-frames":
					dumpDirectory = remaining.popFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }
				case "--fingerprints":
					showFingerprints = true
				case "--scenario":
					onlyScenario = remaining.popFirst()
				default:
					print("""
						usage: ZXBench [--repeat N] [--scenario NAME] [--dump-frames DIR] [--fingerprints]
						  --repeat N         runs per scenario; the fastest is reported (default 3)
						  --dump-frames DIR  write each scenario's last frame as a PPM image
						  --scenario NAME    run only this scenario (cpu-only, cpu-core, boot-48k, ...), e.g. to profile it
						  --fingerprints     print each scenario's determinism hashes
						""")
					exit(argument == "--help" ? 0 : 1)
			}
		}
	}
}

/// Runs `body` several times and returns the fastest wall time in seconds,
/// along with the last value it produced.
func row(_ columns: [String]) -> String {
	let widths = [12, 10, 10, 10, 11, 10]
	return zip(columns, widths).map { column, width in
		column.count >= width ? column : column + String(repeating: " ", count: width - column.count)
	}.joined(separator: " ")
}

func format(_ value: Double, _ places: Int = 2) -> String {
	String(format: "%.\(places)f", value)
}

/// Writes a frame as a binary PPM, which Preview and most image tools open.
let options = Options(arguments: CommandLine.arguments)

#if DEBUG
print("warning: this is a debug build; numbers are meaningless. Use `swift run -c release ZXBench`.\n")
#endif

print(row(["scenario", "emulated", "wall", "speed", "T-states/s", "frames"]))
print(row(["--------", "--------", "----", "-----", "----------", "------"]))

// The bare CPU, against the 3.5 MHz of a 48K Spectrum.
if options.includes("cpu-only") {
	let cycles = 175_000_000 // 50 seconds of a 3.5 MHz Z80
	let (seconds, executed) = try fastest(of: options.repeats) {
		try CPUWorkload.run(cycles: cycles)
	}
	let emulated = Double(executed) / 3_500_000
	print(row([
		"cpu-only",
		format(emulated, 1) + " s",
		format(seconds) + " s",
		format(emulated / seconds, 1) + "x",
		format(Double(executed) / seconds / 1e6, 1) + "M",
		"-",
	]))
}

// The same program on the new Z80Core (Phase 4), whose bus is a plain struct.
if options.includes("cpu-core") {
	// Both cores must end the same run on the same T-state, or the timing
	// differs and the speeds aren't comparable.
	let oldCore = try CPUWorkload.run(cycles: 1_000_000)
	let newCore = CoreCPUWorkload.run(cycles: 1_000_000)
	precondition(oldCore == newCore, "cpu-core ran \(newCore) T-states where the old core ran \(oldCore)")

	let cycles = 175_000_000
	let (seconds, executed) = fastest(of: options.repeats) {
		CoreCPUWorkload.run(cycles: cycles)
	}
	let emulated = Double(executed) / 3_500_000
	print(row([
		"cpu-core",
		format(emulated, 1) + " s",
		format(seconds) + " s",
		format(emulated / seconds, 1) + "x",
		format(Double(executed) / seconds / 1e6, 1) + "M",
		"-",
	]))
}

// Whole machines, driven the way the apps drive them.
for scenario in Scenario.all where options.includes(scenario.name) {
	let (seconds, result) = try fastest(of: options.repeats) {
		try ScenarioRunner.run(scenario)
	}
	let cycles = Double(result.fingerprint.totalCycles)
	let emulated = cycles / Double(scenario.model.cpuClockHz)
	print(row([
		scenario.name,
		format(emulated, 1) + " s",
		format(seconds) + " s",
		format(emulated / seconds, 1) + "x",
		format(cycles / seconds / 1e6, 1) + "M",
		"\(scenario.frameCount)",
	]))

	if options.showFingerprints {
		print("    \(result.fingerprint)")
	}
	if let directory = options.dumpDirectory, let frame = result.lastFrame {
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try Data(ppmBytes(of: frame)).write(to: directory.appendingPathComponent("\(scenario.name).ppm"))
	}
}
