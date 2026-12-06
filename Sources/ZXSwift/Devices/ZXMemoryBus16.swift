//
//  ZXMemoryBus16.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

/// A memory bus
///
struct ZXMemoryBus16: Z80CompatibleMemoryBus {
	typealias Address = UInt16
	typealias Value = UInt8

	var contentionTraceSink: ZXInstructionContentionTracer?

	private let rom: [UInt8]
	private var ram: [UInt8]

	init(rom: Data) throws {
		guard rom.count == (16 * 1024) else {
			throw ZXError.invalidROMSize(model: .spectrum16K, expected: 16 * 1024, actual: rom.count)
		}

		self.contentionTraceSink = nil
		self.rom = [UInt8](rom)
		self.ram = [UInt8](repeating: 0x00, count: 16 * 1024)
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		contentionTraceSink?.recordMemoryWrite(address: address)
		if address >= 0x0000 && address <= 0x3FFF {
			// ROM is read-only; writes are ignored on real hardware.
			return
		}
		else if address >= 0x4000 && address <= 0x7FFF {
			ram[Int(address - 0x4000)] = value
		}
		else {
			// 16K machines have no RAM mapped here; writes are ignored.
			return
		}
	}

	func read(_ address: UInt16) -> UInt8 {
		contentionTraceSink?.recordMemoryRead(address: address)
		if address >= 0x0000 && address <= 0x3FFF {
			return rom[Int(address)]
		}
		else if address >= 0x4000 && address <= 0x7FFF {
			return ram[Int(address - 0x4000)]
		}
		
		// Unmapped space on 16K machines reads as open bus.
		return 0xFF
	}
}

extension ZXMemoryBus16: Resettable {
	mutating func reset() {
		ram = [UInt8](repeating: 0x00, count: ram.count)
	}
}

extension ZXMemoryBus16 {
	struct Snapshot: Sendable, Codable {
		let ram: Data
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(ram: Data(ram))
	}

	mutating func restore(snapshot: Snapshot) throws {
		guard snapshot.ram.count == ram.count else {
			throw ZXError.invalidSnapshot(
				reason: "ZXMemoryBus16 RAM size mismatch. Expected \(ram.count) bytes, got \(snapshot.ram.count)."
			)
		}
		ram = [UInt8](snapshot.ram)
	}
}
