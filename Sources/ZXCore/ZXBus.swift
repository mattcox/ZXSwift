//
//  ZXBus.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import UPD765
import Z80Core

/// Everything the Spectrum's Z80 is wired to: memory, the ULA's port
/// (keyboard, border, speaker, tape), the Kempston joystick, on the 128K
/// and later the paging ports and the AY chip, and on the +3 the disk
/// controller.
///
/// Times are frame T-states, as the CPU counts them: the machine starts the
/// CPU's count again at every frame.
///
public struct ZXBus: Z80Bus, Sendable {
/// The ROM, the RAM and the paging.
///
	public var memory: ZXMemory

/// When the ULA delays the CPU's accesses.
///
	public let contention: ZXContention

/// The keyboard: eight half-rows of five keys, selected by the high byte
/// of the ULA port's address.
///
	public var keyboard = KeyMatrix(rowCount: 8, columnCount: 5)

/// What a Kempston interface reads on port `1F`: one bit per direction
/// and fire, set while held.
///
	public var kempston = ZXJoystickState()

/// The keys the Sinclair and Cursor joysticks hold, apart from the
/// keyboard's, so each can let go of a key without releasing it for the
/// other. The ULA reads a key as held if either holds it.
///
	public private(set) var joystickKeys = KeyMatrix(rowCount: 8, columnCount: 5)

/// What each joystick that presses keys holds: Sinclair 1, Sinclair 2 and
/// Cursor, in that order.
///
	public private(set) var keyJoysticks: [ZXJoystickState] = [[], [], []]

/// Whether the screen shows snow, as a real 48K, 128K or +2 does when code
/// runs with `I` in the memory the ULA shares. On by default; it never
/// helps a program run, so a host may turn it off for a cleaner picture.
///
	public var showsSnow = true

/// While an input recording plays back, what this frame's port reads
/// return, in order, in place of what the hardware would; otherwise `nil`.
///
	public private(set) var recordedInput: [UInt8]?

/// How many port reads have taken from ``recordedInput``. More than it
/// holds means the machine strayed from the recording.
///
	public private(set) var recordedInputRead = 0

/// The border colour, 0–7.
///
	public package(set) var borderColor: UInt8 = 0

/// Bit 3 of the ULA port, which drives the tape output.
///
	public package(set) var micHigh = false

/// The tape signal, read as bit 6 of the ULA port.
///
	public var earHigh = true

/// Reads of the ULA port since the machine's host last cleared it. A
/// burst of them is how a game's own tape loader shows itself.
///
	public var ulaReadCount = 0

/// The beeper and, on the 128K, the AY chip.
///
	public var sound: ZXSound

/// The row of the picture being drawn, which the bus keeps up to date with
/// every change to the screen, the border, or which screen is shown, as it
/// happens.
///
	public var beam = ZXBeam()

/// The disk controller and its drives, on the +3: drive A, its own
/// single-sided 3-inch drive, and B, an external double-sided drive,
/// unplugged until a disk is put in it.
///
/// The controller's status register is port `2FFD` and its data register
/// `3FFD`, and bit 3 of `1FFD` runs both drives' motors. It runs at 4 MHz.
///
	public var disk: UPD765?

/// Initialize a new bus with the ROM in place and everything else as at
/// power-on.
///
/// - Parameters:
///   - model: The Spectrum the bus belongs to.
///   - rom: The ROM, ``Model/romSize`` bytes.
///
	public init(model: Model, rom: [UInt8]) {
		memory = ZXMemory(model: model, rom: rom)
		contention = ZXContention(model: model)
		sound = ZXSound(model: model)
		if model.hasDiskDrive {
			disk = UPD765(
				drives: [
					FloppyDrive(isConnected: true, sideCount: 1, lastCylinder: 42),
					FloppyDrive(isConnected: false, sideCount: 2, lastCylinder: 82),
				],
				cpuClockHz: model.cpuClockHz
			)
		}
	}

/// Puts the ports and memory back as at power-on, apart from the ROM.
///
	public mutating func reset() {
		memory.reset()
		keyboard.releaseAllKeys()
		kempston = []
		keyJoysticks = [[], [], []]
		joystickKeys.releaseAllKeys()
		recordedInput = nil
		recordedInputRead = 0
		borderColor = 0
		micHigh = false
		earHigh = true
		ulaReadCount = 0
		sound.reset()
		beam = ZXBeam()
		disk?.reset()
	}

/// Sets what a joystick holds.
///
/// - Parameters:
///   - state: The directions and fire button held.
///   - joystick: The joystick.
///
	public mutating func setJoystick(_ state: ZXJoystickState, on joystick: ZXJoystick) {
		let state = ZXJoystickState(rawValue: state.rawValue & 0x1F)
		switch joystick {
			case .kempston:
				kempston = state
				return
			case .sinclair1:
				keyJoysticks[0] = state
			case .sinclair2:
				keyJoysticks[1] = state
			case .cursor:
				keyJoysticks[2] = state
		}

		// Every key joystick's keys, held at once.
		//
		var rows = [UInt8](repeating: joystickKeys.columnMask, count: joystickKeys.rowCount)
		for (held, joystick) in zip(keyJoysticks, [ZXJoystick.sinclair1, .sinclair2, .cursor]) {
			for key in joystick.keys(for: held) {
				let (row, bit) = key.matrixAddress
				rows[row] &= ~(1 << bit)
			}
		}
		joystickKeys.restore(rows: rows)
	}

