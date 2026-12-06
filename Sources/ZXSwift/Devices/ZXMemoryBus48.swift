//
//  ZXMemoryBus48.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

struct ZXMemoryBus48: Z80CompatibleMemoryBus {
	typealias Address = UInt16
	typealias Value = UInt8

	var contentionTraceSink: ZXInstructionContentionTracer?

	private let rom: [UInt8]
	private var ram: [UInt8]

	init(rom: Data) throws {
		guard rom.count == (16 * 1024) else {
			throw ZXError.invalidROMSize(model: .spectrum48K, expected: 16 * 1024, actual: rom.count)
		}

		self.contentionTraceSink = nil
		self.rom = [UInt8](rom)
		self.ram = [UInt8](repeating: 0x00, count: 48 * 1024)
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		contentionTraceSink?.recordMemoryWrite(address: address)
		if address >= 0x0000 && address <= 0x3FFF {
			// ROM is read-only; writes are ignored on real hardware.
			return
		}
		else if address >= 0x4000 && address <= 0xFFFF {
			ram[Int(address - 0x4000)] = value
		}
	}

	func read(_ address: UInt16) -> UInt8 {
		contentionTraceSink?.recordMemoryRead(address: address)
		if address >= 0x0000 && address <= 0x3FFF {
			return rom[Int(address)]
		}
		else if address >= 0x4000 && address <= 0xFFFF {
			return ram[Int(address - 0x4000)]
		}
		
		return 0xFF
	}
}

extension ZXMemoryBus48: Resettable {
	mutating func reset() {
		ram = [UInt8](repeating: 0x00, count: ram.count)
	}
}

extension ZXMemoryBus48 {
	struct Snapshot: Sendable, Codable {
		let ram: Data
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(ram: Data(ram))
	}

	mutating func restore(snapshot: Snapshot) throws {
		guard snapshot.ram.count == ram.count else {
			throw ZXError.invalidSnapshot(
				reason: "ZXMemoryBus48 RAM size mismatch. Expected \(ram.count) bytes, got \(snapshot.ram.count)."
			)
		}
		ram = [UInt8](snapshot.ram)
	}
}
