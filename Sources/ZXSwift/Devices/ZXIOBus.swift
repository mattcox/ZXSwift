//
//  ZXIOBus.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

struct ZXIOBus: Z80CompatibleIOBus {
	typealias Address = UInt8
	typealias Value = UInt8
	
	private var data: Data
	
	init() {
		data = Data(repeating: 0x00, count: 256)
	}
	
	mutating func write(_ address: UInt8, _ value: UInt8) {
		data[Int(address)] = value
	}
	
	func read(_ address: UInt8) -> UInt8 {
		data[Int(address)]
	}
}

extension ZXIOBus: Resettable {
	mutating func reset() {
		data.removeAll(keepingCapacity: true)
	}
}
