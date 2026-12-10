//
//  ZXSpectrumRuntimeTests.swift
//  ZXSwiftTests
//
//  Created by Matt Cox on 31/03/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Foundation
import XCTest
import Z80Core
@testable import ZXSwift
#if canImport(Compression)
import Compression
#endif

final class ZXSpectrumRuntimeTests: XCTestCase {
// The addresses of the system variables the tests check.
//
	private enum SpectrumSystemVariable {
/// PROG: where the BASIC program starts.
///
		static let prog: UInt16 = 0x5C53

/// E_LINE: where the edit line starts.
///
		static let eLine: UInt16 = 0x5C59

/// WORKSP: where workspace starts.
///
		static let worksp: UInt16 = 0x5C61
	}

	func testModelParsing() {
		XCTAssertEqual(Model(argument: "16k"), .spectrum16K)
		XCTAssertEqual(Model(argument: "48k"), .spectrum48K)
		XCTAssertEqual(Model(argument: "128k"), .spectrum128k)
		XCTAssertNil(Model(argument: "abc"))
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
		machine.fastTapeTrapPolicy = .disabled // an LD A,(nn) starts at the SA-BYTES trap address

		// LD A,(0x4000) is 13 cycles nominal. Stop so the next instruction's
		// memory read lands inside the contention window, which starts at 14,335.
		//
		_ = try machine.step(cycleBudget: 14_326)

		let result = try machine.step(cycleBudget: 1)
		XCTAssertGreaterThan(result.cyclesExecuted, 13)
	}

	func testSpectrum16AddsContentionCyclesForScreenRAMAccesses() throws {
		// The 16K's RAM is the same ULA-shared RAM as the 48K's first 16 KiB.
		//
		let provider = StaticROMProvider(roms: [
			.spectrum16K: makeRepeatedLDANNROM(address: 0x4000)
		])
		let machine = try ZXSpectrum(model: .spectrum16K, romProvider: provider)
		machine.fastTapeTrapPolicy = .disabled // an LD A,(nn) starts at the SA-BYTES trap address

		_ = try machine.step(cycleBudget: 14_326)

		let result = try machine.step(cycleBudget: 1)
		XCTAssertGreaterThan(result.cyclesExecuted, 13)
	}

