//
//  ZXCoreTests.swift
//  ZXCoreTests
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Testing
import Z80Core
import ZXCore

// A ROM of `program` followed by NOPs.
//
// - Parameters:
//   - model: The model, for the ROM's size.
//   - program: The bytes at 0000h.
//
// - Returns: The ROM.
//
private func rom(_ model: Model, _ program: [UInt8] = []) -> [UInt8] {
	var bytes = [UInt8](repeating: 0, count: model.romSize)
	bytes.replaceSubrange(0..<program.count, with: program)
	return bytes
}

@Suite("Memory map")
struct ZXMemoryTests {
	@Test("16K: ROM, 16 KiB of RAM, nothing above")
	func map16K() {
		var memory = ZXMemory(model: .spectrum16K, rom: rom(.spectrum16K, [0x12]))
		memory.write(0x0000, 0xEE)
		memory.write(0x4000, 0xAA)
		memory.write(0x8000, 0xBB)
		#expect(memory.read(0x0000) == 0x12, "ROM ignores writes")
		#expect(memory.read(0x4000) == 0xAA)
		#expect(memory.read(0x8000) == 0xFF, "Nothing answers above 7FFF")
	}

	@Test("48K: RAM from 4000 to FFFF, cleared by reset")
	func map48K() {
		var memory = ZXMemory(model: .spectrum48K, rom: rom(.spectrum48K))
		memory.write(0x4000, 0xAA)
		memory.write(0xFFFF, 0x55)
		#expect(memory.read(0x4000) == 0xAA && memory.read(0xFFFF) == 0x55)
		memory.reset()
		#expect(memory.read(0x4000) == 0x00 && memory.read(0xFFFF) == 0x00)
	}

	@Test("128K: 7FFD pages the ROM and the bank at C000, and can lock")
	func paging128K() {
		var image = [UInt8](repeating: 0x11, count: 16_384) + [UInt8](repeating: 0x22, count: 16_384)
		image[0] = 0x11
		var memory = ZXMemory(model: .spectrum128k, rom: image)
		#expect(memory.read(0x0000) == 0x11)
		memory.writePagingRegister(0x10)
		#expect(memory.read(0x0000) == 0x22 && memory.isBASICROMPaged)

		memory.writePagingRegister(0x03)
		memory.write(0xC000, 0x33)
		memory.writePagingRegister(0x05)
		#expect(memory.read(0xC000) == memory.read(0x4000), "Bank 5 is also at 4000")
		memory.writePagingRegister(0x23) // bank 3, locked
		#expect(memory.read(0xC000) == 0x33)
		memory.writePagingRegister(0x00)
		#expect(memory.read(0xC000) == 0x33, "Locked until reset")
		memory.reset()
		#expect(!memory.isPagingLocked && memory.highBank == 0)
	}

	@Test("128K: odd banks are contended, and bit 3 shows bank 7")
	func contendedBanks() {
		var memory = ZXMemory(model: .spectrum128k, rom: rom(.spectrum128k))
		#expect(memory.isContended(0x4000) && !memory.isContended(0x8000) && !memory.isContended(0xC000))
		memory.writePagingRegister(0x01)
		#expect(memory.isContended(0xC000))
		#expect(memory.screenPage == 5)
		memory.writePagingRegister(0x08)
		#expect(memory.screenPage == 7)
	}

	@Test("+2A and +3: 1FFD picks the ROM's high bit, and 7FFD the low")
	func plus3ROMs() {
		let image = (0..<4).flatMap { [UInt8](repeating: UInt8(0x10 * ($0 + 1)), count: 16_384) }
		var memory = ZXMemory(model: .spectrumPlus3, rom: image)
		#expect(memory.read(0x0000) == 0x10 && memory.selectedROM == 0)
		memory.writePagingRegister(0x10)
		#expect(memory.read(0x0000) == 0x20 && !memory.isBASICROMPaged)
		memory.writePlus3PagingRegister(0x04)
		#expect(memory.read(0x0000) == 0x40 && memory.selectedROM == 3 && memory.isBASICROMPaged)
		memory.writePagingRegister(0x00)
		#expect(memory.read(0x0000) == 0x30)
		memory.write(0x0000, 0xEE)
		#expect(memory.read(0x0000) == 0x30, "ROM ignores writes")
	}

	@Test("+2A and +3: 1FFD's all-RAM layouts, writable everywhere, with banks 4 to 7 contended")
	func plus3AllRAM() {
		var memory = ZXMemory(model: .spectrumPlus2A, rom: rom(.spectrumPlus2A))
		for bank in 0..<8 {
			memory.pages.write(page: bank, offset: 0, UInt8(bank))
		}
		let layouts: [(UInt8, [UInt8])] = [(0x01, [0, 1, 2, 3]), (0x03, [4, 5, 6, 7]), (0x05, [4, 5, 6, 3]), (0x07, [4, 7, 6, 3])]
		for (register, banks) in layouts {
			memory.writePlus3PagingRegister(register)
			#expect(memory.isAllRAM && !memory.isBASICROMPaged)
			#expect((0..<4).map { memory.read(UInt16($0) << 14) } == banks, "1FFD \(register)")
			#expect((0..<4).map { memory.isContended(UInt16($0) << 14) } == banks.map { $0 >= 4 })
			#expect((0..<4).allSatisfy { !memory.isContendedWithoutMemoryRequest(UInt16($0) << 14) })
		}
		memory.write(0x0001, 0xAB)
		#expect(memory.pages.read(page: 4, offset: 1) == 0xAB, "Slot 0 is writable RAM")

		// Back to normal paging: bank 7 at C000 is contended, bank 3 isn't.
		//
		memory.writePlus3PagingRegister(0x00)
		memory.writePagingRegister(0x07)
		#expect(!memory.isAllRAM && memory.isContended(0x4000) && memory.isContended(0xC000) && !memory.isContended(0x8000))
		memory.writePagingRegister(0x03)
		#expect(!memory.isContended(0xC000))

		// Locking 7FFD locks 1FFD too.
		//
		memory.writePagingRegister(0x20)
		memory.writePlus3PagingRegister(0x01)
		#expect(!memory.isAllRAM)
	}
}

@Suite("Contention")
struct ZXContentionTests {
	@Test("Delays follow 6,5,4,3,2,1,0,0 from the first contended T-state, for 128 T-states a line")
	func pattern() {
		let contention = ZXContention(model: .spectrum48K)
		#expect(contention.delay(at: 14_334) == 0)
		#expect((14_335..<14_343).map(contention.delay(at:)) == [6, 5, 4, 3, 2, 1, 0, 0])
		#expect(contention.delay(at: 14_335 + 127) == 0 && contention.delay(at: 14_335 + 128) == 0)
		#expect(contention.delay(at: 14_335 + 120) == 6, "Still in the line's 128 T-states")
		#expect(contention.delay(at: 14_335 + 224) == 6, "The next line starts the same way")
		#expect(contention.delay(at: 14_335 + 192 * 224) == 0, "No contention after the last line")

		let contention128 = ZXContention(model: .spectrum128k)
		#expect(contention128.delay(at: 14_361) == 6 && contention128.delay(at: 14_361 + 228) == 6)
	}

