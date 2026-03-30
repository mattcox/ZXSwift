//
//  ZXMemoryBus128.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

struct ZXMemoryBus128: Z80CompatibleMemoryBus {
	typealias Address = UInt16
	typealias Value = UInt8
	
	private let rom: Data
	private var ram: Data
	
	init() throws {
		guard let url = Bundle.module.url(forResource: "ZXSpectrum128", withExtension: "rom") else {
			throw ZXError.romNotFound
		}
		let rom = try Data(contentsOf: url)
		precondition(rom.count == (32 * 1024), "The ROM is an unexpected size")
	
		self.rom = rom
		self.ram = Data(repeating: 0x00, count: 128 * 1024)	// TODO: This needs to support paging.
	}
	
	mutating func write(_ address: UInt16, _ value: UInt8) {
		// TODO: Implement.
		fatalError("Not implemented")
	}
	
	func read(_ address: UInt16) -> UInt8 {
		// TODO: Implement.
		fatalError("Not implemented")
	}
}

extension ZXMemoryBus128: Resettable {
	mutating func reset() {
		ram.removeAll(keepingCapacity: true)
	}
}
