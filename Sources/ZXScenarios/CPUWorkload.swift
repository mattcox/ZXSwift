//
//  CPUWorkload.swift
//  ZXScenarios
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import Z80

/// A Z80 on its own with 64 KiB of flat RAM, running a fixed mix of
/// instructions in an endless loop.
///
/// This isolates the cost of the CPU core from the rest of the Spectrum
/// (contention, video, audio, tape), so the two can be optimised and
/// measured separately.
public enum CPUWorkload {
	/// The benchmark program. It loops forever over a mix of common work:
	/// a block copy, indexed loads and stores, ALU, CB-prefixed bit and shift
	/// operations, stack traffic, a call and relative jumps.
	public static let program: [UInt8] = [
		0x31, 0xFF, 0xFF,       // 0000  LD SP,FFFFh
		                        //       loop:
		0x21, 0x00, 0x80,       // 0003  LD HL,8000h
		0x11, 0x00, 0x90,       // 0006  LD DE,9000h
		0x01, 0x00, 0x01,       // 0009  LD BC,0100h
		0xED, 0xB0,             // 000C  LDIR
		0xDD, 0x21, 0x00, 0x80, // 000E  LD IX,8000h
		0x06, 0x00,             // 0012  LD B,0          ; 256 passes
		                        //       inner:
		0xDD, 0x7E, 0x00,       // 0014  LD A,(IX+0)
		0x86,                   // 0017  ADD A,(HL)
		0xA9,                   // 0018  XOR C
		0xDD, 0x77, 0x01,       // 0019  LD (IX+1),A
		0x07,                   // 001C  RLCA
		0xCB, 0x5F,             // 001D  BIT 3,A
		0x28, 0x01,             // 001F  JR Z,+1
		0x0C,                   // 0021  INC C
		0xCB, 0x3F,             // 0022  SRL A
		0x23,                   // 0024  INC HL
		0xDD, 0x23,             // 0025  INC IX
		0xE5,                   // 0027  PUSH HL
		0xD1,                   // 0028  POP DE
		0x10, 0xE9,             // 0029  DJNZ inner
		0xCD, 0x30, 0x00,       // 002B  CALL sub
		0x18, 0xD3,             // 002E  JR loop
		                        //       sub:
		0xED, 0x5A,             // 0030  ADC HL,DE
		0xC9,                   // 0032  RET
	]

	/// Runs the program until at least `cycles` T-states have executed.
	///
	/// - Returns: The exact number of T-states executed.
	@discardableResult
	public static func run(cycles: Int) throws -> Int {
		let machine = FlatMachine(program: program)
		var executed = 0
		while executed < cycles {
			executed += try machine.processor.step(using: machine)
		}
		return executed
	}
}

private struct FlatMemory: Z80CompatibleMemoryBus {
	private var bytes: [UInt8]

	init(program: [UInt8]) {
		bytes = Array(repeating: 0, count: 65_536)
		bytes.replaceSubrange(0..<program.count, with: program)
	}

	func read(_ address: UInt16) -> UInt8 {
		bytes[Int(address)]
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		bytes[Int(address)] = value
	}

	mutating func reset() {
		bytes = Array(repeating: 0, count: 65_536)
	}
}

private struct NoPorts: Z80CompatibleIOBus {
	func read(_ address: UInt16) -> UInt8 {
		0xFF
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
	}

	mutating func reset() {
	}
}

private final class FlatMachine: Z80CompatibleVirtualMachine {
	let processor = Z80()
	var memory: any Z80CompatibleMemoryBus
	var ports: any Z80CompatibleIOBus = NoPorts()

	init(program: [UInt8]) {
		memory = FlatMemory(program: program)
	}

	func reset() {
		processor.reset()
		memory.reset()
		ports.reset()
	}
}