	@inline(__always)
	public mutating func read(_ address: UInt16, at cycle: Int) -> UInt8 {
		memory.read(address)
	}

	@inline(__always)
	public mutating func write(_ address: UInt16, _ value: UInt8, at cycle: Int) {
		memory.write(address, value)

		// Only a write to one of the open row's 64 bytes can reach the beam.
		// The screen is always in contended memory, which the CPU has just
		// asked about, so most writes are ruled out by that first.
		//
		if memory.isContended(address) && beam.holds(offset: Int(address & 0x3FFF)) {
			writeToBeam(address, value, at: cycle)
		}
	}

// Passes a write to the open row's bytes to the beam, if it is to the
// screen bank. Kept out of line, so the test every write makes stays small.
//
// - Parameters:
//   - address: The CPU address written.
//   - value: The byte written.
//   - cycle: The frame T-state of the write cycle, after any delay. The
//     byte lands 3 T-states in.
//
	@inline(never)
	private mutating func writeToBeam(_ address: UInt16, _ value: UInt8, at cycle: Int) {
		if memory.pages.mappedPages[Int(address >> 14)] == memory.screenPage {
			beam.write(value, atOffset: Int(address & 0x3FFF), at: cycle &+ 3)
		}
	}

/// Makes port reads return recorded bytes, for a frame of an input
/// recording, or the hardware again for `nil`.
///
/// - Parameters:
///   - input: What the frame's port reads return, in order.
///
	public mutating func playRecordedInput(_ input: [UInt8]?) {
		recordedInput = input
		recordedInputRead = 0
	}

/// A refresh of memory in an M1 cycle, which can snow the screen.
/// ``ZXMachine`` works these out and passes them on while `I` is where
/// they can.
///
/// - Parameters:
///   - address: The refresh address, `IR`, with `R` as it was before the
///     fetch counted.
///   - cycle: The frame T-state the refresh starts on.
///
	public mutating func refresh(_ address: UInt16, at cycle: Int) {
		// Only the ULA reacts, on the 16K, 48K, 128K and +2, where the memory
		// it shares is the memory contended without a memory request. The
		// gate array of the +2A and +3 contends none.
		//
		if memory.isContendedWithoutMemoryRequest(address) && showsSnow {
			snow(address, at: cycle)
		}
	}

// Passes a refresh of the memory the ULA shares to the beam, which may
// show it as snow.
//
// The snow comes from the bank the ULA is showing, except on the 128K and
// +2 with `I` in bank 1 or 3: then it comes from bank 1 while bank 5 is
// shown, and bank 3 while bank 7 is, as Weiv found on real machines.
//
// - Parameters:
//   - address: The refresh address, `IR`, with `R` as it was before the
//     fetch counted.
//   - cycle: The frame T-state the refresh starts on.
//
	private mutating func snow(_ address: UInt16, at cycle: Int) {
		let screenPage = memory.screenPage
		var page = screenPage
		if memory.model.paging == .spectrum128 {
			let refreshPage = memory.pages.mappedPages[Int(address >> 14)]
			if refreshPage == 1 || refreshPage == 3 {
				page = screenPage == 5 ? 1 : 3
			}
		}
		let counted = UInt8(truncatingIfNeeded: address) &+ 1
		memory.pages.withBytes(ofPage: page) { screen in
			beam.refresh(counted, at: cycle, screen: screen)
		}
	}

