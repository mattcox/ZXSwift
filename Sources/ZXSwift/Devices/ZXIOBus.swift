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

public enum ZXKey: CaseIterable, Hashable, Sendable, Codable {
	case capsShift
	case z
	case x
	case c
	case v

	case a
	case s
	case d
	case f
	case g

	case q
	case w
	case e
	case r
	case t

	case num1
	case num2
	case num3
	case num4
	case num5

	case num0
	case num9
	case num8
	case num7
	case num6

	case p
	case o
	case i
	case u
	case y

	case enter
	case l
	case k
	case j
	case h

	case space
	case symbolShift
	case m
	case n
	case b

	fileprivate var matrixAddress: (row: Int, bit: UInt8) {
		switch self {
			case .capsShift: return (0, 0)
			case .z: return (0, 1)
			case .x: return (0, 2)
			case .c: return (0, 3)
			case .v: return (0, 4)

			case .a: return (1, 0)
			case .s: return (1, 1)
			case .d: return (1, 2)
			case .f: return (1, 3)
			case .g: return (1, 4)

			case .q: return (2, 0)
			case .w: return (2, 1)
			case .e: return (2, 2)
			case .r: return (2, 3)
			case .t: return (2, 4)

			case .num1: return (3, 0)
			case .num2: return (3, 1)
			case .num3: return (3, 2)
			case .num4: return (3, 3)
			case .num5: return (3, 4)

			case .num0: return (4, 0)
			case .num9: return (4, 1)
			case .num8: return (4, 2)
			case .num7: return (4, 3)
			case .num6: return (4, 4)

			case .p: return (5, 0)
			case .o: return (5, 1)
			case .i: return (5, 2)
			case .u: return (5, 3)
			case .y: return (5, 4)

			case .enter: return (6, 0)
			case .l: return (6, 1)
			case .k: return (6, 2)
			case .j: return (6, 3)
			case .h: return (6, 4)

			case .space: return (7, 0)
			case .symbolShift: return (7, 1)
			case .m: return (7, 2)
			case .n: return (7, 3)
			case .b: return (7, 4)
		}
	}
}

public extension ZXKey {
	init?(argument: String) {
		switch argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "caps", "capsshift", "caps-shift", "shift":
				self = .capsShift
			case "sym", "symbol", "symbolshift", "symbol-shift":
				self = .symbolShift
			case "enter", "return":
				self = .enter
			case "space", "spacebar":
				self = .space
			case "a": self = .a
			case "b": self = .b
			case "c": self = .c
			case "d": self = .d
			case "e": self = .e
			case "f": self = .f
			case "g": self = .g
			case "h": self = .h
			case "i": self = .i
			case "j": self = .j
			case "k": self = .k
			case "l": self = .l
			case "m": self = .m
			case "n": self = .n
			case "o": self = .o
			case "p": self = .p
			case "q": self = .q
			case "r": self = .r
			case "s": self = .s
			case "t": self = .t
			case "u": self = .u
			case "v": self = .v
			case "w": self = .w
			case "x": self = .x
			case "y": self = .y
			case "z": self = .z
			case "0": self = .num0
			case "1": self = .num1
			case "2": self = .num2
			case "3": self = .num3
			case "4": self = .num4
			case "5": self = .num5
			case "6": self = .num6
			case "7": self = .num7
			case "8": self = .num8
			case "9": self = .num9
			default:
				return nil
		}
	}
}

public struct ZXKempstonJoystickState: OptionSet, Sendable, Codable {
	public let rawValue: UInt8

	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

	public static let right = ZXKempstonJoystickState(rawValue: 1 << 0)
	public static let left = ZXKempstonJoystickState(rawValue: 1 << 1)
	public static let down = ZXKempstonJoystickState(rawValue: 1 << 2)
	public static let up = ZXKempstonJoystickState(rawValue: 1 << 3)
	public static let fire = ZXKempstonJoystickState(rawValue: 1 << 4)
}

struct ZXIOBus: Z80CompatibleIOBus {
	typealias Address = UInt16
	typealias Value = UInt8

	private final class RuntimeState {
		var ulaReadCountSincePoll: UInt16 = 0
	}

	private let supportsAY: Bool
	private var keyboardRows: [UInt8]
	private var keyboardLookupByHighAddress: [UInt8]
	private(set) var borderColor: UInt8
	private var earInputHigh: Bool
	private(set) var beeperHigh: Bool
	private(set) var micOutputHigh: Bool
	private var kempstonState: UInt8
	private var pending128PagingValue: UInt8?
	private var ay: ZXAY38912?
	private var runtimeState: RuntimeState
	var contentionTraceSink: ZXInstructionContentionTracer?

	init(supportsAY: Bool = false) {
		self.supportsAY = supportsAY
		self.keyboardRows = Array(repeating: 0x1F, count: 8)
		self.keyboardLookupByHighAddress = Array(repeating: 0x1F, count: 256)
		self.borderColor = 0x00
		self.earInputHigh = true
		self.beeperHigh = false
		self.micOutputHigh = false
		self.kempstonState = 0x00
		self.pending128PagingValue = nil
		self.ay = supportsAY ? ZXAY38912() : nil
		self.runtimeState = RuntimeState()
		self.contentionTraceSink = nil
		rebuildKeyboardLookup()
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

		let selectedRowsMask = Int((address >> 8) & 0x00FF)
		let keyboardBits = keyboardLookupByHighAddress[selectedRowsMask]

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
		let mask = UInt8(1 << bit)
		if pressed {
			keyboardRows[row] &= ~mask
		}
		else {
			keyboardRows[row] |= mask
		}
		rebuildKeyboardLookup()
	}

	mutating func clearAllKeys() {
		keyboardRows = Array(repeating: 0x1F, count: 8)
		rebuildKeyboardLookup()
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
		ay?.advance(cpuCycles: cycles)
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

	private mutating func rebuildKeyboardLookup() {
		for high in 0..<256 {
			var keyboardBits: UInt8 = 0x1F
			for row in 0..<8 {
				if (high & (1 << row)) == 0 {
					keyboardBits &= keyboardRows[row]
				}
			}
			keyboardLookupByHighAddress[high] = keyboardBits
		}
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
		let aySnapshot: ZXAY38912.Snapshot?
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(
			supportsAY: supportsAY,
			keyboardRows: keyboardRows,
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

		keyboardRows = snapshot.keyboardRows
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
		rebuildKeyboardLookup()
	}
}

extension ZXIOBus: Resettable {
	mutating func reset() {
		keyboardRows = Array(repeating: 0x1F, count: keyboardRows.count)
		rebuildKeyboardLookup()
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
