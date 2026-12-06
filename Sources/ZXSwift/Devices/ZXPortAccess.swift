//
//  ZXPortAccess.swift
//  ZXSwift
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import Z80

/// What the CPU sees as the I/O bus: a handle that forwards each port read
/// and write to the machine's concrete ``ZXIOBus``.
///
/// The CPU only knows `any Z80CompatibleIOBus`. If the machine stored the
/// `ZXIOBus` there directly, every use from the machine side would need a
/// cast that copies the whole bus. This handle is a single reference, so it
/// fits in the existential without allocating, and port accesses change the
/// machine's bus in place.
struct ZXPortAccess: Z80CompatibleIOBus {
	typealias Address = UInt16
	typealias Value = UInt8

	unowned let machine: ZXSpectrum

	func read(_ address: UInt16) -> UInt8 {
		machine.io.read(address)
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		machine.io.write(address, value)
	}

	mutating func reset() {
		machine.io.reset()
	}
}