	@inline(__always)
	public mutating func memoryWaitStates(_ address: UInt16, at cycle: Int) -> Int {
		memory.isContended(address) ? contention.delay(at: cycle) : 0
	}

	@inline(__always)
	public mutating func internalWaitStates(_ count: Int, at address: UInt16, from cycle: Int) -> Int {
		guard memory.isContendedWithoutMemoryRequest(address) else {
			return 0
		}
		var waitStates = 0
		var cycle = cycle
		for _ in 0..<count {
			let delay = contention.delay(at: cycle)
			waitStates &+= delay
			cycle &+= delay &+ 1
		}
		return waitStates
	}

	@inline(__always)
	public mutating func ioWaitStates(_ port: UInt16, at cycle: Int) -> Int {
		contention.ioWaitStates(port: port, at: cycle, highByteContended: memory.isContendedWithoutMemoryRequest(port))
	}

/// Each device answers the port addresses it decodes. A port nothing
/// answers reads the floating bus: the byte the ULA is fetching from the
/// screen at that moment, or `FF` when it isn't fetching. On the +2A and
/// +3 it reads `FF`, as in Fuse.
///
/// On the 128K and +2, a read of a port that decodes as `7FFD` also writes
/// the byte read to the paging register, as on the real machine.
///
/// - Parameters:
///   - port: The full 16-bit port address.
///   - cycle: The frame T-state the I/O cycle starts on.
///
/// - Returns: The byte read.
///
	public mutating func input(_ port: UInt16, at cycle: Int) -> UInt8 {
		if let recordedInput {
			// A recording's byte, with none of the hardware's side effects,
			// as in Fuse. FF once the recording has none left.
			//
			let index = recordedInputRead
			recordedInputRead &+= 1
			return index < recordedInput.count ? recordedInput[index] : 0xFF
		}

		let value: UInt8
		if port & 0x0001 == 0 {
			// The ULA: keys in bits 0–4 (clear when held), the tape in bit 6.
			//
			ulaReadCount &+= 1
			let rows = UInt8(truncatingIfNeeded: port >> 8)
			let keys = keyboard.read(selectingRows: rows) & joystickKeys.read(selectingRows: rows)
			value = 0xA0 | (earHigh ? 0x40 : 0) | keys
		}
		else if port & 0x00FF == 0x001F {
			value = kempston.rawValue
		}
		else if port & 0xC002 == 0xC000 && sound.hasAY {
			// FFFD: the AY's selected register (128K and later).
			//
			value = sound.chip.readSelectedRegister()
		}
		else if port & 0xC002 == 0x8000 && memory.model.paging == .plus3 && sound.hasAY {
			// BFFD reads it too on the +2A and +3.
			//
			value = sound.chip.readSelectedRegister()
		}
		else if port & 0xE002 == 0x2000 && disk != nil {
			// The disk controller on the +3: its status register at 2FFD, and
			// its data register at 3FFD.
			//
			value = port & 0x1000 == 0 ? disk!.readStatus(at: cycle) : disk!.readData(at: cycle)
		}
		else {
			// The bus is sampled 3 T-states into the I/O cycle, after any
			// delay.
			//
			value = floatingBus(at: cycle &+ ioWaitStates(port, at: cycle) &+ 3)
		}
		if port & 0x8002 == 0 && memory.model.paging == .spectrum128 {
			writePagingRegister(value, at: ioWriteCycle(port, at: cycle))
		}
		return value
	}

// What the data bus holds at a frame T-state when nothing drives it: the
// screen byte the ULA is fetching, or FF. In each 8 T-states of a screen
// line the ULA fetches a bitmap byte, its attribute, the next bitmap byte
// and its attribute, then rests for 4.
//
// - Parameters:
//   - cycle: The frame T-state.
//
// - Returns: The byte.
//
	@inline(__always)
	private func floatingBus(at cycle: Int) -> UInt8 {
		let model = memory.model
		guard !model.hasGateArray else {
			return 0xFF
		}
		let sinceFirst = cycle &- model.firstScreenFetchCycle
		guard sinceFirst >= 0 else {
			return 0xFF
		}
		let line = sinceFirst / model.cyclesPerLine
		let inLine = sinceFirst &- line &* model.cyclesPerLine
		guard line < ZXScreen.activeHeight && inLine < ZXContention.contendedCyclesPerLine else {
			return 0xFF
		}
		let column = (inLine >> 3) << 1 | (inLine >> 1) & 1
		let offset: Int
		switch inLine & 7 {
			case 0, 2:
				offset = ZXScreen.bitmapOffset(ofLine: line) &+ column
			case 1, 3:
				offset = ZXScreen.attributeOffset(ofLine: line) &+ column
			default:
				return 0xFF
		}
		return memory.pages.read(page: memory.screenPage, offset: offset)
	}

// The frame T-state at which an I/O cycle's write takes effect: 1 T-state
// in, after any delay at its start.
//
// - Parameters:
//   - port: The full 16-bit port address.
//   - cycle: The frame T-state the I/O cycle starts on.
//
// - Returns: The frame T-state.
//
	@inline(__always)
	private func ioWriteCycle(_ port: UInt16, at cycle: Int) -> Int {
		let delay = memory.isContendedWithoutMemoryRequest(port) ? contention.delay(at: cycle) : 0
		return cycle &+ delay &+ 1
	}

// Writes the 128K's paging register, and if that changes which screen the
// ULA shows, has the beam take the rest of its row from the new one.
//
// - Parameters:
//   - value: The value written to port `7FFD`.
//   - cycle: The frame T-state the write takes effect.
//
	private mutating func writePagingRegister(_ value: UInt8, at cycle: Int) {
		let screenPage = memory.screenPage
		memory.writePagingRegister(value)
		if memory.screenPage != screenPage {
			let page = memory.screenPage
			memory.pages.withBytes(ofPage: page) { screen in
				beam.switchScreen(to: screen, at: cycle)
			}
		}
	}