	@Test("+2A and +3: delays follow 1,0,7,6,5,4,3,2, and I/O is never delayed")
	func plus3Pattern() {
		let contention = ZXContention(model: .spectrumPlus3)
		#expect(contention.delay(at: 14_360) == 0)
		#expect((14_361..<14_369).map(contention.delay(at:)) == [1, 0, 7, 6, 5, 4, 3, 2])
		#expect(contention.delay(at: 14_361 + 128) == 0 && contention.delay(at: 14_361 + 228) == 1)
		#expect(contention.ioWaitStates(port: 0x40FE, at: 14_363, highByteContended: true) == 0)
		#expect(contention.ioWaitStates(port: 0x00FE, at: 14_363, highByteContended: false) == 0)
	}

	@Test("Every T-state of a frame matches the pattern worked out by division", arguments: [Model.spectrum48K, .spectrum128k])
	func wholeFrame(model: Model) {
		let contention = ZXContention(model: model)
		let first = model.firstContendedCycle
		let span = 192 * model.cyclesPerLine
		for cycle in 0..<model.cyclesPerFrame {
			let sinceFirst = cycle - first
			let inLine = sinceFirst % model.cyclesPerLine
			let expected = sinceFirst < 0 || sinceFirst >= span || inLine >= 128 ? 0 : max(0, 6 - inLine % 8)
			if contention.delay(at: cycle) != expected {
				Issue.record("T-state \(cycle): \(contention.delay(at: cycle)), not \(expected)")
				return
			}
		}
	}

	@Test("I/O cycles are delayed in the pattern for their port")
	func ioPatterns() {
		let contention = ZXContention(model: .spectrum48K)
		let start = 14_335
		// N:4
		//
		#expect(contention.ioWaitStates(port: 0x00FF, at: start, highByteContended: false) == 0)
		// N:1, C:3 at 14,336: 5
		//
		#expect(contention.ioWaitStates(port: 0x00FE, at: start, highByteContended: false) == 5)
		// C:1 at 14,335 (6), C:3 at 14,342 (0)
		//
		#expect(contention.ioWaitStates(port: 0x40FE, at: start, highByteContended: true) == 6)
		// C:1 x4: 6 → 14,342 (0) → 14,343 (6) → 14,350 (0): 12
		//
		#expect(contention.ioWaitStates(port: 0x40FF, at: start, highByteContended: true) == 12)
	}
}

@Suite("Ports")
struct ZXBusTests {
	@Test("The ULA port reads the selected keyboard half-rows and the tape")
	func keyboard() {
		var bus = ZXBus(model: .spectrum48K, rom: rom(.spectrum48K))
		let (row, column) = ZXKey.a.matrixAddress
		bus.keyboard.setKey(row: row, column: Int(column), pressed: true)
		#expect(bus.input(0xFDFE, at: 0) == 0xFE, "A held, tape high")
		#expect(bus.input(0xFEFE, at: 0) == 0xFF, "A's row not selected")
		bus.earHigh = false
		#expect(bus.input(0xFDFE, at: 0) == 0xBE)
		#expect(bus.ulaReadCount == 3)
	}

	@Test("The ULA port sets the border, MIC and speaker")
	func ulaWrite() {
		var bus = ZXBus(model: .spectrum48K, rom: rom(.spectrum48K))
		bus.output(0x00FE, 0x1D, at: 0)
		#expect(bus.borderColor == 5 && bus.micHigh && bus.sound.beeperHigh)
	}

	@Test("Kempston on 1F; nothing else answers")
	func kempston() {
		var bus = ZXBus(model: .spectrum48K, rom: rom(.spectrum48K))
		bus.kempston = [.left, .fire]
		#expect(bus.input(0x001F, at: 0) == 0x12)
		#expect(bus.input(0x00FF, at: 0) == 0xFF, "The floating bus, in the top border")
	}

	@Test("Sinclair and Cursor joysticks press their keys, as Fuse maps them")
	func keyJoysticks() {
		var bus = ZXBus(model: .spectrum48K, rom: rom(.spectrum48K))

		// The half-rows 6 to 0 (EFFE) and 1 to 5 (F7FE), keys in bits 0 to 4,
		// clear when held. 0 is bit 0 of EFFE and 6 bit 4; 1 is bit 0 of F7FE.
		//
		bus.setJoystick([.left, .fire], on: .sinclair1)
		#expect(bus.input(0xEFFE, at: 0) & 0x1F == 0b01110, "6 and 0")
		bus.setJoystick([.up, .right], on: .sinclair2)
		#expect(bus.input(0xF7FE, at: 0) & 0x1F == 0b10101, "4 and 2")
		bus.setJoystick([.down, .left], on: .cursor)
		#expect(bus.input(0xF7FE, at: 0) & 0x1F == 0b00101, "and 5, with Sinclair 2's")
		#expect(bus.input(0xEFFE, at: 0) & 0x1F == 0b01110, "6 and 0: Cursor's 6 is Sinclair 1's too")

		// A key the keyboard holds stays held when a joystick lets go of it.
		//
		let (row, bit) = ZXKey.num0.matrixAddress
		bus.keyboard.setKey(row: row, column: Int(bit), pressed: true)
		bus.setJoystick([], on: .sinclair1)
		bus.setJoystick([], on: .cursor)
		#expect(bus.input(0xEFFE, at: 0) & 0x1F == 0b11110)
		#expect(bus.input(0x001F, at: 0) == 0x00, "The Kempston is untouched")

		bus.reset()
		#expect(bus.input(0xF7FE, at: 0) & 0x1F == 0x1F)
	}

	@Test("The AY answers FFFD and BFFD on the 128K only")
	func ay() {
		var bus128 = ZXBus(model: .spectrum128k, rom: rom(.spectrum128k))
		bus128.output(0xFFFD, 0x08, at: 0)
		bus128.output(0xBFFD, 0x0F, at: 0)
		#expect(bus128.input(0xFFFD, at: 0) == 0x0F)

		var bus48 = ZXBus(model: .spectrum48K, rom: rom(.spectrum48K))
		bus48.output(0xFFFD, 0x08, at: 0)
		bus48.output(0xBFFD, 0x0F, at: 0)
		#expect(bus48.input(0xFFFD, at: 0) == 0xFF)
	}

