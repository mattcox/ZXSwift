//
//  Z80CoreProbe.swift
//  check-embedded.sh
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

// Z80Core is generic over its bus, so compiled on its own it emits almost
// nothing, and Embedded Swift only checks generic code once it is
// specialised. This wires it to a flat-RAM bus, as a machine would, so the
// whole CPU is compiled for the device and its code size can be measured.

import Z80Core

struct ProbeBus: Z80Bus {
	var memory: [UInt8] = Array(repeating: 0, count: 65_536)

	func read(_ address: UInt16, at cycle: Int) -> UInt8 {
		memory[Int(address)]
	}

	mutating func write(_ address: UInt16, _ value: UInt8, at cycle: Int) {
		memory[Int(address)] = value
	}

	func input(_ port: UInt16, at cycle: Int) -> UInt8 {
		0xFF
	}

	func output(_ port: UInt16, _ value: UInt8, at cycle: Int) {
	}
}

public func runProbe(cycles: Int) -> Int {
	var cpu = Z80CPU()
	var bus = ProbeBus()
	cpu.interruptLine = true
	cpu.requestNonMaskableInterrupt()
	cpu.run(until: cycles, &bus)
	return cpu.cycles
}
