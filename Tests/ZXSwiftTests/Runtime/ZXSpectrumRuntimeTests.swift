//
//  ZXSpectrumRuntimeTests.swift
//  ZXSwiftTests
//
//  Created by Codex on 2026-03-30.
//

import Foundation
import XCTest
@testable import ZXSwift
#if canImport(Compression)
import Compression
#endif

final class ZXSpectrumRuntimeTests: XCTestCase {
	private enum SpectrumSystemVariable {
		static let prog: UInt16 = 0x5C53
		static let eLine: UInt16 = 0x5C59
		static let worksp: UInt16 = 0x5C61
	}

	func testModelParsing() {
		XCTAssertEqual(Model(argument: "16k"), .spectrum16K)
		XCTAssertEqual(Model(argument: "48k"), .spectrum48K)
		XCTAssertEqual(Model(argument: "128k"), .spectrum128k)
		XCTAssertNil(Model(argument: "abc"))
	}

	func testZXMemoryBus16MapsRamWindow() throws {
		var bus = try ZXMemoryBus16(rom: Data(repeating: 0, count: 16 * 1024))
		bus.write(0x4000, 0xAA)
		bus.write(0x7FFF, 0x55)

		XCTAssertEqual(bus.read(0x4000), 0xAA)
		XCTAssertEqual(bus.read(0x7FFF), 0x55)

		bus.reset()
		XCTAssertEqual(bus.read(0x4000), 0x00)
		XCTAssertEqual(bus.read(0x7FFF), 0x00)
	}

	func testZXMemoryBus48MapsRamWindow() throws {
		var bus = try ZXMemoryBus48(rom: Data(repeating: 0, count: 16 * 1024))
		bus.write(0x4000, 0xAA)
		bus.write(0xFFFF, 0x55)

		XCTAssertEqual(bus.read(0x4000), 0xAA)
		XCTAssertEqual(bus.read(0xFFFF), 0x55)

		bus.reset()
		XCTAssertEqual(bus.read(0x4000), 0x00)
		XCTAssertEqual(bus.read(0xFFFF), 0x00)
	}

	func testZXMemoryBus128SupportsPaging() throws {
		var rom = Data(repeating: 0x11, count: 16 * 1024)
		rom.append(Data(repeating: 0x22, count: 16 * 1024))
		var bus = try ZXMemoryBus128(rom: rom)

		XCTAssertEqual(bus.read(0x0000), 0x11)
		bus.applyPaging(value: 0x10)
		XCTAssertEqual(bus.read(0x0000), 0x22)

		bus.write(0xC000, 0xAA)
		XCTAssertEqual(bus.read(0xC000), 0xAA)

		bus.applyPaging(value: 0x03)
		XCTAssertEqual(bus.read(0xC000), 0x00)
		bus.write(0xC000, 0x55)
		XCTAssertEqual(bus.read(0xC000), 0x55)

		bus.applyPaging(value: 0x00)
		XCTAssertEqual(bus.read(0xC000), 0xAA)
	}

	func testZXMemoryBus128ShadowScreenReadsFromSelectedBank() throws {
		let rom = Data(repeating: 0x00, count: 32 * 1024)
		var bus = try ZXMemoryBus128(rom: rom)

		bus.applyPaging(value: 0x07)
		bus.write(0xC000, 0x7A)
		bus.applyPaging(value: 0x08)

		XCTAssertEqual(bus.readDisplayByte(at: 0x4000), 0x7A)

		bus.applyPaging(value: 0x00)
		XCTAssertEqual(bus.readDisplayByte(at: 0x4000), 0x00)
	}