	@Test("A port nothing answers reads the screen byte the ULA is fetching, or FF", arguments: [Model.spectrum48K, .spectrum128k])
	func floatingBus(model: Model) {
		var bus = ZXBus(model: model, rom: rom(model))
		let screen = model == .spectrum128k ? 0xC000 : 0x4000
		if model == .spectrum128k {
			// The shadow screen, bank 7, paged in at C000 and shown.
			//
			bus.output(0x7FFD, 0x0F, at: 0)
		}
		for (offset, value) in [(0x0000, 0x11), (0x1800, 0x22), (0x0001, 0x33), (0x1801, 0x44), (0x0100, 0x55), (0x17FF, 0x66), (0x1AFF, 0x77)] {
			bus.memory.write(UInt16(screen + offset), UInt8(value))
		}

		// Port 00FF isn't contended, so the bus is sampled 3 T-states into
		// the cycle.
		//
		let first = model.firstScreenFetchCycle - 3
		let line = model.cyclesPerLine
		let read = { (cycle: Int) in bus.input(0x00FF, at: cycle) }
		#expect(read(first - 1) == 0xFF, "Before the screen")
		#expect([read(first), read(first + 1), read(first + 2), read(first + 3)] == [0x11, 0x22, 0x33, 0x44])
		#expect((4..<8).allSatisfy { read(first + $0) == 0xFF }, "The ULA rests for 4 T-states")
		#expect(read(first + line) == 0x55, "Line 1 is 256 bytes on")
		#expect(read(first + 191 * line + 122) == 0x66 && read(first + 191 * line + 123) == 0x77, "The last pair")
		#expect(read(first + 191 * line + 128) == 0xFF, "The right border")
		#expect(read(first + 192 * line) == 0xFF, "The bottom border")
	}

	@Test("+2A and +3: ports decode 7FFD and 1FFD, a port nothing answers reads FF, and BFFD reads the AY")
	func plus3Ports() {
		var bus = ZXBus(model: .spectrumPlus2A, rom: rom(.spectrumPlus2A))
		bus.memory.write(0x4000, 0x11)
		#expect(bus.input(0x00FF, at: Model.spectrumPlus2A.firstScreenFetchCycle) == 0xFF)

		// 3FFD isn't 7FFD on the +2A: A14 must be high.
		//
		bus.output(0x3FFD, 0x07, at: 0)
		#expect(bus.memory.highBank == 0)
		bus.output(0x7FFD, 0x07, at: 0)
		#expect(bus.memory.highBank == 7)
		bus.output(0x1FFD, 0x04, at: 0)
		#expect(bus.memory.plus3PagingRegister == 0x04 && bus.memory.selectedROM == 2)

		// Reading 7FFD doesn't page, as it does on the 128K.
		//
		_ = bus.input(0x7FFD, at: 0)
		#expect(bus.memory.highBank == 7)

		bus.output(0xFFFD, 0x07, at: 0)
		bus.output(0xBFFD, 0x3C, at: 0)
		#expect(bus.input(0xFFFD, at: 0) == 0x3C && bus.input(0xBFFD, at: 0) == 0x3C)
		#expect(bus.ioWaitStates(0x40FE, at: 14_363) == 0 && bus.internalWaitStates(2, at: 0x4000, from: 14_363) == 0)
	}

	@Test("On the 128K, reading a port that decodes as 7FFD pages with the byte read")
	func readingPagingPortWrites() {
		var bus128 = ZXBus(model: .spectrum128k, rom: rom(.spectrum128k))
		#expect(bus128.input(0x7FFD, at: 0) == 0xFF)
		#expect(bus128.memory.pagingRegister == 0xFF && bus128.memory.isPagingLocked)

		var bus48 = ZXBus(model: .spectrum48K, rom: rom(.spectrum48K))
		_ = bus48.input(0x7FFD, at: 0)
		#expect(bus48.memory.pagingRegister == 0x00)
	}

	@Test("Paging takes effect on the 7FFD write itself")
	func pagingIsImmediate() {
		var bus = ZXBus(model: .spectrum128k, rom: rom(.spectrum128k))
		bus.output(0x7FFD, 0x01, at: 0)
		#expect(bus.memory.highBank == 1)
		#expect(bus.memoryWaitStates(0xC000, at: 14_361) == 6)
	}
}

@Suite("Machine")
struct ZXMachineTests {
	@Test("INT is held for the first 32 T-states of the frame, and only then")
	func interruptWindow() {
		// Ten NOPs (40 T-states), then EI; HALT. The IM 1 handler at 38h is
		// EI; RET.
		//
		var image = rom(.spectrum48K, [UInt8](repeating: 0x00, count: 10) + [0xFB, 0x76])
		image[0x38] = 0xFB
		image[0x39] = 0xC9
		var machine = ZXMachine(model: .spectrum48K, rom: image)
		machine.cpu.interruptMode = 1
		machine.cpu.sp = 0x8000

		// The power-on frame's INT has gone by the time EI runs, so it is missed.
		//
		_ = machine.run(for: 100)
		#expect(machine.cpu.isHalted && !machine.cpu.interruptLine)

		// The next frame's is taken, returning past the HALT.
		//
		#expect(machine.run(for: Model.spectrum48K.cyclesPerFrame).endedFrame)
		#expect(machine.frameCount == 1)
		_ = machine.run(for: 100)
		#expect(!machine.cpu.isHalted && machine.cpu.sp == 0x8000)
		#expect(machine.bus.memory.read(0x7FFE) == 0x0C, "The return address pushed was after the HALT")
	}

	@Test("A stopped tape's time stays put from frame to frame, so it can't run out of range on a long run")
	func stoppedTapeTimeStaysPut() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		for _ in 0..<3 {
			let result = machine.run(for: Model.spectrum48K.cyclesPerFrame)
			#expect(result.endedFrame)
		}
		#expect(machine.frameCount == 3 && machine.tapeCycle == 0)