	func testSpectrum48ContentionFollowsTheULAPattern() throws {
		// LD A,(4000h) is fetch 4, operands 3+3, read 3. Starting at 14,326,
		// the read starts at 14,336: one T-state into the contended window,
		// so it waits 5.
		//
		let provider = StaticROMProvider(roms: [
			.spectrum48K: makeRepeatedLDANNROM(address: 0x4000)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .disabled // an LD A,(nn) starts at the SA-BYTES trap address

		_ = try machine.step(cycleBudget: 14_326)
		XCTAssertEqual(machine.totalCycles, 14_326)

		XCTAssertEqual(try machine.step(cycleBudget: 1).cyclesExecuted, 13 + 5)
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
		//
		machine.memory.write(0x4000, 0x80)
		// Bright white ink (7) on black paper (0).
		//
		machine.memory.write(0x5800, 0x47)

		_ = try machine.step(cycleBudget: Model.spectrum16K.cyclesPerFrame)
		let frame = try XCTUnwrap(machine.consumeFrameIfReady())
		let firstActivePixel = (32 * frame.width) + 32
		XCTAssertEqual(frame.pixels[firstActivePixel], 0xFFFFFFFF)
		XCTAssertEqual(frame.pixels[firstActivePixel + 1], 0xFF000000)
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
		machine.ports.write(0x7FFD, 0x07) // bank 7 at C000
		machine.memory.write(0xC000, 0x80)
		machine.memory.write(0xD800, 0x47)
		machine.ports.write(0x7FFD, 0x08) // show bank 7

		_ = try machine.step(cycleBudget: Model.spectrum128k.cyclesPerFrame)
		let frame = try XCTUnwrap(machine.consumeFrameIfReady())
		let firstActivePixel = (32 * frame.width) + 32

		XCTAssertEqual(frame.pixels[firstActivePixel], 0xFFFFFFFF)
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
		XCTAssertEqual(Data(image.blocks[0].payload), firstPayload)
		XCTAssertEqual(image.blocks[1].flag, 0xFF)
		XCTAssertEqual(Data(image.blocks[1].payload), secondPayload)
	}

	func testTAPImageRejectsTruncatedBlock() {
		let invalid = Data([0x05, 0x00, 0xFF, 0x00])
		XCTAssertThrowsError(try ZXTapeImage(data: invalid))
	}

	func testTAPImageEncodesBlocks() throws {
		let blocks = [
			ZXTapeBlock(flag: 0x00, payload: [0x10, 0x20], checksum: 0x30),
			ZXTapeBlock(flag: 0xFF, payload: [0xAA], checksum: 0x55)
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
		XCTAssertEqual(Data(image.blocks[0].payload), firstPayload)
		XCTAssertEqual(image.blocks[0].pauseAfterBlockCycles, 3_500_000)
		XCTAssertEqual(image.blocks[1].flag, 0xFF)
		XCTAssertEqual(Data(image.blocks[1].payload), secondPayload)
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
		XCTAssertEqual(Data(turboBlock.signalBytes), turboData)
		XCTAssertEqual(turboBlock.pauseAfterBlockCycles, 875_000)
		XCTAssertFalse(turboBlock.supportsFastLoadTrap)
		XCTAssertEqual(turboBlock.dataTimings?.pilotPulseCycles, 3_333)
		XCTAssertEqual(turboBlock.dataTimings?.pilotPulseCount, 128)

		let pureDataBlock = image.blocks[1]
		XCTAssertEqual(pureDataBlock.signalKind, .data)
		XCTAssertEqual(Data(pureDataBlock.signalBytes), pureData)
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
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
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
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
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
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
		XCTAssertEqual(payloads, [optionBPayload, finalPayload])
	}

	func testTZXImageParsesEmulationInfoBlock() throws {
		let payload = Data([0x42])
		let tzxData = makeTzxImage(blocks: [
			makeTzxEmulationInfoBlock(),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: payload, pauseMilliseconds: 100)
		])

		let image = try ZXTapeImage(data: tzxData)
		let parsedPayloads = image.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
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
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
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
		let payloads = image.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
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
		XCTAssertEqual(Data(block.signalBytes), samples)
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
		machine.cpu.install(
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
		machine.cpu.install(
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
		var player = ZXTapePlayer()
		let block = ZXTapeBlock.eventSequenceBlock(events: [
			.init(action: .toggle, cycles: 4),
			.init(action: .keep, cycles: 4),
			.init(action: .forceHigh, cycles: 4),
			.init(action: .forceLow, cycles: 4)
		])

		// Prime first event (toggle from low -> high).
		//
		player.load(block.signal)
		let initial = player.advance(cycles: 0)
		XCTAssertTrue(initial.earHigh)
		XCTAssertFalse(initial.blockCompleted)

		_ = player.advance(cycles: 4) // finish toggle event
		let afterKeep = player.advance(cycles: 0)
		XCTAssertTrue(afterKeep.earHigh)

		_ = player.advance(cycles: 4) // finish keep event
		let afterForceHigh = player.advance(cycles: 0)
		XCTAssertTrue(afterForceHigh.earHigh)

		_ = player.advance(cycles: 4) // finish force-high event
		let afterForceLow = player.advance(cycles: 0)
		XCTAssertFalse(afterForceLow.earHigh)

		let completed = player.advance(cycles: 4)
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
		machine.cpu.install(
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
		machine.cpu.install(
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
		machine.cpu.install(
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
		machine.cpu.install(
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

	func testSpectrumPauseBlockDropsEarLowAfterOneMillisecond() throws {
		let provider = StaticROMProvider(roms: [
			.spectrum48K: Data(repeating: 0x00, count: 16 * 1024)
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)

		let tzxData = makeTzxImage(blocks: [
			makeTzxSetSignalLevelBlock(high: true),
			makeTzxPauseBlock(pauseMilliseconds: 5)
		])
		try machine.insertTape(data: tzxData)
		machine.cpu.install(
			.init(
				programCounter: 0x0556,
				stackPointer: 0x8000,
				expectedFlag: 0x00,
				destinationAddress: 0x9000,
				requestedLength: 0x0000,
				carrySet: true
			)
		)

		// A high line stays high for the pause's first millisecond, so a
		// loader sees the end of the pulse before it, then drops low.
		//
		_ = try machine.step(cycleBudget: 32)
		XCTAssertEqual(machine.ports.read(0x00FE) & 0x40, 0x40)
		_ = try machine.step(cycleBudget: 3_500)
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
		let payloads = tape.blocks.filter(\.supportsFastLoadTrap).map { Data($0.payload) }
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

		machine.cpu.install(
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
		let tapeDiag = machine.tapeDiagnostics

		XCTAssertEqual(result.cyclesExecuted, 64)
		XCTAssertEqual(machine.cpu.pc, 0x1234)
		XCTAssertTrue(machine.cpu.f & Z80CPU.Flag.carry != 0)
		XCTAssertEqual(machine.cpu.de, 0x0000)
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

		machine.cpu.install(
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
		XCTAssertEqual(machine.cpu.pc, 0x0805)
		XCTAssertEqual(machine.cpu.sp, 0x9000)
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

		machine.cpu.install(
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

		XCTAssertEqual(machine.cpu.pc, 0x4242)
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

		machine.cpu.install(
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
		XCTAssertEqual(machine.cpu.pc, 0xA123)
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

		machine.cpu.install(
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

		XCTAssertEqual(machine.cpu.pc, 0x0805)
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

		machine.cpu.install(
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
		//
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

		machine.cpu.install(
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
		XCTAssertNotEqual(machine.cpu.pc, 0xA123)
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
		machine.cpu.install(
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

	func testROMLoadsStandardBlocksAtSignalLevel() throws {
		// The ROM times each bit's second pulse up to the edge after it, so
		// the last bit needs an edge at the end of the block, whichever way
		// the line was left.
		//
		for (flag, payload) in [(UInt8(0x00), Data([0x00, 0x42, 0x41, 0x53, 0x45])), (0xFF, Data([0x01, 0x02, 0x03]))] {
			let machine = try ZXSpectrum(model: .spectrum48K)
			machine.fastTapeTrapPolicy = .disabled
			try machine.insertTape(data: makeTzxImage(blocks: [
				makeTzxStandardSpeedBlock(flag: flag, payload: payload, pauseMilliseconds: 1_000)
			]))

			// LD-BYTES, returning to a HALT at 8000.
			//
			machine.memory.write(0x8000, 0x76)
			machine.memory.write(0x8FFE, 0x00)
			machine.memory.write(0x8FFF, 0x80)
			machine.cpu.install(
				.init(
					programCounter: 0x0556,
					stackPointer: 0x8FFE,
					expectedFlag: flag,
					destinationAddress: 0xA000,
					requestedLength: UInt16(payload.count),
					carrySet: true
				)
			)
			while machine.cpu.pc != 0x8000 && machine.totalCycles < 50_000_000 {
				_ = try machine.step(cycleBudget: 1_000)
			}

			XCTAssertEqual(machine.cpu.pc, 0x8000)
			XCTAssertEqual(machine.cpu.f & 0x01, 0x01, "LD-BYTES reports the block loaded")
			XCTAssertEqual((0..<payload.count).map { machine.memory.read(0xA000 + UInt16($0)) }, Array(payload))
		}
	}

	func testKeyClicksDontStartTheTape() throws {
		// The ROM's key click sets MIC and the beeper while LOAD is typed: the
		// tape must wait for the loader, or it misses the header.
		//
		let machine = try ZXSpectrum(model: .spectrum48K)
		machine.fastTapeTrapPolicy = .disabled
		try machine.insertTape(data: makeTzxImage(blocks: [
			makeTzxStandardSpeedBlock(flag: 0x00, payload: Data(repeating: 0x20, count: 17), pauseMilliseconds: 1_000)
		]))
		_ = try machine.step(cycleBudget: 3_500_000)
		for _ in 0..<10 {
			machine.keyDown(.l)
			_ = try machine.step(cycleBudget: 140_000)
			machine.keyUp(.l)
			_ = try machine.step(cycleBudget: 140_000)
		}
		XCTAssertFalse(machine.isTapePlaying)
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

	func testSpectrumSignalPlaybackPlaysTheBlockItStoppedBefore() throws {
		// With traps off, playing stops before a block the traps could load,
		// and restarts when the loader reads the port again. That block must
		// then play in full, not be taken as already finished.
		//
		let provider = StaticROMProvider(roms: [
			.spectrum48K: makeInAFeLoopROM()
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .disabled

		let tzxData = makeTzxImage(blocks: [
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 16),
			makeTzxStandardSpeedBlock(flag: 0xFF, payload: Data([0x01]), pauseMilliseconds: 0),
			makeTzxPureToneBlock(pulseCycles: 64, pulseCount: 2_000)
		])
		try machine.insertTape(data: tzxData)

		while machine.remainingTapeBlocks == 3 && machine.totalCycles < 1_000_000 {
			_ = try machine.step(cycleBudget: 1_000)
		}
		XCTAssertEqual(machine.remainingTapeBlocks, 2)
		let standardBlockStart = machine.totalCycles

		while machine.remainingTapeBlocks == 2 && machine.totalCycles < 20_000_000 {
			_ = try machine.step(cycleBudget: 10_000)
		}
		XCTAssertEqual(machine.remainingTapeBlocks, 1)
		XCTAssertGreaterThan(machine.totalCycles - standardBlockStart, 3_223 * 2_168, "The data block's pilot tone played")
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

		machine.cpu.install(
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
		XCTAssertEqual(machine.cpu.pc, 0x2222)
		XCTAssertEqual(machine.remainingTapeBlocks, 1)
		XCTAssertEqual(tapeDiag.fastLoadTrapHits, 0)
		XCTAssertEqual(tapeDiag.fastSaveTrapHits, 1)
		XCTAssertEqual(tapeDiag.lastTrapProgramCounter, 0x04C2)
		XCTAssertEqual(tapeDiag.lastTransferredBytes, UInt16(payload.count))

		let tape = try XCTUnwrap(machine.makeTapeImage())
		XCTAssertEqual(tape.blocks.count, 1)
		XCTAssertEqual(tape.blocks[0].flag, 0xFF)
		XCTAssertEqual(Data(tape.blocks[0].payload), payload)

		let encoded = try XCTUnwrap(machine.makeTapeData())
		let decoded = try ZXTapeImage(data: encoded)
		XCTAssertEqual(decoded.blocks.first.map { Data($0.payload) }, payload)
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
			programCounter: machine.cpu.pc,
			stackPointer: machine.cpu.sp,
			af: machine.cpu.af,
			bc: machine.cpu.bc,
			de: machine.cpu.de,
			hl: machine.cpu.hl,
			ix: machine.cpu.ix,
			iy: machine.cpu.iy,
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
			programCounter: machine.cpu.pc,
			stackPointer: machine.cpu.sp,
			af: machine.cpu.af,
			bc: machine.cpu.bc,
			de: machine.cpu.de,
			hl: machine.cpu.hl,
			ix: machine.cpu.ix,
			iy: machine.cpu.iy,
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
			programCounter: machine.cpu.pc,
			stackPointer: machine.cpu.sp,
			af: machine.cpu.af,
			bc: machine.cpu.bc,
			de: machine.cpu.de,
			hl: machine.cpu.hl,
			ix: machine.cpu.ix,
			iy: machine.cpu.iy,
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
			programCounter: restoredMachine.cpu.pc,
			stackPointer: restoredMachine.cpu.sp,
			af: restoredMachine.cpu.af,
			bc: restoredMachine.cpu.bc,
			de: restoredMachine.cpu.de,
			hl: restoredMachine.cpu.hl,
			ix: restoredMachine.cpu.ix,
			iy: restoredMachine.cpu.iy,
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

	func testPlus3SnapshotKeepsTheDisksAndOnlyThePlus3TakesThem() throws {
		var disk = DiskImage(cylinderCount: 40)
		disk.setTrack(
			DiskImage.Track(sectors: [DiskImage.Sector(cylinder: 0, head: 0, record: 1, sizeCode: 2, data: [UInt8](repeating: 0x5A, count: 512))]),
			cylinder: 0,
			side: 0
		)
		let machine = try ZXSpectrum(model: .spectrumPlus3, romProvider: BundleROMProvider())
		try machine.insertDisk(disk)
		try machine.insertDisk(DiskImage(cylinderCount: 80, sideCount: 2), drive: 1)
		for _ in 0..<20 {
			_ = try machine.stepHostFrame60Hz()
		}

		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary
		let decoded = try PropertyListDecoder().decode(ZXSpectrum.Snapshot.self, from: encoder.encode(machine.makeSnapshot()))
		let restored = try ZXSpectrum(model: .spectrumPlus3, romProvider: BundleROMProvider())
		try restored.restore(snapshot: decoded)

		XCTAssertEqual(restored.disk(inDrive: 0), disk)
		XCTAssertEqual(restored.disk(inDrive: 1)?.sideCount, 2)
		XCTAssertFalse(restored.isDiskModified(inDrive: 0))

		let plus2A = try ZXSpectrum(model: .spectrumPlus2A, romProvider: BundleROMProvider())
		XCTAssertThrowsError(try plus2A.insertDisk(disk)) { error in
			XCTAssertEqual(error as? ZXError, .noDiskDrive(.spectrumPlus2A))
		}
		XCTAssertNil(plus2A.disk(inDrive: 0))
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
		// Runs end on an instruction boundary, so the last one may overrun the
		// second by part of an instruction; the overrun is carried as debt.
		//
		XCTAssertTrue((0..<24).contains(total16 - Model.spectrum16K.cpuClockHz), "\(total16)")
		XCTAssertEqual(machine16.totalCycles, UInt64(total16))

		let machine128 = try ZXSpectrum(model: .spectrum128k, romProvider: provider)
		var total128 = 0
		for _ in 0..<60 {
			let result = try machine128.stepHostFrame60Hz()
			total128 += result.cyclesExecuted
		}
		XCTAssertTrue((0..<24).contains(total128 - Model.spectrum128k.cpuClockHz), "\(total128)")
		XCTAssertEqual(machine128.totalCycles, UInt64(total128))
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

		machine.ports.write(0x7FFD, 0x03)
		machine.memory.write(0xC000, 0xAA)
		machine.ports.write(0x7FFD, 0x04)
		machine.memory.write(0xC000, 0xBB)
		machine.ports.write(0x7FFD, 0x23) // Select bank 3 and lock paging.

		let snapshot = machine.makeSnapshot()
		machine.reset()

		try machine.restore(snapshot: snapshot)
		XCTAssertEqual(machine.memory.read(0xC000), 0xAA)

		machine.ports.write(0x7FFD, 0x04) // Should have no effect while locked.
		XCTAssertEqual(machine.memory.read(0xC000), 0xAA)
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

	func testLaterModelsLoadATapeFromTheStartUpMenusLoader() throws {
		for model in [Model.spectrumPlus2, .spectrumPlus2A] {
			let machine = try ZXSpectrum(model: model, romProvider: BundleROMProvider())
			machine.fastTapeTrapPolicy = .automatic
			try machine.insertTape(data: try loadBaselineTapFixtureData())

			// The menu opens with the loader picked: ENTER loads the tape
			// through the 48K BASIC ROM, where the traps take it. The +2A
			// reaches it through a routine in RAM, which the automatic
			// policy must still see as the LOAD command.
			//
			try stepHostFrames(150, machine: machine)
			try pressKey(.enter, holdFrames: 4, releaseFrames: 250, machine: machine)

			let diagnostics = machine.tapeDiagnostics
			XCTAssertEqual(machine.remainingTapeBlocks, 0, model.displayName)
			XCTAssertEqual(diagnostics.fastLoadTrapSuccessfulBlocks, 2, model.displayName)
		}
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

		// Hashes re-baselined 2026-12-09, when the fixture's BASIC line number
		// was fixed to be stored high byte first, as the ROM expects. The
		// tape still loads fully (all blocks consumed, 2 fast-load hits).
		//
		assertTapeMilestones(
			observations,
			expected: [
				300: .init(checkpointHash: "6511070F99C768D8", remainingBlocks: 0, fastLoadTrapHits: 2, fastSaveTrapHits: 0),
				600: .init(checkpointHash: "8D9E55AD22711BD1", remainingBlocks: 0, fastLoadTrapHits: 2, fastSaveTrapHits: 0),
				900: .init(checkpointHash: "549791A86C1210CA", remainingBlocks: 0, fastLoadTrapHits: 2, fastSaveTrapHits: 0)
			]
		)
	}

	func testTapeRegressionMatrixROMLoaderTAPMilestones() throws {
		var rom = Data(repeating: 0x00, count: 16 * 1024)
		// After fast-load trap returns to 0x0805, hold execution on a stable ROM loop.
		//
		rom[0x0805] = 0xC3 // JP 0x0805
		rom[0x0806] = 0x05
		rom[0x0807] = 0x08
		let provider = StaticROMProvider(roms: [
			.spectrum48K: rom
		])
		let machine = try ZXSpectrum(model: .spectrum48K, romProvider: provider)
		machine.fastTapeTrapPolicy = .enabled
		try machine.insertTape(data: makeTapBlock(flag: 0xFF, payload: Data([0x10, 0x20, 0x30, 0x40])))
		machine.cpu.install(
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
				1: .init(checkpointHash: "0A9A18A698156474", remainingBlocks: 0, fastLoadTrapHits: 1, fastSaveTrapHits: 0),
				4: .init(checkpointHash: "F4DE584257C2D205", remainingBlocks: 0, fastLoadTrapHits: 1, fastSaveTrapHits: 0),
				16: .init(checkpointHash: "8F75D59ADDA02168", remainingBlocks: 0, fastLoadTrapHits: 1, fastSaveTrapHits: 0)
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
		machine.cpu.install(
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
				1: .init(checkpointHash: "3D8470DDF7C25EC3", remainingBlocks: 2, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				4: .init(checkpointHash: "E2F4EA1D6272F7C5", remainingBlocks: 2, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				16: .init(checkpointHash: "496351F679B22DF7", remainingBlocks: 2, fastLoadTrapHits: 0, fastSaveTrapHits: 0)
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
				1: .init(checkpointHash: "597CE6B3D11AA9B5", remainingBlocks: 0, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				2: .init(checkpointHash: "15F66DE563791B1B", remainingBlocks: 0, fastLoadTrapHits: 0, fastSaveTrapHits: 0),
				8: .init(checkpointHash: "5AC1ACE6B71DD1DD", remainingBlocks: 0, fastLoadTrapHits: 0, fastSaveTrapHits: 0)
			]
		)
	}

	func testSnapshotFileWithZlibPagesLoadsIntoItsModel() throws {
		// An .szx 48K holding only bank 5, every byte 5A, compressed by zlib
		// with its header and checksum.
		//
		let page: [UInt8] = [
			0x78, 0xDA, 0xED, 0xC1, 0x31, 0x01, 0x00, 0x00, 0x00, 0xC2, 0xA0, 0x9E, 0xEB, 0x1F, 0xC4, 0x18,
			0x3E, 0x40, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
			0x00, 0x00, 0x6F, 0x03, 0xB3, 0x1B, 0x81, 0x4B
		]
		let ramp: [UInt8] = [0x01, 0x00, 0x05] + page
		var file = Array("ZXST".utf8) + [1, 4, 1, 0]
		file += Array("RAMP".utf8) + [UInt8(ramp.count), 0, 0, 0] + ramp
		let snapshotFile = try ZXSnapshotFile(data: Data(file))

		let machine = try ZXSpectrum(snapshotFile: snapshotFile)
		XCTAssertEqual(machine.model, .spectrum48K)
		XCTAssertEqual(machine.memory.read(0x4000), 0x5A)
		XCTAssertEqual(machine.memory.read(0x7FFF), 0x5A)
		XCTAssertEqual(machine.memory.read(0x8000), 0x00)

		let other = try ZXSpectrum(model: .spectrum128k, romProvider: BundleROMProvider())
		XCTAssertThrowsError(try other.load(snapshotFile)) { error in
			XCTAssertEqual(
				error as? ZXError,
				.invalidSnapshot(reason: "The snapshot is from a 48K Spectrum; this machine is a 128K.")
			)
		}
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

// The machine and tape at one host frame of a load.
//
	private struct TapeMilestoneObservation: Equatable {
/// A hash of the machine's state.
///
		let checkpointHash: String

/// The blocks left on the tape.
///
		let remainingBlocks: Int

/// Times the load trap had run.
///
		let fastLoadTrapHits: UInt64

/// Times the save trap had run.
///
		let fastSaveTrapHits: UInt64
	}

// Runs host frames, observing the machine and tape at each of `hostFrames`.
//
// - Parameters:
//   - machine: The machine.
//   - hostFrames: The frames to observe at.
//
// - Returns: The observations, by frame.
//
// - Throws: An error if the machine fails to step.
//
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

// Asserts each expected observation was made and matches.
//
// - Parameters:
//   - observations: What was observed, by frame.
//   - expected: What should have been, by frame.
//   - file: The file to report failures in.
//   - line: The line to report failures at.
//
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

// A hash of the machine's registers, memory and ports.
//
// - Parameters:
//   - machine: The machine.
//
// - Returns: The hash as hex.
//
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

		let cpu = machine.cpu
		add(machine.totalCycles)
		add(cpu.pc)
		add(cpu.sp)
		add(cpu.af)
		add(cpu.bc)
		add(cpu.de)
		add(cpu.hl)
		add(cpu.ix)
		add(cpu.iy)
		add(machine.borderColor)
		add(UInt16(clamping: machine.remainingTapeBlocks))
		add(machine.tapeDiagnostics.fastLoadTrapHits)
		add(machine.tapeDiagnostics.fastSaveTrapHits)
		add(hashMemory(of: machine))

		return String(format: "%016llX", hash)
	}

// Runs a model from power-on for some host frames and records where it
// ends up.
//
// - Parameters:
//   - model: The model.
//   - hostFrames: The host frames to run.
//
// - Returns: Where it ended up.
//
// - Throws: An error if the machine can't be made or fails to step.
//
	private func runDeterministicScenario(model: Model, hostFrames: Int) throws -> MachineCheckpoint {
		let machine = try ZXSpectrum(model: model, romProvider: BundleROMProvider())
		for _ in 0..<hostFrames {
			_ = try machine.stepHostFrame60Hz()
		}

		return MachineCheckpoint(
			totalCycles: machine.totalCycles,
			programCounter: machine.cpu.pc,
			stackPointer: machine.cpu.sp,
			af: machine.cpu.af,
			bc: machine.cpu.bc,
			de: machine.cpu.de,
			hl: machine.cpu.hl,
			ix: machine.cpu.ix,
			iy: machine.cpu.iy,
			borderColor: machine.borderColor,
			memoryHash: hashMemory(of: machine)
		)
	}

// A ROM of nothing but `LD A,(address)`, to time contended reads.
//
// - Parameters:
//   - address: The address each instruction reads.
//   - romSize: The ROM's size.
//
// - Returns: The ROM.
//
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

// The `baseline.tap` fixture.
//
// - Returns: The file's bytes.
//
// - Throws: An error if the file can't be read.
//
	private func loadBaselineTapFixtureData() throws -> Data {
		let root = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // Runtime
			.deletingLastPathComponent() // ZXSwiftTests
			.deletingLastPathComponent() // Tests
			.deletingLastPathComponent() // ZXSwift
		let url = root.appendingPathComponent("Fixtures/Tapes/baseline.tap")
		return try Data(contentsOf: url)
	}

// A ROM that jumps straight to `target`.
//
// - Parameters:
//   - target: Where to jump.
//   - romSize: The ROM's size.
//
// - Returns: The ROM.
//
	private func makeJumpROM(target: UInt16, romSize: Int) -> Data {
		var rom = Data(repeating: 0x00, count: romSize)
		rom[0] = 0xC3 // JP nn
		rom[1] = UInt8(target & 0x00FF)
		rom[2] = UInt8((target >> 8) & 0x00FF)
		return rom
	}

// A ROM that reads the ULA port in a loop, as a tape loader does.
//
// - Parameters:
//   - romSize: The ROM's size.
//
// - Returns: The ROM.
//
	private func makeInAFeLoopROM(romSize: Int = 16 * 1024) -> Data {
		var rom = Data(repeating: 0x00, count: romSize)
		rom[0] = 0xDB // IN A,(n)
		rom[1] = 0xFE
		rom[2] = 0xC3 // JP 0x0000
		rom[3] = 0x00
		rom[4] = 0x00
		return rom
	}

// A ROM that sets the AY to play a tone on channel A, then loops.
//
// - Parameters:
//   - romSize: The ROM's size.
//
// - Returns: The ROM.
//
	private func makeAYOutputLoopROM(romSize: Int = 16 * 1024) -> Data {
		let program: [UInt8] = [
			// Select register 8 (channel A amplitude), write max level.
			//
			0x01, 0xFD, 0xFF, // LD BC,0xFFFD
			0x3E, 0x08,       // LD A,0x08
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xBF, // LD BC,0xBFFD
			0x3E, 0x0F,       // LD A,0x0F
			0xED, 0x79,       // OUT (C),A
			// Set channel A tone period low/high.
			//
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
			//
			0x01, 0xFD, 0xFF, // LD BC,0xFFFD
			0x3E, 0x07,       // LD A,0x07
			0xED, 0x79,       // OUT (C),A
			0x01, 0xFD, 0xBF, // LD BC,0xBFFD
			0x3E, 0x3E,       // LD A,0x3E
			0xED, 0x79,       // OUT (C),A
			// Infinite loop.
			//
			0xC3, 0x00, 0x00 // JP 0x0000
		]
		var rom = Data(repeating: 0x00, count: romSize)
		rom.replaceSubrange(0..<min(program.count, rom.count), with: program.prefix(rom.count))
		return rom
	}

// The first 64 samples of each of some host frames.
//
// - Parameters:
//   - machine: The machine.
//   - hostFrames: The host frames to run.
//
// - Returns: The samples.
//
// - Throws: An error if the machine fails to step or a frame makes no sound.
//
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

// Puts a loop at 8000h that reads C000h, the 128K's paged slot.
//
// - Parameters:
//   - machine: The machine.
//
	private func load128HighBankProbeLoop(machine: ZXSpectrum) {
		// 0x8000: LD A,(0xC000)
		//
		machine.memory.write(0x8000, 0x3A)
		machine.memory.write(0x8001, 0x00)
		machine.memory.write(0x8002, 0xC0)
		// 0x8003: JP 0x8000
		//
		machine.memory.write(0x8003, 0xC3)
		machine.memory.write(0x8004, 0x00)
		machine.memory.write(0x8005, 0x80)
	}

// Puts a loop at 8000h that reads an odd port with a high byte of C0h,
// to time I/O contention.
//
// - Parameters:
//   - machine: The machine.
//
	private func load128PortProbeLoop(machine: ZXSpectrum) {
		// 0x8000: LD A,0xC0   ; force port high byte into 0xC0..0xFF range
		//
		machine.memory.write(0x8000, 0x3E)
		machine.memory.write(0x8001, 0xC0)
		// 0x8002: IN A,(0xFF) ; odd low byte isolates high-byte contention path
		//
		machine.memory.write(0x8002, 0xDB)
		machine.memory.write(0x8003, 0xFF)
		// 0x8004: JP 0x8000
		//
		machine.memory.write(0x8004, 0xC3)
		machine.memory.write(0x8005, 0x00)
		machine.memory.write(0x8006, 0x80)
	}

// The longest of some instructions, in T-states.
//
// - Parameters:
//   - machine: The machine.
//   - instructionCount: The instructions to run.
//
// - Returns: The longest, in T-states.
//
// - Throws: An error if the machine fails to step.
//
	private func maxInstructionCycles(machine: ZXSpectrum, instructionCount: Int) throws -> Int {
		var maxCycles = 0
		for _ in 0..<instructionCount {
			let result = try machine.step(cycleBudget: 1)
			maxCycles = max(maxCycles, result.cyclesExecuted)
		}
		return maxCycles
	}

// The T-states some instructions take together.
//
// - Parameters:
//   - machine: The machine.
//   - instructionCount: The instructions to run.
//
// - Returns: The total T-states.
//
// - Throws: An error if the machine fails to step.
//
	private func totalInstructionCycles(machine: ZXSpectrum, instructionCount: Int) throws -> Int {
		var total = 0
		for _ in 0..<instructionCount {
			total += try machine.step(cycleBudget: 1).cyclesExecuted
		}
		return total
	}

// Runs some host frames.
//
// - Parameters:
//   - count: The host frames to run.
//   - machine: The machine.
//
// - Throws: An error if the machine fails to step.
//
	private func stepHostFrames(_ count: Int, machine: ZXSpectrum) throws {
		for _ in 0..<count {
			_ = try machine.stepHostFrame60Hz()
		}
	}

// Holds a key for some host frames, then releases it for some more.
//
// - Parameters:
//   - key: The key.
//   - holdFrames: Host frames to hold it.
//   - releaseFrames: Host frames to run after releasing it.
//   - machine: The machine.
//
// - Throws: An error if the machine fails to step.
//
	private func pressKey(_ key: ZXKey, holdFrames: Int, releaseFrames: Int, machine: ZXSpectrum) throws {
		machine.keyDown(key)
		try stepHostFrames(holdFrames, machine: machine)
		machine.keyUp(key)
		try stepHostFrames(releaseFrames, machine: machine)
	}

// Holds keys together for some host frames, then releases them for some
// more.
//
// - Parameters:
//   - keys: The keys.
//   - holdFrames: Host frames to hold them.
//   - releaseFrames: Host frames to run after releasing them.
//   - machine: The machine.
//
// - Throws: An error if the machine fails to step.
//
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

// A hash of memory as the CPU sees it.
//
// - Parameters:
//   - machine: The machine.
//
// - Returns: The hash.
//
	private func hashMemory(of machine: ZXSpectrum) -> UInt64 {
		var hash: UInt64 = 0xCBF29CE484222325
		for address in UInt16.min...UInt16.max {
			hash ^= UInt64(machine.memory.read(address))
			hash &*= 0x00000100000001B3
		}
		return hash
	}

// Where a run ended up: the main registers, border and memory.
//
	private struct MachineCheckpoint: Equatable {
/// T-states run.
///
		let totalCycles: UInt64

/// PC.
///
		let programCounter: UInt16

/// SP.
///
		let stackPointer: UInt16

/// AF.
///
		let af: UInt16

/// BC.
///
		let bc: UInt16

/// DE.
///
		let de: UInt16

/// HL.
///
		let hl: UInt16

/// IX.
///
		let ix: UInt16

/// IY.
///
		let iy: UInt16

/// The border colour.
///
		let borderColor: UInt8

/// A hash of memory.
///
		let memoryHash: UInt64
	}

// A TAP file block, with its length and a correct checksum.
//
// - Parameters:
//   - flag: The flag byte.
//   - payload: The payload.
//
// - Returns: The block's bytes.
//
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

// A TZX file: the version 1.20 header, then the blocks.
//
// - Parameters:
//   - blocks: The blocks' bytes.
//
// - Returns: The file's bytes.
//
	private func makeTzxImage(blocks: [Data]) -> Data {
		var data = Data([0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A, 0x01, 0x14])
		for block in blocks {
			data.append(block)
		}
		return data
	}

// A TZX standard-speed data block (10h), with a correct checksum.
//
// - Parameters:
//   - flag: The flag byte.
//   - payload: The payload.
//   - pauseMilliseconds: The pause after the block.
//
// - Returns: The block's bytes.
//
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

// A TZX turbo-speed data block (11h).
//
// - Parameters:
//   - data: The flag, payload and checksum.
//   - pilotPulseCycles: The length of each pilot pulse.
//   - syncFirstPulseCycles: The length of the first sync pulse.
//   - syncSecondPulseCycles: The length of the second sync pulse.
//   - zeroBitPulseCycles: The length of a 0 bit's pulses.
//   - oneBitPulseCycles: The length of a 1 bit's pulses.
//   - pilotPulseCount: The number of pilot pulses.
//   - usedBitsInLastByte: How many bits of the last byte are sent.
//   - pauseMilliseconds: The pause after the block.
//
// - Returns: The block's bytes.
//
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

// A TZX pure data block (14h).
//
// - Parameters:
//   - data: The bytes.
//   - zeroBitPulseCycles: The length of a 0 bit's pulses.
//   - oneBitPulseCycles: The length of a 1 bit's pulses.
//   - usedBitsInLastByte: How many bits of the last byte are sent.
//   - pauseMilliseconds: The pause after the block.
//
// - Returns: The block's bytes.
//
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

// A TZX pure tone block (12h).
//
// - Parameters:
//   - pulseCycles: The length of each pulse.
//   - pulseCount: The number of pulses.
//
// - Returns: The block's bytes.
//
	private func makeTzxPureToneBlock(pulseCycles: UInt16, pulseCount: UInt16) -> Data {
		var encoded = Data([0x12])
		encoded.append(UInt8(pulseCycles & 0xFF))
		encoded.append(UInt8((pulseCycles >> 8) & 0xFF))
		encoded.append(UInt8(pulseCount & 0xFF))
		encoded.append(UInt8((pulseCount >> 8) & 0xFF))
		return encoded
	}

// A TZX direct recording block (15h).
//
// - Parameters:
//   - sampleCycles: The T-states each sample lasts.
//   - pauseMilliseconds: The pause after the block.
//   - usedBitsInLastByte: How many bits of the last byte are samples.
//   - samples: The samples, one bit each.
//
// - Returns: The block's bytes.
//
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

// A TZX CSW recording block (18h).
//
// - Parameters:
//   - pauseMilliseconds: The pause after the block.
//   - sampleRate: The samples per second.
//   - compressionType: 1 for RLE, 2 for Z-RLE.
//   - declaredPulseCount: The pulse count the block claims.
//   - pulseData: The encoded pulses.
//
// - Returns: The block's bytes.
//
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

// A TZX generalised data block (19h).
//
// - Parameters:
//   - pauseMilliseconds: The pause after the block.
//   - totalPilotSymbols: The pilot symbols the block claims.
//   - maxPilotPulsesPerSymbol: The pulses stored for each pilot symbol.
//   - pilotSymbols: The pilot symbol table.
//   - pilotRLE: The pilot stream: symbols and how often each repeats.
//   - totalDataSymbols: The data symbols the block claims.
//   - maxDataPulsesPerSymbol: The pulses stored for each data symbol.
//   - dataSymbols: The data symbol table.
//   - dataStream: The data stream, packed bits.
//
// - Returns: The block's bytes.
//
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
// Compresses data with zlib, for Z-RLE CSW blocks.
//
// - Parameters:
//   - data: The data.
//
// - Returns: The compressed data.
//
// - Throws: An error if it can't be compressed.
//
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

// A TZX pause block (20h).
//
// - Parameters:
//   - pauseMilliseconds: The pause.
//
// - Returns: The block's bytes.
//
	private func makeTzxPauseBlock(pauseMilliseconds: UInt16) -> Data {
		var encoded = Data([0x20])
		encoded.append(UInt8(pauseMilliseconds & 0xFF))
		encoded.append(UInt8((pauseMilliseconds >> 8) & 0xFF))
		return encoded
	}

// A TZX set signal level block (2Bh).
//
// - Parameters:
//   - high: Whether the level is high.
//
// - Returns: The block's bytes.
//
	private func makeTzxSetSignalLevelBlock(high: Bool) -> Data {
		var encoded = Data([0x2B])
		encoded.append(0x01)
		encoded.append(0x00)
		encoded.append(0x00)
		encoded.append(0x00)
		encoded.append(high ? 0x01 : 0x00)
		return encoded
	}

// A TZX "stop the tape if in 48K mode" block (2Ah).
//
// - Returns: The block's bytes.
//
	private func makeTzxStopIf48KBlock() -> Data {
		Data([0x2A, 0x00, 0x00, 0x00, 0x00])
	}

// A TZX jump block (23h).
//
// - Parameters:
//   - relativeOffset: The jump, in blocks.
//
// - Returns: The block's bytes.
//
	private func makeTzxJumpBlock(relativeOffset: Int16) -> Data {
		let value = UInt16(bitPattern: relativeOffset)
		var encoded = Data([0x23])
		encoded.append(UInt8(value & 0xFF))
		encoded.append(UInt8((value >> 8) & 0xFF))
		return encoded
	}

// A TZX loop start block (24h).
//
// - Parameters:
//   - repetitions: The times to play the loop.
//
// - Returns: The block's bytes.
//
	private func makeTzxLoopStartBlock(repetitions: UInt16) -> Data {
		var encoded = Data([0x24])
		encoded.append(UInt8(repetitions & 0xFF))
		encoded.append(UInt8((repetitions >> 8) & 0xFF))
		return encoded
	}

// A TZX loop end block (25h).
//
// - Returns: The block's bytes.
//
	private func makeTzxLoopEndBlock() -> Data {
		Data([0x25])
	}

// A TZX call sequence block (26h).
//
// - Parameters:
//   - offsets: The blocks to call, relative to this one.
//
// - Returns: The block's bytes.
//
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

// A TZX return from sequence block (27h).
//
// - Returns: The block's bytes.
//
	private func makeTzxReturnBlock() -> Data {
		Data([0x27])
	}

// A TZX select block (28h).
//
// - Parameters:
//   - options: Each option's block, relative to this one, and its text.
//
// - Returns: The block's bytes.
//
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

// A TZX emulation info block (34h), which the parser skips.
//
// - Returns: The block's bytes.
//
	private func makeTzxEmulationInfoBlock() -> Data {
		// 8-byte fixed payload as defined by the TZX emulation-info block.
		//
		Data([0x34, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
	}

// A TZX block of the given ID whose payload follows a 2- or 4-byte length.
//
// - Parameters:
//   - id: The block ID.
//   - payload: The payload.
//   - lengthSize: The length's size: 2 or 4 bytes.
//
// - Returns: The block's bytes.
//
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

// The registers the ROM's tape routines take, for setting up trap tests.
//
private struct TrapContext {
/// PC: the routine, or the call to it.
///
	let programCounter: UInt16

/// SP.
///
	let stackPointer: UInt16

/// A: the flag byte.
///
	let expectedFlag: UInt8

/// IX: where the bytes go.
///
	let destinationAddress: UInt16

/// DE: how many bytes.
///
	let requestedLength: UInt16

/// Carry: set to load, clear to verify.
///
	let carrySet: Bool
}

private extension Z80CPU {
/// Sets the registers a tape routine takes.
///
/// - Parameters:
///   - context: The registers.
///
	mutating func install(_ context: TrapContext) {
		pc = context.programCounter
		sp = context.stackPointer
		a = context.expectedFlag
		ix = context.destinationAddress
		de = context.requestedLength
		f = context.carrySet ? f | Flag.carry : f & ~Flag.carry
	}
}
