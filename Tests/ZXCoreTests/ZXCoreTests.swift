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
		#expect(bus.input(0x00FF, at: 0) == 0xFF)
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

	@Test("Each row is drawn from the screen and border as they are at its scanline")
	func rows() {
		var machine = ZXMachine(model: .spectrum48K, rom: rom(.spectrum48K))
		machine.bus.memory.write(0x4000, 0xAB) // the top-left 8 pixels
		machine.bus.memory.write(0x5800, 0x47) // bright white on black
		machine.bus.output(0x00FE, 0x02, at: 0)

		// Row 100 is drawn at the end of scanline 132, T-state 29,792.
		//
		_ = machine.run(for: 29_800)
		#expect(machine.video.nextRow == 101)
		machine.bus.output(0x00FE, 0x05, at: machine.cycles)

		let result = machine.run(for: Model.spectrum48K.cyclesPerFrame)
		#expect(result.endedFrame && machine.frameCount == 1 && machine.cycles == 0)
		#expect(29_800 + result.cycles == Model.spectrum48K.cyclesPerFrame)

		let frame = machine.video.frame
		let width = ZXScreen.width
		#expect(frame.pixels[0] == 2 && frame.pixels[100 * width] == 2)
		#expect(frame.pixels[101 * width] == 5 && frame.pixels.last == 5)
		let topLeft = Array(frame.pixels[(32 * width + 32)..<(32 * width + 40)])
		#expect(topLeft == [15, 8, 15, 8, 15, 8, 15, 15])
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