	func testSpectrumInitializesCorrectMemoryBusByModel() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024),
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024),
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])

		let machine16 = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		XCTAssertTrue(machine16.memory is ZXMemoryBus16)

		let machine48 = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		XCTAssertTrue(machine48.memory is ZXMemoryBus48)

		let machine128 = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		XCTAssertTrue(machine128.memory is ZXMemoryBus128)
	}

	func testSpectrumStepUsesCycleBudget() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])

		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		let result = try machine.step(cycleBudget: 4)

		XCTAssertGreaterThanOrEqual(result.cyclesExecuted, 4)
		XCTAssertEqual(machine.totalCycles, UInt64(result.cyclesExecuted))
	}

	func testSpectrum128StepUsesCycleBudget() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])

		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		let result = try machine.step(cycleBudget: 4)

		XCTAssertGreaterThanOrEqual(result.cyclesExecuted, 4)
		XCTAssertEqual(machine.totalCycles, UInt64(result.cyclesExecuted))
	}

	func testSpectrum48AddsContentionCyclesForScreenRAMAccesses() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: makeRepeatedLDANNROM(address: 0x4000)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		// LD A,(0x4000) is 13 cycles nominal. Stop so next instruction's memory
		// read lands exactly at t-state 14,336 (contention window start).
		_ = try machine.step(cycleBudget: 14_326)

		let result = try machine.step(cycleBudget: 1)
		XCTAssertGreaterThan(result.cyclesExecuted, 13)
	}

	func testSpectrum16DoesNotAddContentionCycles() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: makeRepeatedLDANNROM(address: 0x4000)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		_ = try machine.step(cycleBudget: 14_326)

		let result = try machine.step(cycleBudget: 1)
		XCTAssertEqual(result.cyclesExecuted, 13)
	}

	func testSpectrum128AddsContentionCyclesForContendedHighBankAccess() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: makeJumpROM(target: 0x8000, romSize: 32 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		load128HighBankProbeLoop(machine: machine)

		machine.ports.write(0x7FFD, 0x01) // Map contended bank 1 into 0xC000-0xFFFF.
		_ = try machine.step(cycleBudget: 1)
		_ = try machine.step(cycleBudget: 14_300)
		let maxCycles = try maxInstructionCycles(machine: machine, instructionCount: 256)
		XCTAssertGreaterThan(maxCycles, 13)
	}

	func testSpectrum128DoesNotAddContentionCyclesForUncontendedHighBankAccess() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: makeJumpROM(target: 0x8000, romSize: 32 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		load128HighBankProbeLoop(machine: machine)

		machine.ports.write(0x7FFD, 0x00) // Map uncontended bank 0 into 0xC000-0xFFFF.
		_ = try machine.step(cycleBudget: 1)
		_ = try machine.step(cycleBudget: 14_300)
		let maxCycles = try maxInstructionCycles(machine: machine, instructionCount: 256)
		XCTAssertEqual(maxCycles, 13)
	}

	func testSpectrum128ContendedHighBytePortAccessAddsMoreDelayWhenHighBankIsContended() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: makeJumpROM(target: 0x8000, romSize: 32 * 1024)
		])

		let contendedMachine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		let uncontendedMachine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		load128PortProbeLoop(machine: contendedMachine)
		load128PortProbeLoop(machine: uncontendedMachine)

		contendedMachine.ports.write(0x7FFD, 0x01) // odd bank -> high-byte C0..FF is contended
		uncontendedMachine.ports.write(0x7FFD, 0x00) // even bank -> high-byte C0..FF is not contended

		_ = try contendedMachine.step(cycleBudget: 1)
		_ = try uncontendedMachine.step(cycleBudget: 1)
		_ = try contendedMachine.step(cycleBudget: 14_300)
		_ = try uncontendedMachine.step(cycleBudget: 14_300)

		let instructionCount = 2_048
		let contendedTotalCycles = try totalInstructionCycles(machine: contendedMachine, instructionCount: instructionCount)
		let uncontendedTotalCycles = try totalInstructionCycles(machine: uncontendedMachine, instructionCount: instructionCount)
		XCTAssertGreaterThan(contendedTotalCycles, uncontendedTotalCycles)
	}

	func testSpectrumProducesFrameAtFrameBoundary() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])

		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		XCTAssertNil(machine.consumeFrameIfReady())

		let result = try machine.step(cycleBudget: Model.spectrum16K.cyclesPerFrame)

		XCTAssertTrue(result.frameReady)
		XCTAssertTrue(result.interruptRequested)

		let frame = try XCTUnwrap(machine.consumeFrameIfReady())
		XCTAssertEqual(frame.width, 320)
		XCTAssertEqual(frame.height, 256)
		XCTAssertEqual(frame.pixels.count, 320 * 256)
		XCTAssertNil(machine.consumeFrameIfReady())
	}

	func testSpectrumFrameCadenceAccumulatesAcross60HzHostSlices() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let first = try machine.stepHostFrame60Hz()
		XCTAssertFalse(first.frameReady)
		XCTAssertNil(machine.consumeFrameIfReady())

		let second = try machine.stepHostFrame60Hz()
		XCTAssertTrue(second.frameReady)
		XCTAssertNotNil(machine.consumeFrameIfReady())
	}

	func testSpectrumHost60HzBudgetSequenceTracksOneSecondExactlyFor16K() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		var sum = 0
		var histogram: [Int: Int] = [:]
		for _ in 0..<60 {
			let budget = machine.nextHostFrameCycleBudget60Hz()
			sum += budget
			histogram[budget, default: 0] += 1
		}

		XCTAssertEqual(sum, Model.spectrum16K.cpuClockHz)
		XCTAssertEqual(histogram[58_333], 40)
		XCTAssertEqual(histogram[58_334], 20)
	}

	func testSpectrumHost60HzBudgetSequenceTracksOneSecondExactlyFor128K() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)

		var sum = 0
		for _ in 0..<60 {
			sum += machine.nextHostFrameCycleBudget60Hz()
		}

		XCTAssertEqual(sum, Model.spectrum128k.cpuClockHz)
		XCTAssertEqual(machine.nextHostFrameCycleBudget60Hz(), 59_115)
	}

	func testSpectrumFrameMapsBitmapAndAttributes() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])

		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		// Pixel row 0, byte 0. Set left-most pixel to ink.
		machine.memory.write(0x4000, 0x80)
		// Bright white ink (7) on black paper (0).
		machine.memory.write(0x5800, 0x47)

		_ = try machine.step(cycleBudget: Model.spectrum16K.cyclesPerFrame)
		let frame = try XCTUnwrap(machine.consumeFrameIfReady())
		let firstActivePixel = (32 * frame.width) + 32
		XCTAssertEqual(frame.pixels[firstActivePixel], 0xFFFFFFFF)
		XCTAssertEqual(frame.pixels[firstActivePixel + 1], 0xFF000000)
	}

	func testZXIOBusKeyboardMatrixRead() {
		var bus = ZXIOBus()
		bus.setKey(.a, pressed: true)

		// Read ULA keyboard port with row 1 selected (A9 low).
		let value = bus.read(0xFDFE)
		XCTAssertEqual(value & 0x01, 0x00)

		bus.setKey(.a, pressed: false)
		let released = bus.read(0xFDFE)
		XCTAssertEqual(released & 0x01, 0x01)
	}

	func testZXIOBusBorderColorWrite() {
		var bus = ZXIOBus()
		bus.write(0x00FE, 0x05)
		XCTAssertEqual(bus.borderColor, 0x05)
	}

	func testZXIOBusBeeperStateWrite() {
		var bus = ZXIOBus()
		bus.write(0x00FE, 0x10)
		XCTAssertTrue(bus.beeperHigh)
		bus.write(0x00FE, 0x00)
		XCTAssertFalse(bus.beeperHigh)
	}

	func testZXIOBusAYRegisterReadWriteOn128Ports() {
		var bus = ZXIOBus(supportsAY: true)
		bus.write(0xFFFD, 0x08)
		bus.write(0xBFFD, 0x0F)
		XCTAssertEqual(bus.read(0xFFFD) & 0x1F, 0x0F)
	}

	func testZXIOBusAYPortsAreIgnoredWhenUnsupported() {
		var bus = ZXIOBus(supportsAY: false)
		bus.write(0xFFFD, 0x08)
		bus.write(0xBFFD, 0x0F)
		XCTAssertEqual(bus.read(0xFFFD), 0xFF)
	}

	func testZXIOBusAYSnapshotRestorePreservesAudioState() throws {
		var source = ZXIOBus(supportsAY: true)
		configureAYTestTone(bus: &source)
		for _ in 0..<128 {
			_ = source.advanceAY(cycles: 7)
		}

		let snapshot = source.makeSnapshot()
		var restored = ZXIOBus(supportsAY: true)
		try restored.restore(snapshot: snapshot)

		var sourceSamples: [Double] = []
		var restoredSamples: [Double] = []
		for _ in 0..<128 {
			sourceSamples.append(source.advanceAY(cycles: 11))
			restoredSamples.append(restored.advanceAY(cycles: 11))
		}

		XCTAssertEqual(sourceSamples, restoredSamples)
	}

	func testSpectrumFrameUsesBorderColor() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])

		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		machine.ports.write(0x00FE, 0x02) // red border
		_ = try machine.step(cycleBudget: Model.spectrum16K.cyclesPerFrame)
		let frame = try XCTUnwrap(machine.consumeFrameIfReady())

		XCTAssertEqual(frame.pixels[0], 0xFFC00000)
	}

	func testSpectrum128FrameReadsShadowScreenBank() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])

		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		var memory = try XCTUnwrap(machine.memory as? ZXMemoryBus128)
		memory.applyPaging(value: 0x07)
		memory.write(0xC000, 0x80)
		memory.write(0xD800, 0x47)
		memory.applyPaging(value: 0x08)
		machine.memory = memory

		_ = try machine.step(cycleBudget: Model.spectrum128k.cyclesPerFrame)
		let frame = try XCTUnwrap(machine.consumeFrameIfReady())
		let firstActivePixel = (32 * frame.width) + 32

		XCTAssertEqual(frame.pixels[firstActivePixel], 0xFFFFFFFF)
	}

	func testZXIOBusKempstonRead() {
		var bus = ZXIOBus()
		bus.setKempstonState([.left, .fire])
		XCTAssertEqual(bus.read(0x001F), ZXKempstonJoystickState.left.rawValue | ZXKempstonJoystickState.fire.rawValue)
	}

	func testZXKeyParsing() {
		XCTAssertEqual(ZXKey(argument: "a"), .a)
		XCTAssertEqual(ZXKey(argument: "caps-shift"), .capsShift)
		XCTAssertEqual(ZXKey(argument: "9"), .num9)
		XCTAssertNil(ZXKey(argument: "not-a-key"))
	}

	func testSpectrumProducesAudioSamplesForFrameBudget() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		machine.ports.write(0x00FE, 0x10)
		let result = try machine.step(cycleBudget: Model.spectrum16K.cyclesPerFrame)
		let audio = try XCTUnwrap(machine.consumeAudioIfReady())

		XCTAssertEqual(result.audioSamplesProduced, audio.samples.count)
		XCTAssertEqual(audio.sampleRate, Model.spectrum16K.audioSampleRate)
		XCTAssertEqual(audio.channels, 1)
		XCTAssertFalse(audio.samples.isEmpty)
		XCTAssertEqual(Set(audio.samples).count, 1)
		XCTAssertGreaterThan(audio.samples[0], 0)
	}

	func testSpectrum128AYWritesProduceDynamicAudioSamples() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: makeAYOutputLoopROM(romSize: 32 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		let result = try machine.step(cycleBudget: 1_000_000)
		let audio = try XCTUnwrap(machine.consumeAudioIfReady())

		XCTAssertGreaterThan(result.audioSamplesProduced, 0)
		XCTAssertGreaterThan(Set(audio.samples).count, 1)
	}

	func testSpectrum48Ignores128AYPortWritesForAudioGeneration() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: makeAYOutputLoopROM()
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		let _ = try machine.step(cycleBudget: 1_000_000)
		let audio = try XCTUnwrap(machine.consumeAudioIfReady())
		let uniqueSamples = Set(audio.samples)
		XCTAssertEqual(uniqueSamples.count, 1)
		XCTAssertLessThan(uniqueSamples.first ?? 0, 0)
	}

	func testSpectrum128SnapshotRoundTripRestoresAYAudioProgression() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: makeAYOutputLoopROM(romSize: 32 * 1024)
		])
		let source = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		_ = try source.step(cycleBudget: 300_000)
		_ = source.consumeAudioIfReady()

		let snapshot = source.makeSnapshot()
		let expectedSamples = try captureAudioWindow(machine: source, hostFrames: 12)

		let restored = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		try restored.restore(snapshot: snapshot)
		let restoredSamples = try captureAudioWindow(machine: restored, hostFrames: 12)

		XCTAssertEqual(restoredSamples, expectedSamples)
	}

	func testSpectrumInputQueueAppliesAtStepBoundary() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		let before = machine.ports.read(0xFDFE)
		XCTAssertEqual(before & 0x01, 0x01)

		machine.keyDown(.a)
		let beforeStep = machine.ports.read(0xFDFE)
		XCTAssertEqual(beforeStep & 0x01, 0x01)

		_ = try machine.step(cycleBudget: 4)
		let afterStep = machine.ports.read(0xFDFE)
		XCTAssertEqual(afterStep & 0x01, 0x00)
	}

	func testStartupKeyboardInputReadinessRequiresEditorState() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		let notReady = machine.startupKeyboardInputReadiness
		XCTAssertFalse(notReady.isReady)
		XCTAssertEqual(notReady.state, .waitingForSystemVariables)

		machine.memory.write(value: UInt16(0x5CCB), to: SpectrumSystemVariable.prog)
		machine.memory.write(value: UInt16(0x5CCD), to: SpectrumSystemVariable.eLine)
		machine.memory.write(value: UInt16(0x5CCD), to: SpectrumSystemVariable.worksp)
		machine.memory.write(0x5CCD, 0x0D)

		let ready = machine.startupKeyboardInputReadiness
		XCTAssertTrue(ready.isReady)
		XCTAssertEqual(ready.state, .ready)
	}

	func testStartupKeyboardInputReadinessWaitsForQueuedInputToFlush() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		machine.memory.write(value: UInt16(0x5CCB), to: SpectrumSystemVariable.prog)
		machine.memory.write(value: UInt16(0x5CCD), to: SpectrumSystemVariable.eLine)
		machine.memory.write(value: UInt16(0x5CCD), to: SpectrumSystemVariable.worksp)
		machine.memory.write(0x5CCD, 0x0D)

		XCTAssertTrue(machine.startupKeyboardInputReadiness.isReady)

		machine.keyDown(.j)
		let queued = machine.startupKeyboardInputReadiness
		XCTAssertFalse(queued.isReady)
		XCTAssertEqual(queued.state, .pendingInputQueue)

		_ = try machine.step(cycleBudget: 4)
		XCTAssertTrue(machine.startupKeyboardInputReadiness.isReady)
	}

	func testTAPImageParsesBlocks() throws {
		let firstPayload = Data([0x01, 0x02, 0x03])
		let secondPayload = Data([0x10, 0x20])

		let firstBlock = makeTapBlock(flag: 0x00, payload: firstPayload)
		let secondBlock = makeTapBlock(flag: 0xFF, payload: secondPayload)
		var tapeData = Data()
		tapeData.append(firstBlock)
		tapeData.append(secondBlock)
		let image = try ZXTapeImage(data: tapeData)

		XCTAssertEqual(image.blocks.count, 2)
		XCTAssertEqual(image.blocks[0].flag, 0x00)
		XCTAssertEqual(image.blocks[0].payload, firstPayload)
		XCTAssertEqual(image.blocks[1].flag, 0xFF)
		XCTAssertEqual(image.blocks[1].payload, secondPayload)
	}

	func testTAPImageRejectsTruncatedBlock() {
		let invalid = Data([0x05, 0x00, 0xFF, 0x00])
		XCTAssertThrowsError(try ZXTapeImage(data: invalid))
	}

	func testTAPImageEncodesBlocks() throws {
		let blocks = [
			ZXTapeBlock(flag: 0x00, payload: Data([0x10, 0x20]), checksum: 0x30),
			ZXTapeBlock(flag: 0xFF, payload: Data([0xAA]), checksum: 0x55)
		]
		let image = ZXTapeImage(blocks: blocks)
		let encoded = image.encodedTAPData()
		let decoded = try ZXTapeImage(data: encoded)

		XCTAssertEqual(decoded.blocks, blocks)
	}

	func testTZXImageParsesStandardSpeedBlocks() throws {
		let firstPayload = Data([0x01, 0x02, 0x03])
		let secondPayload = Data([0x10, 0x20])
		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0x00, payload: firstPayload, pauseMilliseconds: 1_000),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: secondPayload, pauseMilliseconds: 250)
		])

		let image = try ZXTapeImage(data: tzxData)

		XCTAssertEqual(image.blocks.count, 2)
		XCTAssertEqual(image.blocks[0].flag, 0x00)
		XCTAssertEqual(image.blocks[0].payload, firstPayload)
		XCTAssertEqual(image.blocks[0].pauseAfterBlockCycles, 3_500_000)
		XCTAssertEqual(image.blocks[1].flag, 0xFF)
		XCTAssertEqual(image.blocks[1].payload, secondPayload)
		XCTAssertEqual(image.blocks[1].pauseAfterBlockCycles, 875_000)
	}

	func testTZXImageParsesTurboAndPureDataBlocks() throws {
		let turboData = Data([0xFF, 0x01, 0x02, 0xFC])
		let pureData = Data([0x80, 0x00])
		let tzxData = makeTzxImage(blocks: [
			makeTzxTurboDataBlock(
				data: turboData,
				pilotPulseCycles: 3_333,
				syncFirstPulseCycles: 500,
				syncSecondPulseCycles: 600,
				zeroBitPulseCycles: 700,
				oneBitPulseCycles: 1_400,
				pilotPulseCount: 128,
				usedBitsInLastByte: 8,
				pauseMilliseconds: 250
			),
			makeTzxPureDataBlock(
				data: pureData,
				zeroBitPulseCycles: 600,
				oneBitPulseCycles: 1_200,
				usedBitsInLastByte: 1,
				pauseMilliseconds: 100
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		XCTAssertEqual(image.blocks.count, 2)

		let turboBlock = image.blocks[0]
		XCTAssertEqual(turboBlock.signalKind, .data)
		XCTAssertEqual(turboBlock.signalBytes, turboData)
		XCTAssertEqual(turboBlock.pauseAfterBlockCycles, 875_000)
		XCTAssertFalse(turboBlock.supportsFastLoadTrap)
		XCTAssertEqual(turboBlock.dataTimings?.pilotPulseCycles, 3_333)
		XCTAssertEqual(turboBlock.dataTimings?.pilotPulseCount, 128)

		let pureDataBlock = image.blocks[1]
		XCTAssertEqual(pureDataBlock.signalKind, .data)
		XCTAssertEqual(pureDataBlock.signalBytes, pureData)
		XCTAssertEqual(pureDataBlock.dataTimings?.pilotPulseCount, 0)
		XCTAssertEqual(pureDataBlock.dataTimings?.usedBitsInLastByte, 1)
		XCTAssertEqual(pureDataBlock.pauseAfterBlockCycles, 350_000)
		XCTAssertFalse(pureDataBlock.supportsFastLoadTrap)
	}

	func testTZXImageResolvesControlFlowBlocks() throws {
		let calledPayload = Data([0x10])
		let mainPayload = Data([0x20])
		let finalPayload = Data([0x30])
		let loopPayload = Data([0x40])
		let tzxData = makeTzxImage(blocks: [
			makeTzxCallSequenceBlock(offsets: [2]),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: mainPayload, pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 2),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: calledPayload, pauseMilliseconds: 100),
			makeTzxReturnBlock(),
			makeTzxLoopStartBlock(repetitions: 2),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: loopPayload, pauseMilliseconds: 100),
			makeTzxLoopEndBlock(),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: finalPayload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(data: tzxData)
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(payloads, [calledPayload, mainPayload, loopPayload, loopPayload, finalPayload])
	}

	func testTZXImageResolvesSelectBlockUsingFirstOption() throws {
		let optionAPayload = Data([0xA1])
		let optionBPayload = Data([0xB2])
		let finalPayload = Data([0xF0])
		let tzxData = makeTzxImage(blocks: [
			makeTzxSelectBlock(options: [
				(relativeOffset: 1, description: "Option A"),
				(relativeOffset: 3, description: "Option B")
			]),
			makeTzxJumpBlock(relativeOffset: 4), // unreachable after select jump
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: optionAPayload, pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 2),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: optionBPayload, pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 0),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: finalPayload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(data: tzxData)
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(payloads, [optionAPayload, finalPayload])
	}

	func testTZXImageResolvesSelectBlockUsingConfiguredOptionIndex() throws {
		let optionAPayload = Data([0xA1])
		let optionBPayload = Data([0xB2])
		let finalPayload = Data([0xF0])
		let tzxData = makeTzxImage(blocks: [
			makeTzxSelectBlock(options: [
				(relativeOffset: 1, description: "Option A"),
				(relativeOffset: 3, description: "Option B")
			]),
			makeTzxJumpBlock(relativeOffset: 4), // unreachable after select jump
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: optionAPayload, pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 2),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: optionBPayload, pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 0),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: finalPayload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(
			data: tzxData,
			tzxParsingOptions: .init(selectChoicePolicy: .optionIndex(1))
		)
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(payloads, [optionBPayload, finalPayload])
	}

	func testTZXImageParsesEmulationInfoBlock() throws {
		let payload = Data([0x42])
		let tzxData = makeTzxImage(blocks: [
			makeTzxEmulationInfoBlock(),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: payload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(data: tzxData)
		let parsedPayloads = image.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(parsedPayloads, [payload])
	}

	func testTZXImageStopIf48KBlockContinuesWhenDisabled() throws {
		let firstPayload = Data([0x11])
		let secondPayload = Data([0x22])
		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: firstPayload, pauseMilliseconds: 100),
			makeTzxStopIf48KBlock(),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: secondPayload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(data: tzxData)
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(payloads, [firstPayload, secondPayload])
	}

	func testTZXImageStopIf48KBlockStopsWhenEnabled() throws {
		let firstPayload = Data([0x11])
		let secondPayload = Data([0x22])
		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: firstPayload, pauseMilliseconds: 100),
			makeTzxStopIf48KBlock(),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: secondPayload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(
			data: tzxData,
			tzxParsingOptions: .init(stopTapeIf48K: true)
		)
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(payloads, [firstPayload])
	}

	func testTZXImageRejectsStopIf48KBlockWithInvalidLength() {
		let invalidStopBlock = Data([0x2A, 0x01, 0x00, 0x00, 0x00])
		let tzxData = makeTzxImage(blocks: [invalidStopBlock])
		XCTAssertThrowsError(try ZXTapeImage(data: tzxData))
	}

	func testTZXImageRejectsMalformedSelectBlock() {
		let malformedSelectPayload = Data([
			0x01, // one option
			0x02, 0x00, // relative offset
			0x03, // description length
			0x41 // truncated text ("A" only)
		])
		let tzxData = makeTzxImage(blocks: [
			makeRawTzxLengthPrefixedBlock(id: 0x28, payload: malformedSelectPayload)
		])
		XCTAssertThrowsError(try ZXTapeImage(data: tzxData))
	}

	func testTZXImageRejectsOutOfRangeSelectChoicePolicy() {
		let tzxData = makeTzxImage(blocks: [
			makeTzxSelectBlock(options: [
				(relativeOffset: 1, description: "Option A"),
				(relativeOffset: 2, description: "Option B")
			]),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x11]), pauseMilliseconds: 100)
		])

		XCTAssertThrowsError(
			try ZXTapeImage(
				data: tzxData,
				tzxParsingOptions: .init(selectChoicePolicy: .optionIndex(2))
			)
		)
	}

	func testTZXImageParsesDirectRecordingBlock() throws {
		let samples = Data([0b1010_0000])
		let tzxData = makeTzxImage(blocks: [
			makeTzxDirectRecordingBlock(
				sampleCycles: 128,
				pauseMilliseconds: 250,
				usedBitsInLastByte: 4,
				samples: samples
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .directRecording)
		XCTAssertEqual(block.signalBytes, samples)
		XCTAssertEqual(block.directSampleCycles, 128)
		XCTAssertEqual(block.directUsedBitsInLastByte, 4)
		XCTAssertEqual(block.directSampleCount, 4)
		XCTAssertEqual(block.pauseAfterBlockCycles, 875_000)
		XCTAssertFalse(block.supportsFastLoadTrap)
	}

	func testTZXImageParsesCSWRecordingBlock() throws {
		let tzxData = makeTzxImage(blocks: [
			makeTzxCSWRecordingBlock(
				pauseMilliseconds: 250,
				sampleRate: 3_500_000,
				compressionType: 0x01,
				declaredPulseCount: 2,
				pulseData: Data([0x02, 0x04])
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .pulseSequence)
		XCTAssertEqual(block.pulseSequence, [2, 4])
		XCTAssertEqual(block.pauseAfterBlockCycles, 875_000)
		XCTAssertFalse(block.supportsFastLoadTrap)
	}

#if canImport(Compression)
	func testTZXImageParsesCSWRecordingBlockWithZRLECompression() throws {
		let rlePulses = Data([0x03, 0x05, 0x07])
		let compressed = try compressCSWZlibData(rlePulses)
		let tzxData = makeTzxImage(blocks: [
			makeTzxCSWRecordingBlock(
				pauseMilliseconds: 250,
				sampleRate: 3_500_000,
				compressionType: 0x02,
				declaredPulseCount: 3,
				pulseData: compressed
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .pulseSequence)
		XCTAssertEqual(block.pulseSequence, [3, 5, 7])
	}
#endif

	func testTZXImageSetSignalLevelAppliesToFollowingPlayableBlock() throws {
		let tzxData = makeTzxImage(blocks: [
			makeTzxSetSignalLevelBlock(high: true),
			makeTzxPureToneBlock(pulseCycles: 128, pulseCount: 4)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .tone)
		XCTAssertEqual(block.initialEarHigh, true)
	}

	func testTZXImageParsesGeneralizedDataBlockPilotStream() throws {
		let tzxData = makeTzxImage(blocks: [
			makeTzxGeneralizedDataBlock(
				pauseMilliseconds: 250,
				totalPilotSymbols: 1,
				maxPilotPulsesPerSymbol: 1,
				pilotSymbols: [(flags: 0x00, pulses: [500])],
				pilotRLE: [(symbol: 0, repetitions: 3)],
				totalDataSymbols: 0,
				maxDataPulsesPerSymbol: 0,
				dataSymbols: [],
				dataStream: Data()
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .eventSequence)
		XCTAssertEqual(block.signalEvents.count, 3)
		XCTAssertEqual(block.signalEvents.map(\.action), [.toggle, .toggle, .toggle])
		XCTAssertEqual(block.signalEvents.map(\.cycles), [500, 500, 500])
		XCTAssertEqual(block.pauseAfterBlockCycles, 875_000)
	}

	func testTZXImageParsesGeneralizedDataBlockDataStream() throws {
		let tzxData = makeTzxImage(blocks: [
			makeTzxGeneralizedDataBlock(
				pauseMilliseconds: 100,
				totalPilotSymbols: 0,
				maxPilotPulsesPerSymbol: 0,
				pilotSymbols: [],
				pilotRLE: [],
				totalDataSymbols: 4,
				maxDataPulsesPerSymbol: 1,
				dataSymbols: [
					(flags: 0x00, pulses: [400]),
					(flags: 0x00, pulses: [800])
				],
				dataStream: Data([0b0101_0000])
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .eventSequence)
		XCTAssertEqual(block.signalEvents.count, 4)
		XCTAssertEqual(block.signalEvents.map(\.action), [.toggle, .toggle, .toggle, .toggle])
		XCTAssertEqual(block.signalEvents.map(\.cycles), [400, 800, 400, 800])
		XCTAssertEqual(block.pauseAfterBlockCycles, 350_000)
	}

	func testTZXImageParsesGeneralizedDataBlockSameLevelMode() throws {
		let tzxData = makeTzxImage(blocks: [
			makeTzxGeneralizedDataBlock(
				pauseMilliseconds: 100,
				totalPilotSymbols: 2,
				maxPilotPulsesPerSymbol: 1,
				pilotSymbols: [
					(flags: 0x00, pulses: [400]),
					(flags: 0x01, pulses: [600])
				],
				pilotRLE: [
					(symbol: 0, repetitions: 1),
					(symbol: 1, repetitions: 1)
				],
				totalDataSymbols: 0,
				maxDataPulsesPerSymbol: 0,
				dataSymbols: [],
				dataStream: Data()
			)
		])

		let image = try ZXTapeImage(data: tzxData)
		let block = try XCTUnwrap(image.blocks.first)
		XCTAssertEqual(block.signalKind, .eventSequence)
		XCTAssertEqual(block.signalEvents.map(\.action), [.toggle, .keep])
		XCTAssertEqual(block.signalEvents.map(\.cycles), [400, 600])
	}

	func testTZXImageParsesGeneralizedDataBlockForceLowAndHighModes() throws {
		let lowData = makeTzxImage(blocks: [
			makeTzxGeneralizedDataBlock(
				pauseMilliseconds: 100,
				totalPilotSymbols: 1,
				maxPilotPulsesPerSymbol: 1,
				pilotSymbols: [(flags: 0x02, pulses: [300])],
				pilotRLE: [(symbol: 0, repetitions: 1)],
				totalDataSymbols: 0,
				maxDataPulsesPerSymbol: 0,
				dataSymbols: [],
				dataStream: Data()
			)
		])
		let lowImage = try ZXTapeImage(data: lowData)
		let lowBlock = try XCTUnwrap(lowImage.blocks.first)
		XCTAssertEqual(lowBlock.signalKind, .eventSequence)
		XCTAssertEqual(lowBlock.signalEvents.map(\.action), [.forceLow])
		XCTAssertEqual(lowBlock.signalEvents.map(\.cycles), [300])

		let highData = makeTzxImage(blocks: [
			makeTzxGeneralizedDataBlock(
				pauseMilliseconds: 100,
				totalPilotSymbols: 1,
				maxPilotPulsesPerSymbol: 1,
				pilotSymbols: [(flags: 0x03, pulses: [300])],
				pilotRLE: [(symbol: 0, repetitions: 1)],
				totalDataSymbols: 0,
				maxDataPulsesPerSymbol: 0,
				dataSymbols: [],
				dataStream: Data()
			)
		])
		let highImage = try ZXTapeImage(data: highData)
		let highBlock = try XCTUnwrap(highImage.blocks.first)
		XCTAssertEqual(highBlock.signalKind, .eventSequence)
		XCTAssertEqual(highBlock.signalEvents.map(\.action), [.forceHigh])
		XCTAssertEqual(highBlock.signalEvents.map(\.cycles), [300])
	}

	func testTZXImageRejectsUnsupportedBlockID() {
		var data = Data([0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A, 0x01, 0x14])
		data.append(0x99)
		XCTAssertThrowsError(try ZXTapeImage(data: data))
	}

	func testSpectrumTapeSignalConsumesToneBlockBeforeDataBlock() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		let tzxData = makeTzxImage(blocks: [
			makeTzxPureToneBlock(pulseCycles: 8, pulseCount: 4),
			makeTzxPureDataBlock(
				data: Data(repeating: 0xFF, count: 32),
				zeroBitPulseCycles: 3_000,
				oneBitPulseCycles: 3_000,
				usedBitsInLastByte: 8,
				pauseMilliseconds: 1_000
			)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		XCTAssertEqual(machine.remainingTapeBlocks, 2)
		for _ in 0..<16 {
			_ = try machine.step(cycleBudget: 32)
		}

		XCTAssertEqual(machine.remainingTapeBlocks, 1)
	}

	func testSpectrumDirectRecordingBlockDrivesEarLevel() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		let tzxData = makeTzxImage(blocks: [
			makeTzxDirectRecordingBlock(
				sampleCycles: 64,
				pauseMilliseconds: 0,
				usedBitsInLastByte: 2,
				samples: Data([0b1000_0000])
			)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		var observedEarStates = Set<UInt8>()
		for _ in 0..<4 {
			_ = try machine.step(cycleBudget: 32)
			observedEarStates.insert(machine.ports.read(0x00FE) & 0x40)
		}

		XCTAssertEqual(observedEarStates, [0x00, 0x40])
	}

	func testTapeSignalPlayerEventSequenceActionsDriveExpectedEarLevels() {
		var player = ZXTapeSignalPlayer()
		let block = ZXTapeBlock.eventSequenceBlock(events: [
			.init(action: .toggle, cycles: 4),
			.init(action: .keep, cycles: 4),
			.init(action: .forceHigh, cycles: 4),
			.init(action: .forceLow, cycles: 4)
		])

		// Prime first event (toggle from low -> high).
		let initial = player.advance(cycles: 0, currentBlock: block)
		XCTAssertTrue(initial.earHigh)
		XCTAssertFalse(initial.blockCompleted)

		_ = player.advance(cycles: 4, currentBlock: block) // finish toggle event
		let afterKeep = player.advance(cycles: 0, currentBlock: block)
		XCTAssertTrue(afterKeep.earHigh)

		_ = player.advance(cycles: 4, currentBlock: block) // finish keep event
		let afterForceHigh = player.advance(cycles: 0, currentBlock: block)
		XCTAssertTrue(afterForceHigh.earHigh)

		_ = player.advance(cycles: 4, currentBlock: block) // finish force-high event
		let afterForceLow = player.advance(cycles: 0, currentBlock: block)
		XCTAssertFalse(afterForceLow.earHigh)

		let completed = player.advance(cycles: 4, currentBlock: block)
		XCTAssertTrue(completed.blockCompleted)
	}

	func testSpectrumGeneralizedEventSequenceTransitionsEarAcrossSteps() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		let tzxData = makeTzxImage(blocks: [
			makeTzxGeneralizedDataBlock(
				pauseMilliseconds: 0,
				totalPilotSymbols: 3,
				maxPilotPulsesPerSymbol: 1,
				pilotSymbols: [
					(flags: 0x00, pulses: [64]), // toggle
					(flags: 0x02, pulses: [64]), // force low
					(flags: 0x03, pulses: [64])  // force high
				],
				pilotRLE: [
					(symbol: 0, repetitions: 1),
					(symbol: 1, repetitions: 1),
					(symbol: 2, repetitions: 1)
				],
				totalDataSymbols: 0,
				maxDataPulsesPerSymbol: 0,
				dataSymbols: [],
				dataStream: Data()
			)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		var observed: [UInt8] = []
		for _ in 0..<4 {
			_ = try machine.step(cycleBudget: 32)
			observed.append(machine.ports.read(0x00FE) & 0x40)
		}

		XCTAssertEqual(observed, [0x40, 0x00, 0x00, 0x40])
	}

	func testSpectrumTapeSignalTogglesEarBitWhileTapeInserted() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let tzxData = makeTzxImage(blocks: [
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 16)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		var observedEarStates = Set<UInt8>()
		for _ in 0..<512 {
			_ = try machine.step(cycleBudget: 32)
			observedEarStates.insert(machine.ports.read(0x00FE) & 0x40)
			if observedEarStates.count > 1 {
				break
			}
		}

		XCTAssertEqual(observedEarStates, [0x00, 0x40])
	}

	func testSpectrumSetSignalLevelControlsInitialPlaybackPolarity() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let tzxData = makeTzxImage(blocks: [
			makeTzxSetSignalLevelBlock(high: true),
			makeTzxPureToneBlock(pulseCycles: 128, pulseCount: 1)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		_ = try machine.step(cycleBudget: 8)
		XCTAssertEqual(machine.ports.read(0x00FE) & 0x40, 0x40)
	}

	func testSpectrumPlaybackStartsWithLowSignalLevelByDefault() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let tzxData = makeTzxImage(blocks: [
			makeTzxPureToneBlock(pulseCycles: 128, pulseCount: 1)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		_ = try machine.step(cycleBudget: 8)
		XCTAssertEqual(machine.ports.read(0x00FE) & 0x40, 0x00)
	}

	func testSpectrumPauseBlockForcesEarLow() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let tzxData = makeTzxImage(blocks: [
			makeTzxSetSignalLevelBlock(high: true),
			makeTzxPauseBlock(pauseMilliseconds: 5)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		_ = try machine.step(cycleBudget: 32)
		XCTAssertEqual(machine.ports.read(0x00FE) & 0x40, 0x00)
	}

	func testSpectrumInsertTapeAppliesStopIf48KByModel() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024),
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])
		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x10]), pauseMilliseconds: 100),
			makeTzxStopIf48KBlock(),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x20]), pauseMilliseconds: 100)
		])

		let machine48 = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		try machine48.insertTape(data: tzxData)
		XCTAssertEqual(machine48.remainingTapeBlocks, 1)

		let machine128 = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		try machine128.insertTape(data: tzxData)
		XCTAssertEqual(machine128.remainingTapeBlocks, 2)
	}

	func testSpectrumInsertTapeUsesConfiguredSelectChoicePolicy() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let tzxData = makeTzxImage(blocks: [
			makeTzxSelectBlock(options: [
				(relativeOffset: 1, description: "Option A"),
				(relativeOffset: 3, description: "Option B")
			]),
			makeTzxJumpBlock(relativeOffset: 4), // unreachable after select jump
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0xA1]), pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 2),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0xB2]), pauseMilliseconds: 100),
			makeTzxJumpBlock(relativeOffset: 0),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0xF0]), pauseMilliseconds: 100)
		])

		let machine = try ZXSpectrum(
			model: .spectrum48K,
			romProvider: provider,
			tzxSelectChoicePolicy: .optionIndex(1)
		)
		try machine.insertTape(data: tzxData)

		let tape = try XCTUnwrap(machine.makeTapeImage())
		let payloads = tape.blocks.filter(\.supportsFastLoadTrap).map(\.payload)
		XCTAssertEqual(payloads, [Data([0xB2]), Data([0xF0])])
	}

	func testSpectrumFastTapeLoadTrapLoadsData() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let payload = Data([0xAA, 0xBB, 0xCC, 0xDD])
		let tapeData = makeTapBlock(flag: 0xFF, payload: payload)
		try machine.insertTape(data: tapeData)

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0xFF,
				destinationAddress: 0x9000,
				requestedLength: UInt16(payload.count),
				carrySet: true
			)
		)
		machine.memory.write(value: UInt16(0x1234), to: 0x8000)

		let result = try machine.step(cycleBudget: 64)
		let trapContext = machine.processor.makeTrapContext()
		let tapeDiag = machine.tapeDiagnostics

		XCTAssertEqual(result.cyclesExecuted, 64)
		XCTAssertEqual(machine.processor.registers.PC.value, 0x1234)
		XCTAssertTrue(trapContext.carrySet)
		XCTAssertEqual(trapContext.requestedLength, 0x0000)
		XCTAssertEqual(machine.remainingTapeBlocks, 0)
		XCTAssertEqual(tapeDiag.fastLoadTrapHits, 1)
		XCTAssertEqual(tapeDiag.fastLoadTrapConsumedBlocks, 1)
		XCTAssertEqual(tapeDiag.fastLoadTrapSuccessfulBlocks, 1)
		XCTAssertEqual(tapeDiag.fastSaveTrapHits, 0)
		XCTAssertEqual(tapeDiag.lastTrapProgramCounter, 0x0556)
		XCTAssertEqual(tapeDiag.lastTransferredBytes, UInt16(payload.count))
		for index in payload.indices {
			XCTAssertEqual(machine.memory.read(0x9000 + UInt16(index)), payload[index])
		}
	}

	func testSpectrumFastTapeLoadTrapSupportsROMLoadCallSite() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let payload = Data([0x11, 0x22, 0x33, 0x44])
		let tapeData = makeTapBlock(flag: 0xFF, payload: payload)
		try machine.insertTape(data: tapeData)

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0802,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA000,
				requestedLength: UInt16(payload.count),
				carrySet: true
			)
		)

		let result = try machine.step(cycleBudget: 64)

		XCTAssertEqual(result.cyclesExecuted, 64)
		XCTAssertEqual(machine.processor.registers.PC.value, 0x0805)
		XCTAssertEqual(machine.processor.registers.SP.value, 0x9000)
		XCTAssertEqual(machine.remainingTapeBlocks, 0)
		for index in payload.indices {
			XCTAssertEqual(machine.memory.read(0xA000 + UInt16(index)), payload[index])
		}
	}

	func testSpectrumFastTapeLoadTrapLoadsDataFromTZXImage() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let payload = Data([0x55, 0x66, 0x77, 0x88])
		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: payload, pauseMilliseconds: 1_000)
		])
		try machine.insertTape(data: tzxData)

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: UInt16(payload.count),
				carrySet: true
			)
		)
		machine.memory.write(value: UInt16(0x4242), to: 0x9000)

		_ = try machine.step(cycleBudget: 64)

		XCTAssertEqual(machine.processor.registers.PC.value, 0x4242)
		XCTAssertEqual(machine.remainingTapeBlocks, 0)
		for index in payload.indices {
			XCTAssertEqual(machine.memory.read(0xA200 + UInt16(index)), payload[index])
		}
	}

	func testSpectrumFastTapeLoadTrapArmsPlaybackForFollowingNonFastBlock() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let fastPayload = Data([0x12, 0x34, 0x56, 0x78])
		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: fastPayload, pauseMilliseconds: 1_000),
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 16)
		])
		try machine.insertTape(data: tzxData)

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: UInt16(fastPayload.count),
				carrySet: true
			)
		)
		machine.memory.write(value: UInt16(0xA123), to: 0x9000)

		_ = try machine.step(cycleBudget: 64)
		XCTAssertEqual(machine.processor.registers.PC.value, 0xA123)
		XCTAssertEqual(machine.remainingTapeBlocks, 1)

		var observedEarStates = Set<UInt8>()
		for _ in 0..<256 {
			_ = try machine.step(cycleBudget: 32)
			observedEarStates.insert(machine.ports.read(0x00FE) & 0x40)
			if observedEarStates.count > 1 {
				break
			}
		}

		XCTAssertEqual(observedEarStates, [0x00, 0x40])
	}

	func testSpectrumAutomaticFastTapeTrapPolicyUsesTrapsForFastCompatibleTape() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .automatic

		let payload = Data([0xC0, 0xDE, 0xF0, 0x0D])
		try machine.insertTape(data: makeTapBlock(flag: 0xFF, payload: payload))

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0802,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: UInt16(payload.count),
				carrySet: true
			)
		)
		machine.memory.write(value: UInt16(0x9ABC), to: 0x9000)

		_ = try machine.step(cycleBudget: 64)

		XCTAssertEqual(machine.processor.registers.PC.value, 0x0805)
		XCTAssertEqual(machine.remainingTapeBlocks, 0)
		XCTAssertEqual(machine.tapeDiagnostics.fastLoadTrapHits, 1)
	}

	func testSpectrumAutomaticFastTapeTrapPolicySkipsEntryTrapFromRAMCaller() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .automatic

		let payload = Data([0xAA, 0xBB, 0xCC, 0xDD])
		try machine.insertTape(data: makeTapBlock(flag: 0xFF, payload: payload))

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: UInt16(payload.count),
				carrySet: true
			)
		)
		// Simulate a caller in RAM/custom loader code.
		machine.memory.write(value: UInt16(0x8003), to: 0x9000)

		_ = try machine.step(cycleBudget: 64)

		XCTAssertEqual(machine.tapeDiagnostics.fastLoadTrapHits, 0)
		XCTAssertEqual(machine.remainingTapeBlocks, 1)
	}

	func testSpectrumAutomaticFastTapeTrapPolicyDisablesTrapsForMixedTape() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .automatic

		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x01]), pauseMilliseconds: 1_000),
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 16)
		])
		try machine.insertTape(data: tzxData)

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: 1,
				carrySet: true
			)
		)
		machine.memory.write(value: UInt16(0xA123), to: 0x9000)

		_ = try machine.step(cycleBudget: 64)

		XCTAssertEqual(machine.tapeDiagnostics.fastLoadTrapHits, 0)
		XCTAssertNotEqual(machine.processor.registers.PC.value, 0xA123)
		XCTAssertEqual(machine.remainingTapeBlocks, 2)
	}

	func testSpectrumStandardBlockPlaysViaSignalPathWhenFastTrapsDisabled() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .disabled

		let tzxData = makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x01]), pauseMilliseconds: 1_000)
		])
		try machine.insertTape(data: tzxData)
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: 1,
				carrySet: true
			)
		)

		var observedEarStates = Set<UInt8>()
		for _ in 0..<512 {
			_ = try machine.step(cycleBudget: 32)
			observedEarStates.insert(machine.ports.read(0x00FE) & 0x40)
			if observedEarStates.count > 1 {
				break
			}
		}

		XCTAssertEqual(observedEarStates, [0x00, 0x40])
		XCTAssertEqual(machine.remainingTapeBlocks, 1)
		XCTAssertEqual(machine.tapeDiagnostics.fastLoadTrapHits, 0)
	}

	func testSpectrumSignalPlaybackStartsFromULAReadActivityWithoutTrapPC() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: makeInAFeLoopROM()
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .disabled

		let tzxData = makeTzxImage(blocks: [
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 16)
		])
		try machine.insertTape(data: tzxData)

		for _ in 0..<512 {
			_ = try machine.step(cycleBudget: 16)
			if machine.remainingTapeBlocks == 0 {
				break
			}
		}

		XCTAssertEqual(machine.remainingTapeBlocks, 0)
	}

	func testSpectrumFastTapeSaveTrapCapturesDataBlock() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let payload = Data([0xDE, 0xAD, 0xBE, 0xEF])
		for (offset, byte) in payload.enumerated() {
			machine.memory.write(0xA000 + UInt16(offset), byte)
		}

		machine.processor.installTrapContext(
			.init(
				programCounter: 0x04C2,
				stackPointer: 0x8100,
				expectedFlag: 0xFF,
				destinationAddress: 0xA000,
				requestedLength: UInt16(payload.count),
				carrySet: true
			)
		)
		machine.memory.write(value: UInt16(0x2222), to: 0x8100)

		let result = try machine.step(cycleBudget: 64)
		let tapeDiag = machine.tapeDiagnostics

		XCTAssertEqual(result.cyclesExecuted, 64)
		XCTAssertEqual(machine.processor.registers.PC.value, 0x2222)
		XCTAssertEqual(machine.remainingTapeBlocks, 1)
		XCTAssertEqual(tapeDiag.fastLoadTrapHits, 0)
		XCTAssertEqual(tapeDiag.fastSaveTrapHits, 1)
		XCTAssertEqual(tapeDiag.lastTrapProgramCounter, 0x04C2)
		XCTAssertEqual(tapeDiag.lastTransferredBytes, UInt16(payload.count))

		let tape = try XCTUnwrap(machine.makeTapeImage())
		XCTAssertEqual(tape.blocks.count, 1)
		XCTAssertEqual(tape.blocks[0].flag, 0xFF)
		XCTAssertEqual(tape.blocks[0].payload, payload)

		let encoded = try XCTUnwrap(machine.makeTapeData())
		let decoded = try ZXTapeImage(data: encoded)
		XCTAssertEqual(decoded.blocks.first?.payload, payload)
	}

	func testSpectrumSnapshotRoundTripRestoresRuntimeState() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let tapePayload = Data([0x10, 0x20, 0x30])
		try machine.insertTape(data: makeTapBlock(flag: 0xFF, payload: tapePayload))

		_ = try machine.step(cycleBudget: Model.spectrum48K.cyclesPerFrame)
		machine.keyDown(.a) // queued, not yet applied
		let checkpointBefore = MachineCheckpoint(
			totalCycles: machine.totalCycles,
			programCounter: machine.processor.registers.PC.value,
			stackPointer: machine.processor.registers.SP.value,
			af: machine.processor.registers.AF.value,
			bc: machine.processor.registers.BC.value,
			de: machine.processor.registers.DE.value,
			hl: machine.processor.registers.HL.value,
			ix: machine.processor.registers.IX.value,
			iy: machine.processor.registers.IY.value,
			borderColor: machine.borderColor,
			memoryHash: hashMemory(of: machine)
		)
		let snapshot = machine.makeSnapshot()

		_ = machine.consumeFrameIfReady()
		_ = machine.consumeAudioIfReady()
		machine.clearAllKeys()
		machine.ejectTape()
		_ = try machine.step(cycleBudget: 8)
		machine.reset()

		try machine.restore(snapshot: snapshot)
		let checkpointAfter = MachineCheckpoint(
			totalCycles: machine.totalCycles,
			programCounter: machine.processor.registers.PC.value,
			stackPointer: machine.processor.registers.SP.value,
			af: machine.processor.registers.AF.value,
			bc: machine.processor.registers.BC.value,
			de: machine.processor.registers.DE.value,
			hl: machine.processor.registers.HL.value,
			ix: machine.processor.registers.IX.value,
			iy: machine.processor.registers.IY.value,
			borderColor: machine.borderColor,
			memoryHash: hashMemory(of: machine)
		)

		XCTAssertEqual(checkpointAfter, checkpointBefore)
		let expectedRemainingBlocks = max(0, snapshot.tapeDeckSnapshot.blocks.count - snapshot.tapeDeckSnapshot.index)
		XCTAssertEqual(machine.remainingTapeBlocks, expectedRemainingBlocks)
		XCTAssertEqual(machine.makeTapeImage()?.blocks.first?.payload, snapshot.tapeDeckSnapshot.blocks.first?.payload)

		let restoredFrame = machine.consumeFrameIfReady()
		let restoredAudio = machine.consumeAudioIfReady()
		XCTAssertEqual(restoredFrame?.timestampCycles, snapshot.pendingFrame?.timestampCycles)
		XCTAssertEqual(restoredAudio?.timestampCycles, snapshot.pendingAudio?.timestampCycles)
		XCTAssertEqual(restoredAudio?.samples.count, snapshot.pendingAudio?.samples.count)

		let beforeStep = machine.ports.read(0xFDFE)
		XCTAssertEqual(beforeStep & 0x01, 0x01)
		_ = try machine.step(cycleBudget: 4)
		let afterStep = machine.ports.read(0xFDFE)
		XCTAssertEqual(afterStep & 0x01, 0x00)
	}

	func testSpectrumSnapshotBinaryPropertyListRoundTripRestoresState() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		try machine.insertTape(data: makeTapBlock(flag: 0xFF, payload: Data([0xDE, 0xAD, 0xBE])))
		machine.ports.write(0x00FE, 0x03)
		_ = try machine.step(cycleBudget: Model.spectrum48K.cyclesPerFrame)
		machine.keyDown(.enter)

		let expected = MachineCheckpoint(
			totalCycles: machine.totalCycles,
			programCounter: machine.processor.registers.PC.value,
			stackPointer: machine.processor.registers.SP.value,
			af: machine.processor.registers.AF.value,
			bc: machine.processor.registers.BC.value,
			de: machine.processor.registers.DE.value,
			hl: machine.processor.registers.HL.value,
			ix: machine.processor.registers.IX.value,
			iy: machine.processor.registers.IY.value,
			borderColor: machine.borderColor,
			memoryHash: hashMemory(of: machine)
		)
		let expectedBlocks = machine.remainingTapeBlocks

		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary
		let encoded = try encoder.encode(machine.makeSnapshot())

		let decoded = try PropertyListDecoder().decode(ZXSpectrum.Snapshot.self, from: encoded)
		let restoredMachine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		try restoredMachine.restore(snapshot: decoded)

		let restored = MachineCheckpoint(
			totalCycles: restoredMachine.totalCycles,
			programCounter: restoredMachine.processor.registers.PC.value,
			stackPointer: restoredMachine.processor.registers.SP.value,
			af: restoredMachine.processor.registers.AF.value,
			bc: restoredMachine.processor.registers.BC.value,
			de: restoredMachine.processor.registers.DE.value,
			hl: restoredMachine.processor.registers.HL.value,
			ix: restoredMachine.processor.registers.IX.value,
			iy: restoredMachine.processor.registers.IY.value,
			borderColor: restoredMachine.borderColor,
			memoryHash: hashMemory(of: restoredMachine)
		)

		XCTAssertEqual(restored, expected)
		XCTAssertEqual(restoredMachine.remainingTapeBlocks, expectedBlocks)
		let beforeStep = restoredMachine.ports.read(0xBFFE)
		XCTAssertEqual(beforeStep & 0x01, 0x01)
		_ = try restoredMachine.step(cycleBudget: 4)
		let afterStep = restoredMachine.ports.read(0xBFFE)
		XCTAssertEqual(afterStep & 0x01, 0x00)
	}

	func testSpectrumSnapshotRoundTripRestoresHostClockPhase() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		for _ in 0..<7 {
			_ = machine.nextHostFrameCycleBudget60Hz()
		}
		let snapshot = machine.makeSnapshot()
		let expectedNextBudget = machine.nextHostFrameCycleBudget60Hz()

		let restored = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		try restored.restore(snapshot: snapshot)

		XCTAssertEqual(restored.nextHostFrameCycleBudget60Hz(), expectedNextBudget)
	}

	func testSpectrumHost60HzSteppingAccumulatesExactCpuSecondForNOPWorkload() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024),
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])

		let machine16 = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		var total16 = 0
		for _ in 0..<60 {
			let result = try machine16.stepHostFrame60Hz()
			total16 += result.cyclesExecuted
		}
		XCTAssertEqual(total16, Model.spectrum16K.cpuClockHz)
		XCTAssertEqual(machine16.totalCycles, UInt64(Model.spectrum16K.cpuClockHz))

		let machine128 = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		var total128 = 0
		for _ in 0..<60 {
			let result = try machine128.stepHostFrame60Hz()
			total128 += result.cyclesExecuted
		}
		XCTAssertEqual(total128, Model.spectrum128k.cpuClockHz)
		XCTAssertEqual(machine128.totalCycles, UInt64(Model.spectrum128k.cpuClockHz))
	}

	func testSpectrumSnapshotRoundTripRestoresHostStepDebtState() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)

		for _ in 0..<5 {
			_ = try machine.stepHostFrame60Hz()
		}
		let snapshot = machine.makeSnapshot()

		let restored = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		try restored.restore(snapshot: snapshot)

		for _ in 0..<20 {
			let lhs = try machine.stepHostFrame60Hz()
			let rhs = try restored.stepHostFrame60Hz()
			XCTAssertEqual(lhs, rhs)
		}
	}

	func testSpectrum128SnapshotRestoresPagingStateAndLock() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum128k: Data(repeating: 0x00, count: 32 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		var memory = try XCTUnwrap(machine.memory as? ZXMemoryBus128)

		memory.applyPaging(value: 0x03)
		memory.write(0xC000, 0xAA)
		memory.applyPaging(value: 0x04)
		memory.write(0xC000, 0xBB)
		memory.applyPaging(value: 0x23) // Select bank 3 and lock paging.
		machine.memory = memory

		let snapshot = machine.makeSnapshot()
		machine.reset()

		try machine.restore(snapshot: snapshot)
		var restored = try XCTUnwrap(machine.memory as? ZXMemoryBus128)
		XCTAssertEqual(restored.read(0xC000), 0xAA)

		restored.applyPaging(value: 0x04) // Should have no effect while locked.
		XCTAssertEqual(restored.read(0xC000), 0xAA)
	}

	func testSpectrumRestoreRejectsMismatchedModelSnapshot() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum16K: Data(repeating: 0x00, count: 16 * 1024),
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])

		let source = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		let snapshot = source.makeSnapshot()

		let target = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		XCTAssertThrowsError(try target.restore(snapshot: snapshot)) { error in
			guard case ZXError.invalidSnapshot = error else {
				return XCTFail("Expected invalidSnapshot error, got \(error)")
			}
		}
	}

	func testSpectrum48BuiltInROMRunIsDeterministic() throws {
		let first = try runDeterministicScenario(model: .spectrum48K, hostFrames: 120)
		let second = try runDeterministicScenario(model: .spectrum48K, hostFrames: 120)
		XCTAssertEqual(first, second)
	}

	func testSpectrum16BuiltInROMRunIsDeterministic() throws {
		let first = try runDeterministicScenario(model: .spectrum16K, hostFrames: 120)
		let second = try runDeterministicScenario(model: .spectrum16K, hostFrames: 120)
		XCTAssertEqual(first, second)
	}

	func testSpectrumROMKeyboardLoadCommandTriggersTapeTrap() throws {
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: BundleROMProvider())
		let tapeData = makeTapBlock(flag: 0x00, payload: Data(repeating: 0x00, count: 17))
			+ makeTapBlock(flag: 0xFF, payload: Data([0x00]))
		try machine.insertTape(data: tapeData)

		try stepHostFrames(500, machine: machine)
		try pressKey(.j, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressKey(.space, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)

		XCTAssertEqual(machine.memory.read(0x5CCB), 0x80)
		XCTAssertEqual(machine.memory.read(0x5CCC), 0xEF)
		XCTAssertEqual(machine.memory.read(0x5CCD), 0x20)
		XCTAssertEqual(machine.memory.read(0x5CCE), 0x22)
		XCTAssertEqual(machine.memory.read(0x5CCF), 0x22)
		XCTAssertEqual(machine.memory.read(0x5CD0), 0x0D)

		machine.keyDown(.enter)
		try stepHostFrames(2, machine: machine)
		machine.keyUp(.enter)
		try stepHostFrames(900, machine: machine)

		XCTAssertGreaterThan(machine.tapeDiagnostics.fastLoadTrapHits, 0)
		XCTAssertLessThan(machine.remainingTapeBlocks, 2)
	}

	func testSpectrum128ROMKeyboardLoadCommandTriggersTapeTrap() throws {
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: BundleROMProvider())
		try machine.insertTape(data: try loadBaselineTapFixtureData())

		try stepHostFrames(500, machine: machine)
		try pressKey(.j, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressKey(.space, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)

		machine.keyDown(.enter)
		try stepHostFrames(2, machine: machine)
		machine.keyUp(.enter)
		try stepHostFrames(900, machine: machine)

		let diagnostics = machine.tapeDiagnostics
		XCTAssertEqual(machine.remainingTapeBlocks, 0)
		XCTAssertEqual(diagnostics.fastLoadTrapConsumedBlocks, 2)
		XCTAssertEqual(diagnostics.fastLoadTrapSuccessfulBlocks, 2)
	}

	func testTapeRegressionMatrix128KBaselineAutoloadMilestones() throws {
		let machine = try ZXSpectrum(model: .spectrum128k, romProvider: BundleROMProvider())
		try machine.insertTape(data: try loadBaselineTapFixtureData())

		try stepHostFrames(500, machine: machine)
		try pressKey(.j, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressKey(.space, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)
		machine.keyDown(.enter)
		try stepHostFrames(2, machine: machine)
		machine.keyUp(.enter)

		let observations = try captureTapeMilestones(
			machine: machine,
			hostFrames: [300, 600, 900]
		)

		// Hashes re-baselined 2026-12-06 after fixing Z80 timing (LD (nn),HL,
		// LD HL,(nn), RET) and the INC half-carry flag, confirmed by Fuse.
		// The tape still loads fully (all blocks consumed, 2 fast-load hits).
		assertTapeMilestones(
			observations,
			expected: [
				300: .init(checkpointHash: "45798D64EAD01FB9", remainingBlocks: 0, fastLoadTrapHits: 2, fastSaveTrapHits: 0),
				600: .init(checkpointHash: "6253DF5C3215D0C0", remainingBlocks: 0, fastLoadTrapHits: 2, fastSaveTrapHits: 0),
				900: .init(checkpointHash: "7BD7029617BB5F23", remainingBlocks: 0, fastLoadTrapHits: 2, fastSaveTrapHits: 0)
			]
		)
	}

	func testTapeRegressionMatrixROMLoaderTAPMilestones() throws {
		var rom = Data(repeating: 0x00, count: 16 * 1024)
		// After fast-load trap returns to 0x0805, hold execution on a stable ROM loop.
		rom[0x0805] = 0xC3 // JP 0x0805
		rom[0x0806] = 0x05
		rom[0x0807] = 0x08
		let provider = StaticROMProvider(roms: [
			.spectrum48K: rom
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .enabled
		try machine.insertTape(data: makeTapBlock(flag: 0xFF, payload: Data([0x10, 0x20, 0x30, 0x40])))
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0802,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: 4,
				carrySet: true
			)
		)

		let observations = try captureTapeMilestones(
			machine: machine,
			hostFrames: [1, 4, 16]
		)

		assertTapeMilestones(
			observations,
			expected: [
				1: .init(checkpointHash: "7810268CE9DF1C50", remainingBlocks: 0, fastLoadTrapHits: 1, fastSaveTrapHits: 0),
				4: .init(checkpointHash: "1F8AFF0F454F5359", remainingBlocks: 0, fastLoadTrapHits: 1, fastSaveTrapHits: 0),
				16: .init(checkpointHash: "BDC47B661D035F7C", remainingBlocks: 0, fastLoadTrapHits: 1, fastSaveTrapHits: 0)
			]
		)
	}

	func testTapeRegressionMatrixAutomaticMixedTZXMilestones() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .automatic
		try machine.insertTape(data: makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x01]), pauseMilliseconds: 1),
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 16)
		]))
		machine.processor.installTrapContext(
			.init(
				programCounter: 0x0802,
				stackPointer: 0x9000,
				expectedFlag: 0xFF,
				destinationAddress: 0xA200,
				requestedLength: 1,
				carrySet: true
			)
		)

		let observations = try captureTapeMilestones(
			machine: machine,
			hostFrames: [1, 4, 16]
		)

		assertTapeMilestones(
			observations,
			expected: [
				1: .init(checkpointHash: "156CE5A0B45473A9", remainingBlocks: 2, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				4: .init(checkpointHash: "FAA676844C165AB3", remainingBlocks: 2, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				16: .init(checkpointHash: "022EA145924DF8FE", remainingBlocks: 2, fastLoadTrapHits: 0, fastSaveTrapHits: 0)
			]
		)
	}

	func testTapeRegressionMatrixTurboSignalTZXMilestones() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: makeInAFeLoopROM()
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .automatic
		try machine.insertTape(data: makeTzxImage(blocks: [
			makeTzxTurboDataBlock(
				data: Data([0xFF, 0x7F, 0x80]),
				pilotPulseCycles: 8,
				syncFirstPulseCycles: 8,
				syncSecondPulseCycles: 8,
				zeroBitPulseCycles: 8,
				oneBitPulseCycles: 8,
				pilotPulseCount: 2,
				usedBitsInLastByte: 8,
				pauseMilliseconds: 1
			)
		]))

		let observations = try captureTapeMilestones(
			machine: machine,
			hostFrames: [1, 2, 8]
		)

		assertTapeMilestones(
			observations,
			expected: [
				1: .init(checkpointHash: "9C8971CDE3377A72", remainingBlocks: 0, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				2: .init(checkpointHash: "B809100F117EB754", remainingBlocks: 0, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				8: .init(checkpointHash: "552AA5E7F3163AEA", remainingBlocks: 0, fastLoadTrapHits: 0, fastSaveTrapHits: 0)
			]
		)
	}

	func testTapeRegressionMatrixRejectsMalformedTapeFixture() {
		let malformed = Data([0x10, 0xE8, 0x03, 0x04, 0x00, 0x00, 0x01]) // truncated standard-speed payload
		XCTAssertThrowsError(try ZXTapeImage(data: malformed))
	}

	func testTapeRegressionMatrixExternalDizzyTZXMilestones() throws {
		let shouldRun = ProcessInfo.processInfo.environment["ZXSWIFT_RUN_EXTERNAL_TAPE_MATRIX"] == "1"
		guard shouldRun else {
			throw XCTSkip("Set ZXSWIFT_RUN_EXTERNAL_TAPE_MATRIX=1 to run external fixture matrix tests.")
		}

		let explicitPath = ProcessInfo.processInfo.environment["ZXSWIFT_DIZZY_TZX_PATH"]
		let fallbackPath = "/path/to/Dizzy.tzx"
		let path = explicitPath ?? fallbackPath
		guard FileManager.default.fileExists(atPath: path) else {
			throw XCTSkip("External fixture not found at \(path)")
		}

		let tapeData = try Data(contentsOf: URL(fileURLWithPath: path))
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: BundleROMProvider())
		machine.fastTapeTrapPolicy = .automatic
		try machine.insertTape(data: tapeData)

		try stepHostFrames(500, machine: machine)
		try pressKey(.j, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressKey(.space, holdFrames: 12, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)
		try pressChord([.symbolShift, .p], holdFrames: 24, releaseFrames: 180, machine: machine)
		machine.keyDown(.enter)
		try stepHostFrames(2, machine: machine)
		machine.keyUp(.enter)

		let observations = try captureTapeMilestones(
			machine: machine,
			hostFrames: [900, 1500, 2200]
		)

		assertTapeMilestones(
			observations,
			expected: [
				900: .init(checkpointHash: "881239515DD58CCA", remainingBlocks: 2, fastLoadTrapHits: 4, fastSaveTrapHits: 0),
				1500: .init(checkpointHash: "BB8082057BBD5F19", remainingBlocks: 2, fastLoadTrapHits: 4, fastSaveTrapHits: 0),
				2200: .init(checkpointHash: "61FB01AA75F8ED5C", remainingBlocks: 2, fastLoadTrapHits: 4, fastSaveTrapHits: 0)
			]
		)
	}

	private struct TapeMilestoneObservation: Equatable {
		let checkpointHash: String
		let remainingBlocks: Int
		let fastLoadTrapHits: UInt64
		let fastSaveTrapHits: UInt64
	}

	private func captureTapeMilestones(
		machine: ZXSpectrum,
		hostFrames: [Int]
	) throws -> [Int: TapeMilestoneObservation] {
		let targets = Array(Set(hostFrames)).sorted()
		guard let maxFrame = targets.last else {
			return [:]
		}

		var observations: [Int: TapeMilestoneObservation] = [:]
		var targetIndex = 0
		for frame in 1...maxFrame {
			_ = try machine.stepHostFrame60Hz()
			if targetIndex < targets.count, frame == targets[targetIndex] {
				let tapeDiagnostics = machine.tapeDiagnostics
				observations[frame] = TapeMilestoneObservation(
					checkpointHash: checkpointHash(of: machine),
					remainingBlocks: machine.remainingTapeBlocks,
					fastLoadTrapHits: tapeDiagnostics.fastLoadTrapHits,
					fastSaveTrapHits: tapeDiagnostics.fastSaveTrapHits
				)

				while targetIndex < targets.count, targets[targetIndex] == frame {
					targetIndex += 1
				}
			}
		}

		return observations
	}

	private func assertTapeMilestones(
		_ observations: [Int: TapeMilestoneObservation],
		expected: [Int: TapeMilestoneObservation],
		file: StaticString = #filePath,
		line: UInt = #line
	) {
		let sortedFrames = Array(expected.keys).sorted()
		for frame in sortedFrames {
			guard let actual = observations[frame] else {
				XCTFail("Missing observation for frame \(frame)", file: file, line: line)
				continue
			}
			guard let expectedObservation = expected[frame] else {
				XCTFail("Missing expectation for frame \(frame)", file: file, line: line)
				continue
			}

			XCTAssertEqual(
				actual,
				expectedObservation,
				"Frame \(frame) mismatch. Actual=\(actual) Expected=\(expectedObservation)",
				file: file,
				line: line
			)
		}
	}

	private func checkpointHash(of machine: ZXSpectrum) -> String {
		var hash: UInt64 = 0xCBF29CE484222325

		func add(_ value: UInt8) {
			hash ^= UInt64(value)
			hash &*= 0x00000100000001B3
		}

		func add(_ value: UInt16) {
			add(UInt8(truncatingIfNeeded: value))
			add(UInt8(truncatingIfNeeded: value >> 8))
		}

		func add(_ value: UInt64) {
			for shift in stride(from: 0, through: 56, by: 8) {
				add(UInt8(truncatingIfNeeded: value >> UInt64(shift)))
			}
		}

		let registers = machine.processor.registers
		add(machine.totalCycles)
		add(registers.PC.value)
		add(registers.SP.value)
		add(registers.AF.value)
		add(registers.BC.value)
		add(registers.DE.value)
		add(registers.HL.value)
		add(registers.IX.value)
		add(registers.IY.value)
		add(machine.borderColor)
		add(UInt16(clamping: machine.remainingTapeBlocks))
		add(machine.tapeDiagnostics.fastLoadTrapHits)
		add(machine.tapeDiagnostics.fastSaveTrapHits)
		add(hashMemory(of: machine))

		return String(format: "%016llX", hash)
	}

	private func runDeterministicScenario(model: Model, hostFrames: Int) throws -> MachineCheckpoint {
		let machine = try ZXSpectrum(model: model, romProvider: BundleROMProvider())
		for _ in 0..<hostFrames {
			_ = try machine.stepHostFrame60Hz()
		}

		return MachineCheckpoint(
			totalCycles: machine.totalCycles,
			programCounter: machine.processor.registers.PC.value,
			stackPointer: machine.processor.registers.SP.value,
			af: machine.processor.registers.AF.value,
			bc: machine.processor.registers.BC.value,
			de: machine.processor.registers.DE.value,
			hl: machine.processor.registers.HL.value,
			ix: machine.processor.registers.IX.value,
			iy: machine.processor.registers.IY.value,
			borderColor: machine.borderColor,
			memoryHash: hashMemory(of: machine)
		)
	}

	private func makeRepeatedLDANNROM(address: UInt16, romSize: Int = 16 * 1024) -> Data {
		var rom = Data(repeating: 0x00, count: romSize)
		let instruction: [UInt8] = [0x3A, UInt8(address & 0x00FF), UInt8((address >> 8) & 0x00FF)] // LD A,(nn)
		var offset = 0
		while offset + instruction.count <= rom.count {
			rom.replaceSubrange(offset..<(offset + instruction.count), with: instruction)
			offset += instruction.count
		}
		return rom
	}

	private func loadBaselineTapFixtureData() throws -> Data {
		let root = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // Runtime
			.deletingLastPathComponent() // ZXSwiftTests
			.deletingLastPathComponent() // Tests
			.deletingLastPathComponent() // ZXSwift
		let url = root.appendingPathComponent("Fixtures/Tapes/baseline.tap")
		return try Data(contentsOf: url)
	}

	private func makeJumpROM(target: UInt16, romSize: Int) -> Data {
		var rom = Data(repeating: 0x00, count: romSize)
		rom[0] = 0xC3 // JP nn
		rom[1] = UInt8(target & 0x00FF)
		rom[2] = UInt8((target >> 8) & 0x00FF)
		return rom
	}

	private func makeInAFeLoopROM(romSize: Int = 16 * 1024) -> Data {
		var rom = Data(repeating: 0x00, count: romSize)
		rom[0] = 0xDB // IN A,(n)
		rom[1] = 0xFE
		rom[2] = 0xC3 // JP 0x0000
		rom[3] = 0x00
		rom[4] = 0x00
		return rom
	}

	private func makeAYOutputLoopROM(romSize: Int = 16 * 1024) -> Data {
		let program: [UInt8] = [
			// Select register 8 (channel A amplitude), write max level.
			0x01, 0xFD, 0xFF, // LD BC,0xFFFD
			0x3E, 0x08,       // LD A,0x08
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xBF, // LD BC,0xBFFD
			0x3E, 0x0F,       // LD A,0x0F
			0xED, 0x79,       // OUT (C),A
			// Set channel A tone period low/high.
			0x01, 0xFD, 0xFF, // LD BC,0xFFFD
			0x3E, 0x00,       // LD A,0x00
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xBF, // LD BC,0xBFFD
			0x3E, 0x20,       // LD A,0x20
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xFF, // LD BC,0xFFFD
			0x3E, 0x01,       // LD A,0x01
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xBF, // LD BC,0xBFFD
			0x3E, 0x00,       // LD A,0x00
			0xED, 0x79,       // OUT (C),A
			// Mixer register: enable tone A/noise A, disable B/C paths.
			0x01, 0xFD, 0xFF, // LD BC,0xFFFD
			0x3E, 0x07,       // LD A,0x07
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xBF, // LD BC,0xBFFD
			0x3E, 0x3E,       // LD A,0x3E
			0xED, 0x79,       // OUT (C),A
			// Infinite loop.
			0xC3, 0x00, 0x00 // JP 0x0000
		]
		var rom = Data(repeating: 0x00, count: romSize)
		rom.replaceSubrange(0..<min(program.count, rom.count), with: program.prefix(rom.count))
		return rom
	}

	private func configureAYTestTone(bus: inout ZXIOBus) {
		bus.write(0xFFFD, 0x07)
		bus.write(0xBFFD, 0x38) // enable only tone A
		bus.write(0xFFFD, 0x08)
		bus.write(0xBFFD, 0x0F) // channel A volume
		bus.write(0xFFFD, 0x00)
		bus.write(0xBFFD, 0x10) // tone A low period
		bus.write(0xFFFD, 0x01)
		bus.write(0xBFFD, 0x00) // tone A high period
	}

	private func captureAudioWindow(machine: ZXSpectrum, hostFrames: Int) throws -> [Int16] {
		var captured: [Int16] = []
		captured.reserveCapacity(hostFrames * 64)
		for _ in 0..<hostFrames {
			_ = try machine.stepHostFrame60Hz()
			let audio = try XCTUnwrap(machine.consumeAudioIfReady())
			captured.append(contentsOf: audio.samples.prefix(64))
		}
		return captured
	}

	private func load128HighBankProbeLoop(machine: ZXSpectrum) {
		// 0x8000: LD A,(0xC000)
		machine.memory.write(0x8000, 0x3A)
		machine.memory.write(0x8001, 0x00)
		machine.memory.write(0x8002, 0xC0)
		// 0x8003: JP 0x8000
		machine.memory.write(0x8003, 0xC3)
		machine.memory.write(0x8004, 0x00)
		machine.memory.write(0x8005, 0x80)
	}

	private func load128PortProbeLoop(machine: ZXSpectrum) {
		// 0x8000: LD A,0xC0   ; force port high byte into 0xC0..0xFF range
		machine.memory.write(0x8000, 0x3E)
		machine.memory.write(0x8001, 0xC0)
		// 0x8002: IN A,(0xFF) ; odd low byte isolates high-byte contention path
		machine.memory.write(0x8002, 0xDB)
		machine.memory.write(0x8003, 0xFF)
		// 0x8004: JP 0x8000
		machine.memory.write(0x8004, 0xC3)
		machine.memory.write(0x8005, 0x00)
		machine.memory.write(0x8006, 0x80)
	}

	private func maxInstructionCycles(machine: ZXSpectrum, instructionCount: Int) throws -> Int {
		var maxCycles = 0
		for _ in 0..<instructionCount {
			let result = try machine.step(cycleBudget: 1)
			maxCycles = max(maxCycles, result.cyclesExecuted)
		}
		return maxCycles
	}

	private func totalInstructionCycles(machine: ZXSpectrum, instructionCount: Int) throws -> Int {
		var total = 0
		for _ in 0..<instructionCount {
			total += try machine.step(cycleBudget: 1).cyclesExecuted
		}
		return total
	}

	private func stepHostFrames(_ count: Int, machine: ZXSpectrum) throws {
		for _ in 0..<count {
			_ = try machine.stepHostFrame60Hz()
		}
	}

	private func pressKey(_ key: ZXKey, holdFrames: Int, releaseFrames: Int, machine: ZXSpectrum) throws {
		machine.keyDown(key)
		try stepHostFrames(holdFrames, machine: machine)
		machine.keyUp(key)
		try stepHostFrames(releaseFrames, machine: machine)
	}

	private func pressChord(_ keys: [ZXKey], holdFrames: Int, releaseFrames: Int, machine: ZXSpectrum) throws {
		for key in keys {
			machine.keyDown(key)
		}
		try stepHostFrames(holdFrames, machine: machine)
		for key in keys.reversed() {
			machine.keyUp(key)
		}
		try stepHostFrames(releaseFrames, machine: machine)
	}

	private func hashMemory(of machine: ZXSpectrum) -> UInt64 {
		var hash: UInt64 = 0xCBF29CE484222325
		for address in UInt16.min...UInt16.max {
			hash ^= UInt64(machine.memory.read(address))
			hash &*= 0x00000100000001B3
		}
		return hash
	}

	private struct MachineCheckpoint: Equatable {
		let totalCycles: UInt64
		let programCounter: UInt16
		let stackPointer: UInt16
		let af: UInt16
		let bc: UInt16
		let de: UInt16
		let hl: UInt16
		let ix: UInt16
		let iy: UInt16
		let borderColor: UInt8
		let memoryHash: UInt64
	}

	private func makeTapBlock(flag: UInt8, payload: Data) -> Data {
		var bytes = Data([flag])
		bytes.append(payload)
		let checksum = bytes.reduce(UInt8(0), ^)
		bytes.append(checksum)

		var encoded = Data()
		let length = UInt16(bytes.count)
		encoded.append(UInt8(length & 0xFF))
		encoded.append(UInt8((length >> 8) & 0xFF))
		encoded.append(bytes)
		return encoded
	}

	private func makeTzxImage(blocks: [Data]) -> Data {
		var data = Data([0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A, 0x01, 0x14])
		for block in blocks {
			data.append(block)
		}
		return data
	}

	private func makeTzxStandardSpeedBlock(flag: UInt8, payload: Data, pauseMilliseconds: UInt16) -> Data {
		var blockPayload = Data([flag])
		blockPayload.append(payload)
		blockPayload.append(blockPayload.reduce(UInt8(0), ^))

		var encoded = Data([0x10])
		encoded.append(UInt8(pauseMilliseconds & 0xFF))
		encoded.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		let blockLength = UInt16(blockPayload.count)
		encoded.append(UInt8(blockLength & 0xFF))
		encoded.append(UInt8((blockLength >> 8) & 0xFF))
		encoded.append(blockPayload)
		return encoded
	}

	private func makeTzxTurboDataBlock(
		data: Data,
		pilotPulseCycles: UInt16,
		syncFirstPulseCycles: UInt16,
		syncSecondPulseCycles: UInt16,
		zeroBitPulseCycles: UInt16,
		oneBitPulseCycles: UInt16,
		pilotPulseCount: UInt16,
		usedBitsInLastByte: UInt8,
		pauseMilliseconds: UInt16
	) -> Data {
		var encoded = Data([0x11])
		encoded.append(UInt8(pilotPulseCycles & 0xFF))
		encoded.append(UInt8((pilotPulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(syncFirstPulseCycles & 0xFF))
		encoded.append(UInt8((syncFirstPulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(syncSecondPulseCycles & 0xFF))
		encoded.append(UInt8((syncSecondPulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(zeroBitPulseCycles & 0xFF))
		encoded.append(UInt8((zeroBitPulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(oneBitPulseCycles & 0xFF))
		encoded.append(UInt8((oneBitPulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(pilotPulseCount & 0xFF))
		encoded.append(UInt8((pilotPulseCount >> 8) & 0xFF))
		encoded.append(usedBitsInLastByte)
		encoded.append(UInt8(pauseMilliseconds & 0xFF))
		encoded.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		let length = UInt32(data.count)
		encoded.append(UInt8(length & 0xFF))
		encoded.append(UInt8((length >> 8) & 0xFF))
		encoded.append(UInt8((length >> 16) & 0xFF))
		encoded.append(data)
		return encoded
	}

	private func makeTzxPureDataBlock(
		data: Data,
		zeroBitPulseCycles: UInt16,
		oneBitPulseCycles: UInt16,
		usedBitsInLastByte: UInt8,
		pauseMilliseconds: UInt16
	) -> Data {
		var encoded = Data([0x14])
		encoded.append(UInt8(zeroBitPulseCycles & 0xFF))
		encoded.append(UInt8((zeroBitPulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(oneBitPulseCycles & 0xFF))
		encoded.append(UInt8((oneBitPulseCycles >> 8) & 0xFF))
		encoded.append(usedBitsInLastByte)
		encoded.append(UInt8(pauseMilliseconds & 0xFF))
		encoded.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		let length = UInt32(data.count)
		encoded.append(UInt8(length & 0xFF))
		encoded.append(UInt8((length >> 8) & 0xFF))
		encoded.append(UInt8((length >> 16) & 0xFF))
		encoded.append(data)
		return encoded
	}

	private func makeTzxPureToneBlock(pulseCycles: UInt16, pulseCount: UInt16) -> Data {
		var encoded = Data([0x12])
		encoded.append(UInt8(pulseCycles & 0xFF))
		encoded.append(UInt8((pulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(pulseCount & 0xFF))
		encoded.append(UInt8((pulseCount >> 8) & 0xFF))
		return encoded
	}

	private func makeTzxDirectRecordingBlock(
		sampleCycles: UInt16,
		pauseMilliseconds: UInt16,
		usedBitsInLastByte: UInt8,
		samples: Data
	) -> Data {
		var encoded = Data([0x15])
		encoded.append(UInt8(sampleCycles & 0xFF))
		encoded.append(UInt8((sampleCycles >> 8) & 0xFF))
		encoded.append(UInt8(pauseMilliseconds & 0xFF))
		encoded.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		encoded.append(usedBitsInLastByte)
		let length = UInt32(samples.count)
		encoded.append(UInt8(length & 0xFF))
		encoded.append(UInt8((length >> 8) & 0xFF))
		encoded.append(UInt8((length >> 16) & 0xFF))
		encoded.append(samples)
		return encoded
	}

	private func makeTzxCSWRecordingBlock(
		pauseMilliseconds: UInt16,
		sampleRate: UInt32,
		compressionType: UInt8,
		declaredPulseCount: UInt32,
		pulseData: Data
	) -> Data {
		var payload = Data()
		payload.append(UInt8(pauseMilliseconds & 0xFF))
		payload.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		payload.append(UInt8(sampleRate & 0xFF))
		payload.append(UInt8((sampleRate >> 8) & 0xFF))
		payload.append(UInt8((sampleRate >> 16) & 0xFF))
		payload.append(compressionType)
		payload.append(UInt8(declaredPulseCount & 0xFF))
		payload.append(UInt8((declaredPulseCount >> 8) & 0xFF))
		payload.append(UInt8((declaredPulseCount >> 16) & 0xFF))
		payload.append(UInt8((declaredPulseCount >> 24) & 0xFF))
		payload.append(pulseData)

		var encoded = Data([0x18])
		let length = UInt32(payload.count)
		encoded.append(UInt8(length & 0xFF))
		encoded.append(UInt8((length >> 8) & 0xFF))
		encoded.append(UInt8((length >> 16) & 0xFF))
		encoded.append(UInt8((length >> 24) & 0xFF))
		encoded.append(payload)
		return encoded
	}

	private func makeTzxGeneralizedDataBlock(
		pauseMilliseconds: UInt16,
		totalPilotSymbols: UInt32,
		maxPilotPulsesPerSymbol: UInt8,
		pilotSymbols: [(flags: UInt8, pulses: [UInt16])],
		pilotRLE: [(symbol: UInt8, repetitions: UInt16)],
		totalDataSymbols: UInt32,
		maxDataPulsesPerSymbol: UInt8,
		dataSymbols: [(flags: UInt8, pulses: [UInt16])],
		dataStream: Data
	) -> Data {
		var payload = Data()
		payload.append(UInt8(pauseMilliseconds & 0xFF))
		payload.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		payload.append(UInt8(totalPilotSymbols & 0xFF))
		payload.append(UInt8((totalPilotSymbols >> 8) & 0xFF))
		payload.append(UInt8((totalPilotSymbols >> 16) & 0xFF))
		payload.append(UInt8((totalPilotSymbols >> 24) & 0xFF))
		payload.append(maxPilotPulsesPerSymbol)
		let pilotAlphabetCountRaw: UInt8 = pilotSymbols.count == 256 ? 0 : UInt8(clamping: pilotSymbols.count)
		payload.append(pilotAlphabetCountRaw)
		payload.append(UInt8(totalDataSymbols & 0xFF))
		payload.append(UInt8((totalDataSymbols >> 8) & 0xFF))
		payload.append(UInt8((totalDataSymbols >> 16) & 0xFF))
		payload.append(UInt8((totalDataSymbols >> 24) & 0xFF))
		payload.append(maxDataPulsesPerSymbol)
		let dataAlphabetCountRaw: UInt8 = dataSymbols.count == 256 ? 0 : UInt8(clamping: dataSymbols.count)
		payload.append(dataAlphabetCountRaw)

		for symbol in pilotSymbols {
			payload.append(symbol.flags)
			for pulseIndex in 0..<Int(maxPilotPulsesPerSymbol) {
				let pulse = pulseIndex < symbol.pulses.count ? symbol.pulses[pulseIndex] : 0
				payload.append(UInt8(pulse & 0xFF))
				payload.append(UInt8((pulse >> 8) & 0xFF))
			}
		}
		for entry in pilotRLE {
			payload.append(entry.symbol)
			payload.append(UInt8(entry.repetitions & 0xFF))
			payload.append(UInt8((entry.repetitions >> 8) & 0xFF))
		}

		for symbol in dataSymbols {
			payload.append(symbol.flags)
			for pulseIndex in 0..<Int(maxDataPulsesPerSymbol) {
				let pulse = pulseIndex < symbol.pulses.count ? symbol.pulses[pulseIndex] : 0
				payload.append(UInt8(pulse & 0xFF))
				payload.append(UInt8((pulse >> 8) & 0xFF))
			}
		}
		payload.append(dataStream)

		var encoded = Data([0x19])
		let length = UInt32(payload.count)
		encoded.append(UInt8(length & 0xFF))
		encoded.append(UInt8((length >> 8) & 0xFF))
		encoded.append(UInt8((length >> 16) & 0xFF))
		encoded.append(UInt8((length >> 24) & 0xFF))
		encoded.append(payload)
		return encoded
	}

#if canImport(Compression)
	private func compressCSWZlibData(_ data: Data) throws -> Data {
		guard !data.isEmpty else {
			return Data()
		}

		let sourceCount = data.count
		var destinationCapacity = max(1_024, sourceCount * 2)
		let maxDestinationCapacity = 4 * 1_024 * 1_024

		while destinationCapacity <= maxDestinationCapacity {
			var destination = Data(count: destinationCapacity)
			let compressedCount = destination.withUnsafeMutableBytes { destinationBuffer in
				data.withUnsafeBytes { sourceBuffer in
					guard
						let destinationBase = destinationBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
						let sourceBase = sourceBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
					else {
						return 0
					}
					return compression_encode_buffer(
						destinationBase,
						destinationCapacity,
						sourceBase,
						sourceCount,
						nil,
						COMPRESSION_ZLIB
					)
				}
			}

			if compressedCount > 0 {
				destination.count = compressedCount
				return destination
			}

			destinationCapacity *= 2
		}

		throw ZXError.invalidTapeImage(reason: "Failed to create Z-RLE test payload.")
	}
#endif

	private func makeTzxPauseBlock(pauseMilliseconds: UInt16) -> Data {
		var encoded = Data([0x20])
		encoded.append(UInt8(pauseMilliseconds & 0xFF))
		encoded.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		return encoded
	}

	private func makeTzxSetSignalLevelBlock(high: Bool) -> Data {
		var encoded = Data([0x2B])
		encoded.append(0x01)
		encoded.append(0x00)
		encoded.append(0x00)
		encoded.append(0x00)
		encoded.append(high ? 0x01 : 0x00)
		return encoded
	}

	private func makeTzxStopIf48KBlock() -> Data {
		Data([0x2A, 0x00, 0x00, 0x00, 0x00])
	}

	private func makeTzxJumpBlock(relativeOffset: Int16) -> Data {
		let value = UInt16(bitPattern: relativeOffset)
		var encoded = Data([0x23])
		encoded.append(UInt8(value & 0xFF))
		encoded.append(UInt8((value >> 8) & 0xFF))
		return encoded
	}

	private func makeTzxLoopStartBlock(repetitions: UInt16) -> Data {
		var encoded = Data([0x24])
		encoded.append(UInt8(repetitions & 0xFF))
		encoded.append(UInt8((repetitions >> 8) & 0xFF))
		return encoded
	}

	private func makeTzxLoopEndBlock() -> Data {
		Data([0x25])
	}

	private func makeTzxCallSequenceBlock(offsets: [Int16]) -> Data {
		let count = UInt16(clamping: offsets.count)
		var encoded = Data([0x26])
		encoded.append(UInt8(count & 0xFF))
		encoded.append(UInt8((count >> 8) & 0xFF))
		for offset in offsets {
			let value = UInt16(bitPattern: offset)
			encoded.append(UInt8(value & 0xFF))
			encoded.append(UInt8((value >> 8) & 0xFF))
		}
		return encoded
	}

	private func makeTzxReturnBlock() -> Data {
		Data([0x27])
	}

	private func makeTzxSelectBlock(options: [(relativeOffset: Int16, description: String)]) -> Data {
		var payload = Data()
		payload.append(UInt8(clamping: options.count))
		for option in options {
			let relativeOffset = UInt16(bitPattern: option.relativeOffset)
			payload.append(UInt8(relativeOffset & 0xFF))
			payload.append(UInt8((relativeOffset >> 8) & 0xFF))
			let textBytes = Array(option.description.utf8.prefix(Int(UInt8.max)))
			payload.append(UInt8(textBytes.count))
			payload.append(contentsOf: textBytes)
		}
		return makeRawTzxLengthPrefixedBlock(id: 0x28, payload: payload, lengthSize: 2)
	}

	private func makeTzxEmulationInfoBlock() -> Data {
		// 8-byte fixed payload as defined by the TZX emulation-info block.
		Data([0x34, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
	}

	private func makeRawTzxLengthPrefixedBlock(id: UInt8, payload: Data, lengthSize: Int = 4) -> Data {
		var encoded = Data([id])
		switch lengthSize {
			case 2:
				let length = UInt16(clamping: payload.count)
				encoded.append(UInt8(length & 0xFF))
				encoded.append(UInt8((length >> 8) & 0xFF))
			default:
				let length = UInt32(payload.count)
				encoded.append(UInt8(length & 0xFF))
				encoded.append(UInt8((length >> 8) & 0xFF))
				encoded.append(UInt8((length >> 16) & 0xFF))
				encoded.append(UInt8((length >> 24) & 0xFF))
		}
		encoded.append(payload)
		return encoded
	}
}
