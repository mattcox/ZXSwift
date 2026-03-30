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
	
	private let rom: Data
	private var ram: Data
	
	init() throws {
		guard let url = Bundle.module.url(forResource: "ZXSpectrum16", withExtension: "rom") else {
			throw ZXError.romNotFound
		}
		let rom = try Data(contentsOf: url)
		precondition(rom.count == (16 * 1024), "The ROM is an unexpected size")
	
		self.rom = rom
		self.ram = Data(repeating: 0x00, count: 16 * 1024)
	}
	
	mutating func write(_ address: UInt16, _ value: UInt8) {
		if address >= 0x0000 && address <= 0x3FFF {
			preconditionFailure("Attempting write to read only memory")
		}
		else if address >= 0x4000 && address <= 0x7FFF {
			ram[Int(address)] = value
		}
		else {
			preconditionFailure("Out of bounds memory access")
		}
	}
	
	func read(_ address: UInt16) -> UInt8 {
		if address >= 0x0000 && address <= 0x3FFF {
			return rom[Int(address)]
		}
		else if address >= 0x4000 && address <= 0x7FFF {
			return ram[Int(address)]
		}
		
		preconditionFailure("Out of bounds memory access")
	}
}

extension ZXMemoryBus16: Resettable {
	mutating func reset() {
		ram.removeAll(keepingCapacity: true)
	}
}