		// A playing tape's time moves back with each frame, as the frame's
		// T-states start again.
		//
		// 400 bytes of short pulses last longer than a frame.
		//
		let timings = ZXTapeDataTimings(
			pilotPulseCycles: 100,
			pilotPulseCount: 4,
			syncFirstPulseCycles: 10,
			syncSecondPulseCycles: 20,
			zeroBitPulseCycles: 30,
			oneBitPulseCycles: 60,
			usedBitsInLastByte: 8
		)
		machine.loadTapeBlock(ZXTapeSignal(body: .data(bytes: Array(repeating: 0, count: 400), timings: timings), pauseCycles: 0))
		_ = machine.run(for: 1_000)
		machine.startTape()
		let started = machine.tapeCycle
		while !machine.run(for: Model.spectrum48K.cyclesPerFrame).endedFrame {
		}
		#expect(machine.isTapePlaying && machine.tapeCycle < started)
	}

	@Test("Each row is drawn from the screen and border as the beam crosses it")
	func rows() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		machine.bus.memory.write(0x4000, 0xAB) // the top-left 8 pixels
		machine.bus.memory.write(0x5800, 0x47) // bright white on black
		machine.bus.output(0x00FE, 0x02, at: 0)

		// The beam reaches row 101 at T-state 29,776, and row 102 has been
		// captured 64 T-states before it reaches it at 30,000.
		//
		_ = machine.run(for: 29_940)
		#expect(machine.video.cycle(ofRow: 101) == 29_776 && machine.video.nextRow == 103)
		let cycle = machine.cycles
		machine.bus.output(0x00FE, 0x05, at: cycle)

		let result = machine.run(for: Model.spectrum48K.cyclesPerFrame)
		#expect(result.endedFrame && machine.frameCount == 1 && machine.cycles == 0)
		#expect(cycle + result.cycles == Model.spectrum48K.cyclesPerFrame)

		// Row 101 was crossed before the change; row 102 shows it all the way
		// across.
		//
		let frame = machine.video.frame
		let width = ZXScreen.width
		#expect(frame.pixels[0] == 2 && frame.pixels[101 * width + width - 1] == 2)
		#expect(frame.pixels[102 * width] == 5 && frame.pixels.last == 5)
		let topLeft = Array(frame.pixels[(32 * width + 32)..<(32 * width + 40)])
		#expect(topLeft == [15, 8, 15, 8, 15, 8, 15, 15])
	}

	@Test("A change partway across a row shows from the chunk the beam hasn't reached: the border, the screen, and which screen is shown")
	func changesPartwayAcrossARow() {
		var machine = ZXMachine(model: .spectrum128k, rom: rom(.spectrum128k))

		// Bank 7's screen is solid bright white; bank 5's is black.
		//
		machine.bus.memory.pages.load([UInt8](repeating: 0x7F, count: ZXMemory.pageSize), intoPage: 7)
		machine.bus.memory.pages.load([UInt8](repeating: 0xFF, count: ZXScreen.bitmapByteCount), intoPage: 7)

		// Row 40 is the bitmap's line 8, in its second row of attributes.
		// The beam reaches each of its chunks 4 T-states after the last.
		//
		let start = machine.video.cycle(ofRow: 40)
		machine.idle(for: start - 1 - machine.cycles)
		#expect(machine.bus.beam.isOpen && machine.bus.beam.row.row == 40)

		// The border goes red from chunk 6. A write lands 3 T-states into its
		// cycle, and makes the cell it reaches before the beam does: column
		// 2 (chunk 6) turns white, column 1 (chunk 5) stays black.
		//
		machine.bus.output(0x00FE, 0x02, at: start + 6 * 4 - 1)
		machine.bus.write(0x5821, 0x38, at: start + 6 * 4 - 3)
		machine.bus.write(0x5822, 0x38, at: start + 7 * 4 - 4)

		// From chunk 20, the ULA shows bank 7. Port 3FFD decodes as 7FFD.
		//
		machine.bus.output(0x3FFD, 0x08, at: start + 20 * 4 - 1)
		machine.idle(for: Model.spectrum128k.cyclesPerFrame - machine.cycles)
		#expect(machine.frameCount == 1)

		let width = ZXScreen.width
		let pixels = machine.video.frame.pixels
		func chunk(_ chunk: Int, ofRow row: Int) -> [UInt8] {
			Array(pixels[(row * width + chunk * 8)..<(row * width + chunk * 8 + 8)])
		}
		let black = [UInt8](repeating: 0, count: 8)
		let white = [UInt8](repeating: 7, count: 8)
		let red = [UInt8](repeating: 2, count: 8)
		let brightWhite = [UInt8](repeating: 15, count: 8)
		#expect((0..<4).allSatisfy { chunk($0, ofRow: 40) == black } && (36..<40).allSatisfy { chunk($0, ofRow: 40) == red })
		#expect(chunk(5, ofRow: 40) == black && chunk(6, ofRow: 40) == white && chunk(7, ofRow: 40) == black)
		#expect(chunk(19, ofRow: 40) == black && (20..<36).allSatisfy { chunk($0, ofRow: 40) == brightWhite })
		#expect(chunk(0, ofRow: 41) == red && chunk(4, ofRow: 41) == brightWhite)
		#expect(chunk(39, ofRow: 39) == black && chunk(35, ofRow: 39) == black)
	}

	@Test("A refresh in the ULA's memory 1 T-state into its fetch of two columns gives the first R's row; 3 T-states in, the second repeats the first")
	func snowTiming() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))

		// Every bitmap byte holds the low 7 bits of its offset, and every
		// attribute those bits with bit 7 set.
		//
		for offset in 0..<ZXScreen.bitmapByteCount {
			machine.bus.memory.write(UInt16(0x4000 + offset), UInt8(offset & 0x7F))
		}
		for offset in ZXScreen.bitmapByteCount..<0x1B00 {
			machine.bus.memory.write(UInt16(0x4000 + offset), UInt8(offset & 0x7F) | 0x80)
		}

		// Row 40 is the bitmap's line 8, at offset 0020, with attributes at
		// 1820. The ULA fetches columns 0 and 1 from the T-state before
		// column 0's chunk, chunk 4.
		//
		let start = machine.video.cycle(ofRow: 40)
		machine.idle(for: start - 1 - machine.cycles)
		let fetch = start + 4 * 4 - 1
		machine.bus.refresh(0x4055, at: fetch + 1)
		machine.bus.refresh(0x4055, at: fetch + 8 + 3)
		machine.bus.refresh(0x4055, at: fetch + 16 + 2)
		machine.bus.refresh(0x8055, at: fetch + 24 + 1)
		let row = machine.bus.beam.row
		#expect(row.cell(0) == 0x56 && row.cell(32) == 0x56 | 0x80, "Column 0 reads 0056 and 1856, with R counted")
		#expect(row.cell(1) == 0x21 && row.cell(33) == 0xA1)
		#expect(row.cell(2) == 0x22 && row.cell(3) == 0x22 && row.cell(35) == 0xA2, "Column 3 repeats column 2")
		#expect((4..<8).allSatisfy { row.cell($0) == UInt8(0x20 + $0) }, "Other T-states, and memory the ULA doesn't share, change nothing")

		var plus2A = ZXMachine(model: .spectrumPlus2A, rom: rom(.spectrumPlus2A))
		plus2A.idle(for: plus2A.video.cycle(ofRow: 40) - 1)
		plus2A.bus.refresh(0x4055, at: plus2A.video.cycle(ofRow: 40) + 16)
		#expect(plus2A.bus.beam.row.cell(0) == 0, "The gate array doesn't snow")
	}

	@Test("On the 128K, with I in bank 1 or 3, snow comes from bank 1 while bank 5 is shown, and bank 3 while bank 7 is", arguments: [(UInt8(0x01), UInt8(0x11)), (0x03, 0x11), (0x0B, 0x33), (0x07, 0x55), (0x0F, 0x77)])
	func snowBanks128(paging: UInt8, expected: UInt8) {
		var machine = ZXMachine(model: .spectrum128k, rom: rom(.spectrum128k))
		for page in [1, 3, 5, 7] {
			machine.bus.memory.pages.load([UInt8](repeating: UInt8(page * 0x11), count: ZXMemory.pageSize), intoPage: page)
		}
		machine.bus.output(0x7FFD, paging, at: 0)
		let start = machine.video.cycle(ofRow: 40)
		machine.idle(for: start - 1 - machine.cycles)
		machine.bus.refresh(0xC055, at: start + 4 * 4)
		#expect(machine.bus.beam.row.cell(0) == expected && machine.bus.beam.row.cell(32) == expected)
	}

	@Test("Code running with I in the ULA's memory snows the picture, on the 48K and on the 128K with an odd bank at C000, but not the +2A", arguments: [
		(Model.spectrum48K, UInt8(0x40), UInt8(0), true),
		(.spectrum48K, 0x80, 0, false),
		(.spectrum128k, 0xC0, 1, true),
		(.spectrum128k, 0xC0, 0, false),
		(.spectrumPlus2A, 0x40, 0, false),
	])
	func snow(model: Model, i: UInt8, bank: UInt8, snows: Bool) {
		// A frame of NOPs from the ROM, with I set and without.
		//
		func frame(i: UInt8) -> [UInt8] {
			var machine = ZXMachine(model: model, rom: rom(model))
			if model.paging != .none {
				machine.bus.output(0x7FFD, bank, at: 0)
			}
			for offset in 0..<0x1B00 {
				machine.bus.memory.write(UInt16(0x4000 + offset), UInt8(truncatingIfNeeded: offset &* 7))
			}
			machine.cpu.i = i
			#expect(machine.run(for: model.cyclesPerFrame).endedFrame)
			return machine.video.frame.pixels
		}
		#expect((frame(i: i) != frame(i: 0)) == snows)
	}

	@Test("Rows handed to a row handler and rendered elsewhere make the same picture")
	func rowHandler() {
		// The rows the handler is given, in order. The handler is only
		// called during the machine's run, on this thread.
		//
		final class Rows: @unchecked Sendable {
			// Every row so far.
			//
			var rows: [ZXVideoRow] = []
		}

		var drawn = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		var handed = drawn
		let rows = Rows()
		handed.rowHandler = { rows.rows.append($0) }
		for address in stride(from: 0x4000, to: 0x5B00, by: 37) {
			drawn.bus.memory.write(UInt16(address), UInt8(truncatingIfNeeded: address))
			handed.bus.memory.write(UInt16(address), UInt8(truncatingIfNeeded: address))
		}
		drawn.bus.output(0x00FE, 0x03, at: 0)
		handed.bus.output(0x00FE, 0x03, at: 0)
		#expect(drawn.run(for: Model.spectrum48K.cyclesPerFrame).endedFrame)
		#expect(handed.run(for: Model.spectrum48K.cyclesPerFrame).endedFrame)

		#expect(rows.rows.map(\.row) == Array(0..<ZXScreen.height))
		#expect(handed.video.frame.pixels.allSatisfy { $0 == 0 }, "The machine left its own frame alone")

		var frame = handed.video.frame
		let renderer = ZXRowRenderer()
		frame.pixels.withUnsafeMutableBufferPointer { pixels in
			for row in rows.rows {
				renderer.render(row, into: pixels)
			}
		}
		#expect(frame.pixels == drawn.video.frame.pixels)
	}

	@Test("FLASH swaps ink and paper")
	func flash() {
		var screen = [UInt8](repeating: 0, count: ZXScreen.screenByteCount)
		screen[0] = 0xF0
		screen[ZXScreen.bitmapByteCount] = 0x8A // flashing, red paper, blue ink
		var video = ZXVideo(model: .spectrum48K)
		video.nextRow = ZXScreen.borderY
		screen.withUnsafeBufferPointer { video.drawNextRow(screen: $0, border: 0, flashInverted: false) }
		video.nextRow = ZXScreen.borderY
		let start = ZXScreen.borderY * ZXScreen.width + ZXScreen.borderX
		#expect(video.frame.pixels[start] == 2 && video.frame.pixels[start + 7] == 1)
		screen.withUnsafeBufferPointer { video.drawNextRow(screen: $0, border: 0, flashInverted: true) }
		#expect(video.frame.pixels[start] == 1 && video.frame.pixels[start + 7] == 2)
	}

	@Test("A frame makes 1/50 s of samples, and the speaker shows in them")
	func samples() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		_ = machine.run(for: Model.spectrum48K.cyclesPerFrame)
		#expect((880...881).contains(machine.bus.sound.samples.count), "69,888 T-states at 3.5 MHz is 880.6 samples")
		#expect(Set(machine.bus.sound.samples) == [-5_775])

		machine.bus.sound.samples.removeAll()
		machine.bus.output(0x00FE, 0x10, at: machine.cycles)
		_ = machine.run(for: 1_000)
		#expect(machine.bus.sound.samples.allSatisfy { $0 == 5_775 })
	}

	@Test("Runs stop before a tape trap when asked, in the BASIC ROM only")
	func tapeTraps() {
		// JP 0556h
		//
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K, [0xC3, 0x56, 0x05]))
		machine.stopsAtTapeTraps = true
		let result = machine.run(for: 1_000)
		#expect(result.cycles == 10 && result.stoppedAtTapeTrap)
		#expect(machine.isAtTapeTrap)

		var machine128 = ZXMachine(model: .spectrum128k, rom: rom(.spectrum128k, [0xC3, 0x56, 0x05]))
		machine128.stopsAtTapeTraps = true
		#expect(!machine128.run(for: 1_000).stoppedAtTapeTrap, "ROM 0 is the 128K editor, not BASIC")
	}
}

