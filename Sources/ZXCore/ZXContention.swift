//
//  ZXContention.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

// The frame timing of each model: when the interrupt fires and when the ULA
// fights the CPU for memory. Figures from the Fuse emulator and the World of
// Spectrum FAQ.
//
public extension Model {
/// T-states per scanline, border included.
///
	@inlinable
	var cyclesPerLine: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				224
			case .spectrum128k:
				228
		}
	}

/// How long the ULA holds the INT line at the start of each frame. An
/// instruction must end within it, with interrupts enabled, for the CPU to
/// see the interrupt.
///
	@inlinable
	var interruptLength: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				32
			case .spectrum128k:
				36
		}
	}

/// The T-state at which the ULA fetches the first byte of the screen, a
/// bitmap byte; it then fetches an attribute byte, and the next pair,
/// every 8 T-states across the line. What it fetches is what a read of a
/// port nothing answers sees: the floating bus.
///
	@inlinable
	var firstScreenFetchCycle: Int {
		firstContendedCycle &+ 3
	}

/// The first T-state of the frame at which the ULA delays the CPU: just
/// before it starts fetching the first line of the screen.
///
	@inlinable
	var firstContendedCycle: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				14_335
			case .spectrum128k:
				14_361
		}
	}
}

/// When the ULA makes the CPU wait.
///
/// While the ULA draws the 192 lines of the screen, it reads the screen
/// memory for the first 128 T-states of each line. A CPU access to memory the
/// ULA shares (`4000`–`7FFF`, and on the 128K the odd RAM banks) during those
/// T-states is held until the ULA's next free slot. The delay depends only on
/// where the access falls in the ULA's 8 T-state cycle:
///
/// | T-state in the cycle | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
/// |----------------------|---|---|---|---|---|---|---|---|
/// | Delay                | 6 | 5 | 4 | 3 | 2 | 1 | 0 | 0 |
///
/// It is worked out from the frame T-state each time, rather than looked up
/// in a table, because a table for a whole frame is 70 KB, too much for a
/// microcontroller's RAM.
///
public struct ZXContention: Sendable {
/// The frame T-state of the first contended access.
///
	@usableFromInline
	let firstCycle: Int

/// The T-states in one scanline.
///
	@usableFromInline
	let cyclesPerLine: Int

/// From the first contended T-state to the end of the screen's last line.
///
	@usableFromInline
	let contendedSpan: Int

/// 2²⁴ over ``cyclesPerLine``, rounded up: multiplying by it and shifting
/// right 24 bits divides by the line length exactly within
/// ``contendedSpan``, without a division, which some processors have no
/// instruction for.
///
	@usableFromInline
	let lineReciprocal: UInt32

/// T-states of each line in which the ULA reads screen memory.
///
	@usableFromInline
	static let contendedCyclesPerLine = 128

/// Initialize a new contention model.
///
/// - Parameters:
///   - model: The Spectrum whose timings to use.
///
	public init(model: Model) {
		firstCycle = model.firstContendedCycle
		cyclesPerLine = model.cyclesPerLine
		contendedSpan = 192 * model.cyclesPerLine
		lineReciprocal = UInt32(((1 << 24) + model.cyclesPerLine - 1) / model.cyclesPerLine)
	}

/// The delay for a contended access starting at frame T-state `cycle`.
///
/// - Parameters:
///   - cycle: The frame T-state.
///
/// - Returns: The extra T-states, 0 to 6.
///
	@inlinable
	public func delay(at cycle: Int) -> Int {
		let sinceFirst = cycle &- firstCycle
		guard sinceFirst >= 0 && sinceFirst < contendedSpan else {
			return 0
		}
		// In 32 bits unsigned: the product needs all of them.
		//
		let line = Int((UInt32(truncatingIfNeeded: sinceFirst) &* lineReciprocal) >> 24)
		let inLine = sinceFirst &- line &* cyclesPerLine
		guard inLine < Self.contendedCyclesPerLine else {
			return 0
		}
		let phase = inLine & 7
		return phase < 6 ? 6 - phase : 0
	}

/// The extra T-states in an I/O cycle starting at `cycle`.
///
/// An I/O cycle is 4 T-states. The ULA can delay it at two points: when
/// the port's high byte, on the address bus from the start, looks like a
/// contended memory address, and when the port is the ULA's own (A0 low),
/// whose read or write needs the ULA itself. The four combinations, in the
/// usual notation (C:n is n T-states after a possible delay, N:n is n
/// T-states without one):
///
/// | High byte contended | ULA port | Pattern           |
/// |---------------------|----------|-------------------|
/// | no                  | no       | N:4               |
/// | no                  | yes      | N:1, C:3          |
/// | yes                 | yes      | C:1, C:3          |
/// | yes                 | no       | C:1, C:1, C:1, C:1 |
///
/// - Parameters:
///   - port: The full 16-bit port address.
///   - cycle: The frame T-state the I/O cycle starts on.
///   - highByteContended: Whether the port's high byte is a contended address.
///
/// - Returns: The extra T-states in the whole cycle.
///
	@inlinable
	public func ioWaitStates(port: UInt16, at cycle: Int, highByteContended: Bool) -> Int {
		let isULAPort = port & 0x0001 == 0
		var time = cycle
		switch (highByteContended, isULAPort) {
			case (false, false):
				return 0
			case (false, true):
				time &+= 1
				time &+= delay(at: time) &+ 3
			case (true, true):
				time &+= delay(at: time) &+ 1
				time &+= delay(at: time) &+ 3
			case (true, false):
				for _ in 0..<4 {
					time &+= delay(at: time) &+ 1
				}
		}
		return time &- cycle &- 4
	}
}
