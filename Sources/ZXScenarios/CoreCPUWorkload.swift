//
//  CoreCPUWorkload.swift
//  ZXScenarios
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Z80Core

/// ``CPUWorkload``'s program on the new ``Z80CPU``, so the two cores can be
/// compared directly.
///
/// The bus lives in this module, not in Z80Core, so this also checks that
/// the core specialises for a machine's bus across modules.
public enum CoreCPUWorkload {
	/// Runs the program until at least `cycles` T-states have executed.
	///
	/// - Returns: The exact number of T-states executed.
	@discardableResult
	public static func run(cycles: Int) -> Int {
		var bus = FlatBus(program: CPUWorkload.program)
		var cpu = Z80CPU()
		cpu.run(until: cycles, &bus)
		return cpu.cycles
	}
}

/// 64 KiB of RAM and nothing else: no contention, no ports.
private struct FlatBus: Z80Bus {
	var bytes: [UInt8]

	init(program: [UInt8]) {
		bytes = Array(repeating: 0, count: 65_536)
		bytes.replaceSubrange(0..<program.count, with: program)
	}

	func read(_ address: UInt16, at cycle: Int) -> UInt8 {
		bytes[Int(address)]
	}

	mutating func write(_ address: UInt16, _ value: UInt8, at cycle: Int) {
		bytes[Int(address)] = value
	}

	func input(_ port: UInt16, at cycle: Int) -> UInt8 {
		0xFF
	}

	func output(_ port: UInt16, _ value: UInt8, at cycle: Int) {
	}
}