@Suite("Tape")
struct ZXTapeTests {
// Pilot 4 × 100, syncs 10 and 20, bits of 2 × 30 (0) or 2 × 60 (1).
//
	private static let quickTimings = ZXTapeDataTimings(
		pilotPulseCycles: 100,
		pilotPulseCount: 4,
		syncFirstPulseCycles: 10,
		syncSecondPulseCycles: 20,
		zeroBitPulseCycles: 30,
		oneBitPulseCycles: 60,
		usedBitsInLastByte: 8
	)

	@Test("The player sends pilot, syncs and two pulses a bit, then finishes")
	func player() {
		var player = ZXTapePlayer()
		player.load(ZXTapeSignal(body: .data(bytes: [0x80], timings: Self.quickTimings), pauseCycles: 0))
		#expect(player.cyclesUntilNextTransition() == 100)
		var edges = 0
		var elapsed = 0
		while let cycles = player.cyclesUntilNextTransition() {
			let before = player.earHigh
			let result = player.advance(cycles: cycles)
			elapsed += result.cyclesConsumed
			edges += player.earHigh != before ? 1 : 0
		}
		#expect(player.isBlockCompleted)
		#expect(edges == 4 + 2 + 16)
		#expect(elapsed == 400 + 10 + 20 + 2 * 60 + 7 * 2 * 30)
	}