	public mutating func output(_ port: UInt16, _ value: UInt8, at cycle: Int) {
		if port & 0x0001 == 0 {
			borderColor = value & 0x07
			beam.setBorder(borderColor, at: ioWriteCycle(port, at: cycle))
			micHigh = value & 0x08 != 0
			sound.setBeeper(value & 0x10 != 0, at: cycle)
		}
		switch memory.model.paging {
			case .none:
				return
			case .spectrum128:
				if port & 0x8002 == 0 {
					// 7FFD: decoded from A15 and A1 low.
					//
					writePagingRegister(value, at: ioWriteCycle(port, at: cycle))
				}
			case .plus3:
				outputPlus3(port, value, at: cycle)
		}
		switch port & 0xC002 {
			case 0xC000:
				// FFFD: selects an AY register.
				//
				if sound.hasAY {
					sound.chip.selectRegister(value)
				}
			case 0x8000:
				// BFFD: writes it.
				//
				sound.writeAYRegister(value, at: cycle)
			default:
				break
		}
	}

// Writes to the +2A and +3's own ports: the paging at 7FFD and 1FFD, which
// also runs the disk motor, and the disk controller's data register at
// 3FFD. Kept out of output(), as changing the disk controller through its
// optional sets aside room for a copy of it, which output() would otherwise
// set aside on every OUT on every model.
//
// - Parameters:
//   - port: The port's address.
//   - value: The value written.
//   - cycle: The frame T-state of the write.
//
	@inline(never)
	private mutating func outputPlus3(_ port: UInt16, _ value: UInt8, at cycle: Int) {
		if port & 0xC002 == 0x4000 {
			// 7FFD: decoded from A15 low, A14 high and A1 low.
			//
			writePagingRegister(value, at: ioWriteCycle(port, at: cycle))
		}
		else if port & 0xF002 == 0x1000 {
			// 1FFD: decoded from A15 to A12 as 0001, and A1 low.
			//
			memory.writePlus3PagingRegister(value)
			disk?.setMotor(memory.plus3PagingRegister & 0x08 != 0, at: cycle)
		}
		else if port & 0xF002 == 0x3000 {
			// 3FFD: the disk controller's data register, on the +3.
			//
			disk?.writeData(value, at: cycle)
		}
	}
}
