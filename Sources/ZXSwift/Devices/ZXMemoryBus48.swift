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
	
	private let rom: Data
	private var ram: Data
	
	init(rom: Data) throws {
		guard rom.count == (16 * 1024) else {
			throw ZXError.invalidROMSize(model: .spectrum48K, expected: 16 * 1024, actual: rom.count)
		}
	
		self.rom = rom
		self.ram = Data(repeating: 0x00, count: 48 * 1024)
	}
	
	mutating func write(_ address: UInt16, _ value: UInt8) {
		if address >= 0x0000 && address <= 0x3FFF {
			// ROM is read-only; writes are ignored on real hardware.
			return
		}
		else if address >= 0x4000 && address <= 0xFFFF {
			ram[Int(address - 0x4000)] = value
		}
	}
	
	func read(_ address: UInt16) -> UInt8 {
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
		ram = Data(repeating: 0x00, count: ram.count)
	}
}