	@Test("A standard header has the ROM's long pilot")
	func standard() {
		var player = ZXTapePlayer()
		player.load(.standard(bytes: [0x00, 0x01, 0x01], pauseCycles: 3_500_000))
		#expect(player.phase == .dataPilot(remainingPulses: 8_063))
		#expect(player.cyclesUntilNextTransition() == 2_168)
	}

	@Test("A pause keeps the line where the last pulse left it, dropping a high line low 1 ms in", arguments: [false, true])
	func pauseEdge(startsHigh: Bool) {
		// Three pulses leave the line where it started flipped, so a block
		// starting low ends high.
		//
		var player = ZXTapePlayer()
		player.load(ZXTapeSignal(body: .tone(pulseCycles: 100, pulseCount: 3), pauseCycles: 10_000, initialEarHigh: startsHigh))
		_ = player.advance(cycles: 300)
		#expect(player.earHigh == !startsHigh, "The last pulse ends with an edge")
		if startsHigh {
			#expect(player.phase == .pause(remainingCycles: 10_000))
		}
		else {
			#expect(player.cyclesUntilNextTransition() == 3_500)
			_ = player.advance(cycles: 3_499)
			#expect(player.earHigh)
			_ = player.advance(cycles: 1)
			#expect(!player.earHigh && player.phase == .pause(remainingCycles: 6_500))
		}
		let result = player.advance(cycles: 100_000)
		#expect(result.blockCompleted && !result.earHigh)
	}

	@Test("A playing tape flips EAR inside a run, and the run stops when the block ends")
	func machineEdges() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		machine.loadTapeBlock(ZXTapeSignal(body: .data(bytes: [0x80], timings: Self.quickTimings), pauseCycles: 0))
		machine.startTape()
		#expect(!machine.bus.earHigh)

		// NOPs: the first edge at T 100 shows after the instruction reaching it.
		//
		_ = machine.run(for: 100)
		#expect(machine.bus.earHigh && machine.bus.input(0x7FFE, at: machine.cycles) & 0x40 != 0)

		let result = machine.run(for: 10_000)
		#expect(result.endedTapeBlock && machine.isTapeBlockFinished)
		#expect(machine.cycles == 972, "The block's 970 T-states, to the next NOP boundary")
		#expect(!machine.bus.earHigh, "22 edges: back where it started")
	}

	@Test("A stopped tape holds its level and its place")
	func stopped() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		machine.loadTapeBlock(ZXTapeSignal(body: .tone(pulseCycles: 50, pulseCount: 10), pauseCycles: 0))
		_ = machine.run(for: 1_000)
		#expect(!machine.bus.earHigh && machine.tape.phase == .tone(remainingPulses: 10))
		machine.startTape()
		_ = machine.run(for: 52)
		#expect(machine.bus.earHigh && machine.tape.phase == .tone(remainingPulses: 9))
	}
}

@Suite("Tape files")
struct ZXTapeFileTests {
// A TAP block: little-endian length, flag, payload, checksum.
//
// - Parameters:
//   - flag: The flag byte.
//   - payload: The payload.
//
// - Returns: The block's bytes.
//
	private func tapBlock(flag: UInt8, _ payload: [UInt8]) -> [UInt8] {
		let checksum = payload.reduce(flag, ^)
		let length = payload.count + 2
		return [UInt8(length & 0xFF), UInt8(length >> 8), flag] + payload + [checksum]
	}

	@Test("A TAP file parses from bytes and encodes back to the same bytes")
	func tapRoundTrip() throws {
		let file = tapBlock(flag: 0x00, [0x01, 0x02, 0x03]) + tapBlock(flag: 0xFF, [0xAA, 0x55])

		let image = try ZXTapeImage(bytes: file)

		#expect(image.blocks.count == 2)
		#expect(image.blocks[0].flag == 0x00)
		#expect(Array(image.blocks[0].payload) == [0x01, 0x02, 0x03])
		#expect(image.blocks[0].isChecksumValid)
		#expect(image.blocks[1].flag == 0xFF)
		#expect(Array(image.blocks[1].payload) == [0xAA, 0x55])
		#expect(image.blocks[1].isFastLoadTrapCompatible)
		#expect(image.encodedTAPBytes() == file)
	}

	@Test("A truncated TAP file throws, naming the byte")
	func truncatedTAP() {
		#expect(throws: ZXTapeError(reason: "TAP block at byte 0 declares 5 bytes but file ended early.")) {
			try ZXTapeImage(bytes: [0x05, 0x00, 0xFF, 0x00])
		}
	}

	@Test("A TZX standard-speed block plays the data at the ROM's timings")
	func tzxStandardBlock() throws {
		let header: [UInt8] = Array("ZXTape!".utf8) + [0x1A, 1, 20]
		let block: [UInt8] = [0xFF, 0x01, 0x02]
		let file = header + [0x10, 0xE8, 0x03, UInt8(block.count), 0x00] + block

		let image = try ZXTapeImage(bytes: file)

		#expect(image.blocks.count == 1)
		#expect(image.blocks[0].pauseAfterBlockCycles == 3_500_000)
		#expect(image.blocks[0].signal.body == .data(bytes: block, timings: .standard(pilotPulseCount: 3_223)))
	}

	@Test("A zlib-compressed CSW block needs the host's inflate")
	func compressedCSWNeedsInflate() throws {
		let header: [UInt8] = Array("ZXTape!".utf8) + [0x1A, 1, 20]
		// Pause 0, 44,100 Hz, Z-RLE, 2 pulses, then the "compressed" stream.
		//
		let csw: [UInt8] = [0x00, 0x00, 0x44, 0xAC, 0x00, 0x02, 0x02, 0x00, 0x00, 0x00, 0xEE]
		let file = header + [0x18, UInt8(csw.count), 0x00, 0x00, 0x00] + csw

		#expect(throws: ZXTapeError.self) {
			try ZXTapeImage(bytes: file)
		}

		let image = try ZXTapeImage(bytes: file, inflate: { compressed in
			compressed == [0xEE] ? [10, 20] : nil
		})
		#expect(image.blocks[0].signalKind == .pulseSequence)
		#expect(image.blocks[0].pulseSequence.count == 2)
	}
}

