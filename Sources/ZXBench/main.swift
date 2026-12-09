//
//  main.swift
//  ZXBench
//
//  Created by Matt Cox on 06/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

// Measures how fast the emulator runs. Always build in release:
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

/// What to run, from the command line.
///
struct Options {
/// Runs per scenario. The fastest is reported.
///
	var repeats = 3

/// Where to write each scenario's last frame, or `nil` not to.
///
	var dumpDirectory: URL?

/// Whether to print each scenario's determinism hashes.
///
	var showFingerprints = false

/// The one scenario to run, or `nil` for all of them.
///
	var onlyScenario: String?

/// Whether to run the scenario with this name.
///
/// - Parameters:
///   - name: The scenario's name.
///
/// - Returns: Whether to run it.
///
	func includes(_ name: String) -> Bool {
		onlyScenario == nil || onlyScenario == name
	}

/// Initialize a new set of options from the command line. Prints usage and
/// exits for anything it doesn't recognise.
///
/// - Parameters:
///   - arguments: The arguments, the program's name first.
///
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
						  --scenario NAME    run only this scenario (cpu-only, boot-48k, ...), e.g. to profile it
						  --fingerprints     print each scenario's determinism hashes
						""")
					exit(argument == "--help" ? 0 : 1)
			}
		}
	}
}

/// A row of the results table, each column padded to its width.
///
/// - Parameters:
///   - columns: The text of each column.
///
/// - Returns: The row.
///
func row(_ columns: [String]) -> String {
	let widths = [12, 10, 10, 10, 11, 10]
	return zip(columns, widths).map { column, width in
		column.count >= width ? column : column + String(repeating: " ", count: width - column.count)
	}.joined(separator: " ")
}

/// A number to a fixed number of decimal places.
///
/// - Parameters:
///   - value: The number.
///   - places: The decimal places.
///
/// - Returns: The number as text.
///
func format(_ value: Double, _ places: Int = 2) -> String {
	String(format: "%.\(places)f", value)
}

let options = Options(arguments: CommandLine.arguments)

#if DEBUG
print("warning: this is a debug build; numbers are meaningless. Use `swift run -c release ZXBench`.\n")
#endif

print(row(["scenario", "emulated", "wall", "speed", "T-states/s", "frames"]))
print(row(["--------", "--------", "----", "-----", "----------", "------"]))

// The bare CPU, against the 3.5 MHz of a 48K Spectrum.
//
if options.includes("cpu-only") {
	let cycles = 175_000_000 // 50 seconds of a 3.5 MHz Z80
	let (seconds, executed) = fastest(of: options.repeats) {
		CPUWorkload.run(cycles: cycles)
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

// Whole machines, driven the way the apps drive them.
//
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
