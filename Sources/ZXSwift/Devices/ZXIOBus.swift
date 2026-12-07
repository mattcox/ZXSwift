//
//  ZXIOBus.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import AY38910
import EmulatorKit
import Foundation
import Z80

struct ZXIOBus: Z80CompatibleIOBus {
	typealias Address = UInt16
	typealias Value = UInt8

	private final class RuntimeState {
		var ulaReadCountSincePoll: UInt16 = 0
	}

	private let supportsAY: Bool
	/// Eight half-rows of five keys, selected by the high byte of the port.
	private var keyboard: KeyMatrix
	private(set) var borderColor: UInt8
	private var earInputHigh: Bool
	private(set) var beeperHigh: Bool
	private(set) var micOutputHigh: Bool
	private var kempstonState: UInt8
	private var pending128PagingValue: UInt8?
	private var ay: AY38910?
	private var runtimeState: RuntimeState
	var contentionTraceSink: ZXInstructionContentionTracer?

	/// The 128K's AY runs at half the CPU clock, 1.7734 MHz.
	private static let ayClockDivider = 2

	init(supportsAY: Bool = false) {
		self.supportsAY = supportsAY
		self.keyboard = KeyMatrix(rowCount: 8, columnCount: 5)
		self.borderColor = 0x00
		self.earInputHigh = true
		self.beeperHigh = false
		self.micOutputHigh = false
		self.kempstonState = 0x00
		self.pending128PagingValue = nil
		self.ay = supportsAY ? AY38910(clockDivider: Self.ayClockDivider) : nil
		self.runtimeState = RuntimeState()
		self.contentionTraceSink = nil
	}

	func read(_ address: UInt16) -> UInt8 {
		contentionTraceSink?.recordPortRead(address: address)
		if isULAPort(address) {
			let next = Int(runtimeState.ulaReadCountSincePoll) + 1
			runtimeState.ulaReadCountSincePoll = UInt16(min(next, Int(UInt16.max)))
		}

		if (address & 0x00FF) == 0x001F {
			return kempstonState
		}

		if supportsAY, isAYRegisterPort(address) {
			return ay?.readSelectedRegister() ?? 0xFF
		}

		guard isULAPort(address) else {
			return 0xFF
		}

		let keyboardBits = keyboard.read(selectingRows: UInt8(address >> 8))

		var result: UInt8 = 0xE0 | keyboardBits
		if earInputHigh {
			result |= 0x40
		}
		else {
			result &= ~0x40
		}
		return result
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		contentionTraceSink?.recordPortWrite(address: address)

		if supportsAY {
			if isAYRegisterPort(address) {
				ay?.selectRegister(value)
				return
			}
			if isAYDataPort(address) {
				ay?.writeSelectedRegister(value)
				return
			}
		}

		if is128PagingPort(address) {
			pending128PagingValue = value
			return
		}

		guard isULAPort(address) else {
			return
		}

		borderColor = value & 0x07
		beeperHigh = (value & 0x10) != 0
		micOutputHigh = (value & 0x08) != 0
	}

	mutating func setKey(_ key: ZXKey, pressed: Bool) {
		let (row, bit) = key.matrixAddress
		keyboard.setKey(row: row, column: Int(bit), pressed: pressed)
	}

	mutating func clearAllKeys() {
		keyboard.releaseAllKeys()
	}

	mutating func setKempstonState(_ state: ZXKempstonJoystickState) {
		kempstonState = state.rawValue & 0x1F
	}

	mutating func setEarInputHigh(_ high: Bool) {
		earInputHigh = high
	}

	mutating func consumePending128PagingValue() -> UInt8? {
		defer {
			pending128PagingValue = nil
		}
		return pending128PagingValue
	}

	mutating func consumeULAPortReadCount() -> Int {
		defer {
			runtimeState.ulaReadCountSincePoll = 0
		}
		return Int(runtimeState.ulaReadCountSincePoll)
	}

	var tapeOutputHigh: Bool {
		micOutputHigh || beeperHigh
	}

	mutating func advanceAY(cycles: Int) -> Double {
		guard supportsAY else {
			return 0
		}
		ay?.advance(cycles: cycles)
		return ay?.mixedSample() ?? 0
	}

	private func isULAPort(_ address: UInt16) -> Bool {
		(address & 0x0001) == 0
	}

	private func is128PagingPort(_ address: UInt16) -> Bool {
		(address & 0xC002) == 0x4000
	}

	private func isAYRegisterPort(_ address: UInt16) -> Bool {
		(address & 0xC002) == 0xC000
	}

	private func isAYDataPort(_ address: UInt16) -> Bool {
		(address & 0xC002) == 0x8000
	}
}

extension ZXIOBus {
	struct Snapshot: Sendable, Codable {
		let supportsAY: Bool?
		let keyboardRows: [UInt8]
		let borderColor: UInt8
		let earInputHigh: Bool
		let beeperHigh: Bool
		let micOutputHigh: Bool
		let kempstonState: UInt8
		let pending128PagingValue: UInt8?
		let ulaReadCountSincePoll: UInt16
		let aySnapshot: AY38910.Snapshot?
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(
			supportsAY: supportsAY,
			keyboardRows: keyboard.rows,
			borderColor: borderColor,
			earInputHigh: earInputHigh,
			beeperHigh: beeperHigh,
			micOutputHigh: micOutputHigh,
			kempstonState: kempstonState,
			pending128PagingValue: pending128PagingValue,
			ulaReadCountSincePoll: runtimeState.ulaReadCountSincePoll,
			aySnapshot: ay?.makeSnapshot()
		)
	}

	mutating func restore(snapshot: Snapshot) throws {
		guard snapshot.keyboardRows.count == 8 else {
			throw ZXError.invalidSnapshot(
				reason: "ZXIOBus keyboard row count mismatch. Expected 8 rows, got \(snapshot.keyboardRows.count)."
			)
		}
		for (index, row) in snapshot.keyboardRows.enumerated() {
			guard (row & 0xE0) == 0 else {
				throw ZXError.invalidSnapshot(
					reason: "ZXIOBus keyboard row \(index) has invalid bits set: 0x\(String(row, radix: 16))."
				)
			}
		}

		keyboard.restore(rows: snapshot.keyboardRows)
		borderColor = snapshot.borderColor & 0x07
		earInputHigh = snapshot.earInputHigh
		beeperHigh = snapshot.beeperHigh
		micOutputHigh = snapshot.micOutputHigh
		kempstonState = snapshot.kempstonState & 0x1F
		pending128PagingValue = snapshot.pending128PagingValue
		runtimeState.ulaReadCountSincePoll = snapshot.ulaReadCountSincePoll
		if supportsAY {
			if let aySnapshot = snapshot.aySnapshot {
				ay?.restore(snapshot: aySnapshot)
			}
			else {
				ay?.reset()
			}
		}
		else {
			ay = nil
		}
	}
}

extension ZXIOBus: Resettable {
	mutating func reset() {
		keyboard.releaseAllKeys()
		borderColor = 0x00
		earInputHigh = true
		beeperHigh = false
		micOutputHigh = false
		kempstonState = 0x00
		pending128PagingValue = nil
		runtimeState.ulaReadCountSincePoll = 0
		if supportsAY {
			ay?.reset()
		}
		else {
			ay = nil
		}
	}
}