@Suite("Snapshot files")
struct ZXSnapshotFileTests {
// A word as two bytes, low first.
//
// - Parameters:
//   - value: The word.
//
// - Returns: The bytes.
//
	private func le(_ value: Int) -> [UInt8] {
		[UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
	}

// A `.z80` file's first header, with every register different.
//
// - Parameters:
//   - pc: PC, or 0 for a version 2 or 3 file.
//   - flags: Byte 12: R's top bit, the border and the compression flag.
//
// - Returns: The 30 bytes.
//
	private func z80Header(pc: Int, flags: UInt8) -> [UInt8] {
		[0x12, 0x34] + le(0x5678) + le(0x9ABC) + le(pc) + le(0xFF00) + [0x3F, 0x05, flags]
			+ le(0x1357) + le(0x2468) + le(0x369C) + le(0x48AD) + [0x5B, 0x6C]
			+ le(0x5C3A) + le(0x7D8E) + [0x01, 0x00, 0x02]
	}

// An `.szx` file: the header for `machine`, then blocks.
//
// - Parameters:
//   - machine: The machine ID: 1 for the 48K, 2 for the 128K.
//   - blocks: Each block's ID and data.
//
// - Returns: The file.
//
	private func szx(machine: UInt8, _ blocks: [(String, [UInt8])]) -> [UInt8] {
		var file = Array("ZXST".utf8) + [1, 4, machine, 0]
		for (id, data) in blocks {
			file += Array(id.utf8) + [UInt8](repeating: 0, count: 4 - id.utf8.count)
			file += le(data.count) + le(data.count >> 16) + data
		}
		return file
	}

// An `.szx` Z80R block with every register different.
//
// - Parameters:
//   - cycle: The frame T-state.
//
// - Returns: The block's data.
//
	private func szxRegisters(cycle: Int) -> [UInt8] {
		[0x34, 0x12] + le(0x5678) + le(0x1357) + le(0x9ABC) + [0x6C, 0x5B] + le(0x2468) + le(0x369C) + le(0x48AD)
			+ le(0x7D8E) + le(0x5C3A) + le(0xFF00) + le(0x6000) + [0x3F, 0x85, 0x01, 0x01, 0x01]
			+ le(cycle) + le(cycle >> 16) + [0x00, 0x02] + le(0x4321)
	}

	@Test(".sna 48K: the registers from the header, and PC taken off the stack")
	func sna48K() throws {
		var file = [0x3F] + le(0x48AD) + le(0x369C) + le(0x2468) + le(0x5B6C)
		file += le(0x9ABC) + le(0x1357) + le(0x5678) + le(0x5C3A) + le(0x7D8E)
		file += [0x04, 0x85] + le(0x1234) + le(0x8000) + [0x01, 0x05]
		file += [UInt8](repeating: 0, count: 3 * 16_384)
		file[27 + 0x4000] = 0xCD
		file[27 + 0x4001] = 0xAB

		#expect(ZXSnapshotFile.format(of: file) == .sna)
		let snapshot = try ZXSnapshotFile(bytes: file)

		#expect(snapshot.model == .spectrum48K)
		#expect(snapshot.cpu.pc == 0xABCD && snapshot.cpu.sp == 0x8002)
		#expect(snapshot.cpu.af == 0x1234 && snapshot.cpu.bc == 0x5678 && snapshot.cpu.de == 0x1357 && snapshot.cpu.hl == 0x9ABC)
		#expect(snapshot.cpu.afAlternate == 0x5B6C && snapshot.cpu.hlAlternate == 0x48AD)
		#expect(snapshot.cpu.ix == 0x7D8E && snapshot.cpu.iy == 0x5C3A && snapshot.cpu.i == 0x3F && snapshot.cpu.r == 0x85)
		#expect(snapshot.cpu.iff1 && snapshot.cpu.iff2 && snapshot.cpu.interruptMode == 1)
		#expect(snapshot.borderColor == 5)
		#expect(snapshot.cpu.cycles == 69_664, "Without a T-state, it starts just before the interrupt")
	}

	@Test(".z80 version 1: a compressed 48K, ended by the marker")
	func z80Version1() throws {
		// A lone ED is itself; ED ED n b is n copies of b.
		//
		var data: [UInt8] = [0xAA, 0xED, 0x00]
		for _ in 0..<192 {
			data += [0xED, 0xED, 0xFF, 0x00]
		}
		data += [0xED, 0xED, 0xBC, 0x00, 0x55, 0x00, 0xED, 0xED, 0x00]
		let file = z80Header(pc: 0x8000, flags: 0x01 | 3 << 1 | 0x20) + data

		let snapshot = try ZXSnapshotFile(bytes: file)

		#expect(snapshot.format == .z80 && snapshot.model == .spectrum48K)
		#expect(snapshot.cpu.af == 0x1234 && snapshot.cpu.bc == 0x5678 && snapshot.cpu.hl == 0x9ABC && snapshot.cpu.de == 0x1357)
		#expect(snapshot.cpu.pc == 0x8000 && snapshot.cpu.sp == 0xFF00)
		#expect(snapshot.cpu.r == 0x85, "Bit 7 of R is in the flags byte")
		#expect(snapshot.cpu.afAlternate == 0x5B6C && snapshot.cpu.bcAlternate == 0x2468)
		#expect(snapshot.cpu.iy == 0x5C3A && snapshot.cpu.ix == 0x7D8E)
		#expect(snapshot.cpu.iff1 && !snapshot.cpu.iff2 && snapshot.cpu.interruptMode == 2)
		#expect(snapshot.borderColor == 3)
		#expect(Array(snapshot.ramPages[0].prefix(4)) == [0xAA, 0xED, 0x00, 0x00])
		#expect(snapshot.ramPages[2][16_383] == 0x55)
	}

	@Test(".z80 version 3: a 128K's banks by page number, its ports, the AY and the T-state")
	func z80Version3() throws {
		var extra = le(0x6000) + [4, 0x13, 0, 0x04, 0x0E] + (0..<16).map { UInt8($0 * 3) }
		extra += le(726) + [3]
		extra += [UInt8](repeating: 0, count: 54 - extra.count)
		var file = z80Header(pc: 0, flags: 0) + le(54) + extra

		// Bank 0 stored as is, bank 7 compressed, and a ROM page skipped.
		//
		file += le(0xFFFF) + [3] + [UInt8](repeating: 0x11, count: 16_384)
		file += le(4) + [0] + [1, 2, 3, 4]
		file += le(65 * 4) + [10]
		for _ in 0..<64 {
			file += [0xED, 0xED, 0xFF, 0x77]
		}
		file += [0xED, 0xED, 0x40, 0x77]

		let snapshot = try ZXSnapshotFile(bytes: file)

		#expect(snapshot.model == .spectrum128k)
		#expect(snapshot.cpu.pc == 0x6000)
		#expect(snapshot.pagingRegister == 0x13)
		#expect(snapshot.aySelectedRegister == 0x0E && snapshot.ayRegisters == (0..<16).map { UInt8($0 * 3) })
		#expect(snapshot.cpu.cycles == 17_727 - 727, "The fourth quarter counts down to the first")
		#expect(snapshot.ramPages[0].allSatisfy { $0 == 0x11 })
		#expect(snapshot.ramPages[7].allSatisfy { $0 == 0x77 })
		#expect(snapshot.ramPages[5].allSatisfy { $0 == 0 })
	}

	@Test(".z80: the +2, +2A and +3 hardware bytes, and 1FFD from a 55-byte second header")
	func z80LaterModels() throws {
		let models: [(UInt8, UInt8, Model)] = [(12, 0, .spectrumPlus2), (4, 0x80, .spectrumPlus2), (13, 0, .spectrumPlus2A), (7, 0, .spectrumPlus3), (7, 0x80, .spectrumPlus2A), (8, 0, .spectrumPlus3)]
		for (hardware, modified, model) in models {
			var extra = le(0x6000) + [hardware, 0x13, 0, modified, 0x0E] + [UInt8](repeating: 0, count: 16)
			extra += le(726) + [3]
			extra += [UInt8](repeating: 0, count: 54 - extra.count) + [0x05]
			let snapshot = try ZXSnapshotFile(bytes: z80Header(pc: 0, flags: 0) + le(55) + extra)
			#expect(snapshot.model == model, "Hardware \(hardware)")
			#expect(snapshot.pagingRegister == 0x13)
			#expect(snapshot.plus3PagingRegister == (model.paging == .plus3 ? 0x05 : 0))
		}
	}

	@Test(".szx: the +2, +2A and +3, and 1FFD from the SPCR block")
	func szxLaterModels() throws {
		for (id, model) in [(3, Model.spectrumPlus2), (4, .spectrumPlus2A), (5, .spectrumPlus3)] {
			let file = szx(machine: UInt8(id), [("SPCR", [0x02, 0x17, 0x05, 0, 0, 0, 0, 0])])
			let snapshot = try ZXSnapshotFile(bytes: file)
			#expect(snapshot.model == model && snapshot.pagingRegister == 0x17)
			#expect(snapshot.plus3PagingRegister == (model.paging == .plus3 ? 0x05 : 0))

			var machine = ZXMachine(model: model, rom: rom(model))
			snapshot.apply(to: &machine)
			#expect(machine.bus.memory.plus3PagingRegister == snapshot.plus3PagingRegister)
		}
	}

	@Test(".z80 files from other hardware, or cut short, throw")
	func z80Errors() {
		let extra = le(0x6000) + [9] + [UInt8](repeating: 0, count: 51)
		#expect(throws: ZXSnapshotFileError(reason: "The .z80 file is from hardware type 9, which isn't supported.")) {
			try ZXSnapshotFile(bytes: z80Header(pc: 0, flags: 0) + le(54) + extra)
		}
		let page = le(0xFFFF) + [8, 0, 0]
		#expect(throws: ZXSnapshotFileError(reason: "The .z80 file ends inside page 8.")) {
			try ZXSnapshotFile(bytes: z80Header(pc: 0, flags: 0) + le(23) + le(0x6000) + [0] + [UInt8](repeating: 0, count: 20) + page)
		}
	}

	@Test(".szx: registers, paging, the AY, and a compressed page through the host's inflate")
	func szx128K() throws {
		let file = szx(machine: 2, [
			("CRTR", [UInt8](repeating: 0x41, count: 36)),
			("Z80R", szxRegisters(cycle: 40_000)),
			("SPCR", [0x06, 0x17, 0, 0, 0, 0, 0, 0]),
			("AY", [0, 0x07] + (0..<16).map { UInt8($0) }),
			("RAMP", le(1) + [3, 0xEE]),
			("RAMP", le(0) + [5] + [UInt8](repeating: 0x55, count: 16_384))
		])

		#expect(throws: ZXSnapshotFileError(reason: "The .szx file's RAM is compressed with zlib, which this host doesn't provide.")) {
			try ZXSnapshotFile(bytes: file)
		}
		let snapshot = try ZXSnapshotFile(bytes: file, inflate: { compressed in
			compressed == [0xEE] ? [UInt8](repeating: 0x33, count: 16_384) : nil
		})

		#expect(snapshot.format == .szx && snapshot.model == .spectrum128k)
		#expect(snapshot.cpu.af == 0x1234 && snapshot.cpu.de == 0x1357 && snapshot.cpu.afAlternate == 0x5B6C)
		#expect(snapshot.cpu.ix == 0x7D8E && snapshot.cpu.iy == 0x5C3A && snapshot.cpu.pc == 0x6000)
		#expect(snapshot.cpu.cycles == 40_000 && snapshot.cpu.isHalted && snapshot.cpu.wz == 0x4321)
		#expect(snapshot.borderColor == 6 && snapshot.pagingRegister == 0x17)
		#expect(snapshot.aySelectedRegister == 0x07 && snapshot.ayRegisters == (0..<16).map { UInt8($0) })
		#expect(snapshot.ramPages[3].allSatisfy { $0 == 0x33 })
		#expect(snapshot.ramPages[5].allSatisfy { $0 == 0x55 })
	}

	@Test("A snapshot taken mid-frame resumes the frame where it was")
	func applyMidFrame() throws {
		let file = szx(machine: 1, [
			("Z80R", szxRegisters(cycle: 30_000)),
			("SPCR", [0x02, 0, 0, 0, 0, 0, 0, 0]),
			("RAMP", le(0) + [5] + [UInt8](repeating: 0xA5, count: 16_384))
		])
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))

		try ZXSnapshotFile(bytes: file).apply(to: &machine)

		#expect(machine.cycles == 30_000 && !machine.cpu.interruptLine)
		#expect(machine.cpu.pc == 0x6000 && machine.bus.borderColor == 2)
		#expect(machine.bus.memory.read(0x4000) == 0xA5 && machine.bus.memory.read(0x8000) == 0x00)
		let row = machine.video.nextRow
		#expect(machine.video.captureCycle(ofRow: row) > 30_000 && machine.video.captureCycle(ofRow: row - 1) <= 30_000)
		#expect(machine.nextEvent == .scanline)
		#expect(machine.bus.beam.isOpen && machine.bus.beam.row.row == row - 1, "The row the beam is crossing is held")

		try ZXSnapshotFile(bytes: szx(machine: 1, [("Z80R", szxRegisters(cycle: 10))])).apply(to: &machine)
		#expect(machine.cycles == 10 && machine.cpu.interruptLine, "The interrupt is still raised")
	}
}
