//
//  Spectrum.swift
//  ZXSwift
//
//  Created by Matt Cox on 06/06/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

public enum ZXInputEvent: Sendable, Equatable, Codable {
	case keyDown(ZXKey)
	case keyUp(ZXKey)
	case clearAllKeys
	case setKempston(ZXKempstonJoystickState)
}

public struct ZXStartupKeyboardInputReadiness: Sendable, Equatable {
	public enum State: String, Sendable, Equatable {
		case ready
		case pendingInputQueue
		case waitingForROMLoop
		case waitingForSystemVariables
		case waitingForEditorTerminator
	}

	public let state: State
	public let programCounter: UInt16
	public let pendingInputEventCount: Int
	public let progPointer: UInt16
	public let eLinePointer: UInt16
	public let workspPointer: UInt16
	public let editorTerminatorByte: UInt8

	public var isReady: Bool {
		state == .ready
	}
}

public struct ZXTapeRuntimeDiagnostics: Sendable, Equatable, Codable {
	public var fastLoadTrapHits: UInt64 = 0
	public var fastLoadTrapSuccessfulBlocks: UInt64 = 0
	public var fastLoadTrapConsumedBlocks: UInt64 = 0
	public var fastSaveTrapHits: UInt64 = 0
	public var lastTrapProgramCounter: UInt16? = nil
	public var lastTransferredBytes: UInt16 = 0
}

public enum ZXFastTapeTrapPolicy: String, Sendable, Equatable, Codable {
	case automatic
	case enabled
	case disabled
}

public final class ZXSpectrum: Z80CompatibleVirtualMachine {
	public let model: Model
	public let processor: Z80
	public var memory: any Z80CompatibleMemoryBus

	/// The ULA's ports, keyboard, border, beeper and (on the 128K) AY chip.
	///
	/// Stored as its concrete type so the machine can use it directly, without
	/// casting `ports` and copying the whole bus several times per instruction.
	var io: ZXIOBus

	/// The CPU's view of the I/O ports: a small handle that forwards to `io`.
	public var ports: any Z80CompatibleIOBus {
		get {
			ZXPortAccess(machine: self)
		}
		set {
			// Reads and writes through a `ZXPortAccess` have already reached
			// `io`; only a whole replacement bus needs storing.
			if let bus = newValue as? ZXIOBus {
				io = bus
			}
		}
	}

	public private(set) var totalCycles: UInt64 = 0

	private var pendingFrame: FrameBuffer<UInt32>?
	private var pendingAudio: AudioBuffer<Int16>?
	private var cyclesUntilFrame: Int
	private var audioCycleAccumulator: Int = 0
	private var audioSynthesisCycleAccumulator: Int = 0
	private var audioSynthesisPendingCycles: Int = 0
	private var frameCounter: UInt64 = 0
	private var tapeDeck = ZXTapeDeck()
	private var tapeSignalPlayer = ZXTapeSignalPlayer()
	private var tapePlaybackActive: Bool = false
	private var tapeHasNonFastLoadBlocks: Bool = false
	private var tapeReadActivityScore: Int = 0
	private var tapeRuntimeDiagnostics = ZXTapeRuntimeDiagnostics()
	private var pendingInputEvents: [ZXInputEvent] = []

	/// Whether the RAM bank paged in at `C000` is contended. Cached because
	/// it's needed every instruction but only changes when paging does.
	private var highBankContended = false

	/// The tape deck revision the idle tape signal was last synchronised to,
	/// or `nil` when it needs synchronising.
	private var idleTapeSignalRevision: Int?
	private var host60HzCycleAccumulator: Int = 0
	private var host60HzCycleDebt: Int = 0
	private let instructionContentionTracer: ZXInstructionContentionTracer
	public var tzxSelectChoicePolicy: ZXTapeImage.TZXSelectChoicePolicy
	public var fastTapeTrapPolicy: ZXFastTapeTrapPolicy = .enabled
	@available(*, deprecated, message: "Use fastTapeTrapPolicy instead.")
	public var fastTapeTrapsEnabled: Bool {
		get { fastTapeTrapPolicy == .enabled }
		set { fastTapeTrapPolicy = newValue ? .enabled : .disabled }
	}

	private static let fastTapeLoadTrapAddresses: Set<UInt16> = [0x0556, 0x0562]
	private static let fastTapeLoadTrapCallSites: Set<UInt16> = [0x076E, 0x0802]
	private static let fastTapeSaveTrapAddress: UInt16 = 0x04C2
	private static let fastTapeLoadTrapCycles = 64
	private static let tapeReadActivityScorePerRead = 8
	private static let tapeReadActivityDecayPerPoll = 3
	private static let tapeReadActivityStartThreshold = 64
	private static let romUpperBoundExclusive: UInt16 = 0x4000
	private static let ramLowerBoundInclusive: UInt16 = 0x4000

	private enum SpectrumSystemVariable {
		static let prog: UInt16 = 0x5C53
		static let eLine: UInt16 = 0x5C59
		static let worksp: UInt16 = 0x5C61
	}

	public init(
		model: Model,
		romProvider: any ROMProvider = BundleROMProvider(),
		tzxSelectChoicePolicy: ZXTapeImage.TZXSelectChoicePolicy = .firstOption
	) throws {
		self.model = model
		self.processor = Z80(clockRate: Measurement(value: Double(model.cpuClockHz), unit: .hertz))
		self.io = ZXIOBus(supportsAY: model == .spectrum128k)
		self.cyclesUntilFrame = model.cyclesPerFrame
		self.instructionContentionTracer = ZXInstructionContentionTracer(model: model)
		self.tzxSelectChoicePolicy = tzxSelectChoicePolicy

		let rom = try romProvider.romData(for: model)
		switch model {
			case .spectrum16K:
				self.memory = try ZXMemoryBus16(rom: rom)
			case .spectrum48K:
				self.memory = try ZXMemoryBus48(rom: rom)
			case .spectrum128k:
				self.memory = try ZXMemoryBus128(rom: rom)
		}

		attachContentionTraceSink()
	}

	public func consumeFrameIfReady() -> FrameBuffer<UInt32>? {
		defer {
			pendingFrame = nil
		}
		return pendingFrame
	}

	public func consumeAudioIfReady() -> AudioBuffer<Int16>? {
		defer {
			pendingAudio = nil
		}
		return pendingAudio
	}

	public var borderColor: UInt8 {
		io.borderColor
	}

	public var remainingTapeBlocks: Int {
		tapeDeck.remainingBlocks
	}

	public var tapeDiagnostics: ZXTapeRuntimeDiagnostics {
		tapeRuntimeDiagnostics
	}

	public func insertTape(data: Data) throws {
		let tape = try ZXTapeImage(
			data: data,
			tzxParsingOptions: .init(
				stopTapeIf48K: model == .spectrum48K,
				selectChoicePolicy: tzxSelectChoicePolicy
			)
		)
		tapeHasNonFastLoadBlocks = tape.blocks.contains(where: { !$0.isFastLoadTrapCompatible })
		tapeDeck.insert(tape)
		tapePlaybackActive = false
		updateTapeEarInputSignal(forCycles: 0)
	}

	public func insertTape(_ tape: ZXTapeImage) {
		tapeHasNonFastLoadBlocks = tape.blocks.contains(where: { !$0.isFastLoadTrapCompatible })
		tapeDeck.insert(tape)
		tapePlaybackActive = false
		updateTapeEarInputSignal(forCycles: 0)
	}

	public func ejectTape() {
		tapeDeck.eject()
		tapePlaybackActive = false
		tapeHasNonFastLoadBlocks = false
		updateTapeEarInputSignal(forCycles: 0)
	}

	public func makeTapeImage() -> ZXTapeImage? {
		tapeDeck.makeTapeImage()
	}

	public func makeTapeData() -> Data? {
		tapeDeck.makeTapeImage()?.encodedTAPData()
	}

	public func keyDown(_ key: ZXKey) {
		enqueueInput(.keyDown(key))
	}

	public func keyUp(_ key: ZXKey) {
		enqueueInput(.keyUp(key))
	}

	public func clearAllKeys() {
		enqueueInput(.clearAllKeys)
	}

	public func setKempstonState(_ state: ZXKempstonJoystickState) {
		enqueueInput(.setKempston(state))
	}

	public func enqueueInput(_ event: ZXInputEvent) {
		pendingInputEvents.append(event)
	}

	/// Reports whether startup keyboard automation can safely inject BASIC input.
	///
	/// This is intended for boot-time scripted input (for example auto-typing
	/// `LOAD ""`), not for game-time controls.
	public var startupKeyboardInputReadiness: ZXStartupKeyboardInputReadiness {
		let programCounter = processor.registers.PC.value
		let pendingInputEventCount = pendingInputEvents.count
		let progPointer = readUInt16(at: SpectrumSystemVariable.prog)
		let eLinePointer = readUInt16(at: SpectrumSystemVariable.eLine)
		let workspPointer = readUInt16(at: SpectrumSystemVariable.worksp)
		let editorTerminatorByte = memory.read(eLinePointer)

		let state: ZXStartupKeyboardInputReadiness.State
		if pendingInputEventCount > 0 {
			state = .pendingInputQueue
		}
		else if programCounter >= Self.romUpperBoundExclusive {
			state = .waitingForROMLoop
		}
		else if !isPlausibleEditorState(prog: progPointer, eLine: eLinePointer, worksp: workspPointer) {
			state = .waitingForSystemVariables
		}
		else if editorTerminatorByte != 0x0D {
			state = .waitingForEditorTerminator
		}
		else {
			state = .ready
		}

		return ZXStartupKeyboardInputReadiness(
			state: state,
			programCounter: programCounter,
			pendingInputEventCount: pendingInputEventCount,
			progPointer: progPointer,
			eLinePointer: eLinePointer,
			workspPointer: workspPointer,
			editorTerminatorByte: editorTerminatorByte
		)
	}

	public var isStartupKeyboardInputReady: Bool {
		startupKeyboardInputReadiness.isReady
	}

	/// Returns the next cycle budget for a host-driven 60Hz update tick.
	///
	/// This preserves fractional cycles across calls so 60 ticks represent
	/// exactly one second of emulated CPU time.
	public func nextHostFrameCycleBudget60Hz() -> Int {
		host60HzCycleAccumulator += model.cpuClockHz
		let budget = host60HzCycleAccumulator / 60
		host60HzCycleAccumulator %= 60
		return budget
	}

	/// Steps the machine using the next host-driven 60Hz cycle budget.
	public func stepHostFrame60Hz() throws -> MachineStepResult {
		let idealBudget = nextHostFrameCycleBudget60Hz()
		let requestedBudget = max(0, idealBudget - host60HzCycleDebt)
		let result = try step(cycleBudget: requestedBudget)
		host60HzCycleDebt += result.cyclesExecuted - idealBudget
		return result
	}

	private func readUInt16(at address: UInt16) -> UInt16 {
		let low = UInt16(memory.read(address))
		let high = UInt16(memory.read(address &+ 1))
		return low | (high << 8)
	}

	private func isPlausibleEditorState(prog: UInt16, eLine: UInt16, worksp: UInt16) -> Bool {
		guard prog >= Self.ramLowerBoundInclusive else {
			return false
		}
		guard eLine >= Self.ramLowerBoundInclusive else {
			return false
		}
		guard worksp >= Self.ramLowerBoundInclusive else {
			return false
		}
		guard prog <= eLine else {
			return false
		}
		return eLine <= worksp
	}

	private func flushInputEvents() {
		guard !pendingInputEvents.isEmpty else {
			return
		}

		let events = pendingInputEvents
		pendingInputEvents.removeAll(keepingCapacity: true)
		mutateIOBus { bus in
			for event in events {
				switch event {
					case .keyDown(let key):
						bus.setKey(key, pressed: true)
					case .keyUp(let key):
						bus.setKey(key, pressed: false)
					case .clearAllKeys:
						bus.clearAllKeys()
					case .setKempston(let state):
						bus.setKempstonState(state)
				}
			}
		}
	}

	private func mutateIOBus(_ mutate: (inout ZXIOBus) -> Void) {
		mutate(&io)
	}

	private var areFastTapeTrapsActive: Bool {
		switch fastTapeTrapPolicy {
			case .automatic:
				return !tapeHasNonFastLoadBlocks
			case .enabled:
				return true
			case .disabled:
				return false
		}
	}

	private func attachContentionTraceSink() {
		switch model {
			case .spectrum16K:
				if var memory16 = memory as? ZXMemoryBus16 {
					memory16.contentionTraceSink = instructionContentionTracer
					memory = memory16
				}
			case .spectrum48K:
				if var memory48 = memory as? ZXMemoryBus48 {
					memory48.contentionTraceSink = instructionContentionTracer
					memory = memory48
				}
			case .spectrum128k:
				if var memory128 = memory as? ZXMemoryBus128 {
					memory128.contentionTraceSink = instructionContentionTracer
					memory = memory128
				}
		}

		io.contentionTraceSink = instructionContentionTracer
	}
}

extension ZXSpectrum: ClockedMachine {
	public func step(cycleBudget: Int) throws -> MachineStepResult {
		precondition(cycleBudget >= 0, "cycleBudget must be positive")

		guard cycleBudget > 0 else {
			return MachineStepResult(cyclesExecuted: 0)
		}

		attachContentionTraceSink()
		refreshHighBankContention() // `memory` may have been replaced since the last step
		flushInputEvents()
		updateTapeEarInputSignal(forCycles: 0)

		var cyclesExecuted = 0
		var interruptRequested = false
		var generatedAudioSamples: [Int16] = []
		generatedAudioSamples.reserveCapacity((cycleBudget * model.audioSampleRate / model.cpuClockHz) + 2)
		while cyclesExecuted < cycleBudget {
			updateTapePlaybackActivationIfNeeded()
			let fastTapeTrapsActive = areFastTapeTrapsActive

			if fastTapeTrapsActive, executeFastTapeSaveTrapIfNeeded() {
				let trapCycles = Self.fastTapeLoadTrapCycles
				cyclesExecuted += trapCycles
				if advanceRuntimeClock(by: trapCycles, generatedAudioSamples: &generatedAudioSamples) {
					interruptRequested = true
				}
				continue
			}

			if fastTapeTrapsActive, executeFastTapeLoadTrapIfNeeded() {
				let trapCycles = Self.fastTapeLoadTrapCycles
				cyclesExecuted += trapCycles
				if advanceRuntimeClock(by: trapCycles, generatedAudioSamples: &generatedAudioSamples) {
					interruptRequested = true
				}
				continue
			}

			let cycles = try stepCPUInstructionWithContention()
			cyclesExecuted += cycles
			applyPending128PagingIfNeeded()
			if advanceRuntimeClock(by: cycles, generatedAudioSamples: &generatedAudioSamples) {
				interruptRequested = true
			}
		}

		var audioSamplesProduced = 0
		if pendingAudio == nil && !generatedAudioSamples.isEmpty {
			audioSamplesProduced = generatedAudioSamples.count
			pendingAudio = AudioBuffer(
				sampleRate: model.audioSampleRate,
				channels: 1,
				samples: generatedAudioSamples,
				timestampCycles: totalCycles
			)
		}

		return MachineStepResult(
			cyclesExecuted: cyclesExecuted,
			interruptRequested: interruptRequested,
			frameReady: pendingFrame != nil,
			audioSamplesProduced: audioSamplesProduced
		)
	}

	private func stepCPUInstructionWithContention() throws -> Int {
		let frameCycle = Int(totalCycles % UInt64(model.cyclesPerFrame))
		let highBankContended = isCurrent128HighBankContended()
		instructionContentionTracer.beginInstruction(
			frameCycle: frameCycle,
			highBankContended: highBankContended
		)

		let baseCycles = try processor.step(using: self)
		let contentionCycles = instructionContentionTracer.contentionCycles(baseCycles: baseCycles)
		return baseCycles + contentionCycles
	}

	private func isCurrent128HighBankContended() -> Bool {
		highBankContended
	}

	/// Recomputes ``highBankContended`` after anything that can change paging.
	private func refreshHighBankContention() {
		guard model == .spectrum128k, let memory128 = memory as? ZXMemoryBus128 else {
			highBankContended = false
			return
		}
		highBankContended = memory128.isCurrentHighRAMBankContended()
	}

	private func advanceRuntimeClock(by cycles: Int, generatedAudioSamples: inout [Int16]) -> Bool {
		guard cycles > 0 else {
			return false
		}

		var remainingCycles = cycles
		var interruptRequested = false

		while remainingCycles > 0 {
			let frameBoundaryCycles = max(1, cyclesUntilFrame)
			let tapeBoundaryCycles = nextTapeTransitionDeadlineCycles()
			let chunk = max(1, min(remainingCycles, min(frameBoundaryCycles, tapeBoundaryCycles)))

			appendAudioSamples(forCycles: chunk, into: &generatedAudioSamples)
			updateTapeEarInputSignal(forCycles: chunk)
			totalCycles &+= UInt64(chunk)
			if advanceVideoClock(by: chunk) {
				interruptRequested = true
			}
			remainingCycles -= chunk
		}

		return interruptRequested
	}

	private func nextTapeTransitionDeadlineCycles() -> Int {
		guard tapePlaybackActive else {
			return Int.max
		}
		guard let currentBlock = tapeDeck.currentBlock else {
			return Int.max
		}
		guard let cycles = tapeSignalPlayer.cyclesUntilNextTransition(currentBlock: currentBlock) else {
			return Int.max
		}
		return max(1, cycles)
	}

	private func advanceVideoClock(by cycles: Int) -> Bool {
		cyclesUntilFrame -= cycles
		var producedFrame = false

		while cyclesUntilFrame <= 0 {
			frameCounter &+= 1
			// Keep the most recent produced frame available for consumers.
			pendingFrame = ZXVideoRenderer.render(
				memory: memory,
				frameIndex: frameCounter,
				timestampCycles: totalCycles,
				borderColor: borderColor
			)
			processor.requestMaskableInterrupt()
			cyclesUntilFrame += model.cyclesPerFrame
			producedFrame = true
		}

		return producedFrame
	}

	private func appendAudioSamples(forCycles cycles: Int, into samples: inout [Int16]) {
		audioSynthesisPendingCycles += cycles
		audioCycleAccumulator += cycles * model.audioSampleRate
		let sampleCount = audioCycleAccumulator / model.cpuClockHz
		audioCycleAccumulator %= model.cpuClockHz
		guard sampleCount > 0 else {
			return
		}

		samples.reserveCapacity(samples.count + sampleCount)
		for _ in 0..<sampleCount {
			audioSynthesisCycleAccumulator += model.cpuClockHz
			let idealCycles = audioSynthesisCycleAccumulator / model.audioSampleRate
			audioSynthesisCycleAccumulator %= model.audioSampleRate
			let synthesisCycles = min(audioSynthesisPendingCycles, max(0, idealCycles))
			audioSynthesisPendingCycles -= synthesisCycles

			let ayLevel = io.advanceAY(cycles: synthesisCycles)
			let beeperLevel = io.beeperHigh ? 0.75 : -0.75
			let mixedLevel = max(-1.0, min(1.0, (beeperLevel * 0.55) + (ayLevel * 0.45)))
			let sample = Int16((mixedLevel * 14_000.0).rounded())
			samples.append(sample)
		}

	}

	private func executeFastTapeLoadTrapIfNeeded() -> Bool {
		guard tapeDeck.remainingBlocks > 0 else {
			return false
		}
		guard let currentBlock = tapeDeck.currentBlock else {
			return false
		}
		guard currentBlock.isFastLoadTrapCompatible else {
			return false
		}

		let trapContext = processor.makeTrapContext()
		let programCounter = trapContext.programCounter
		let trapsAtLoadEntry = Self.fastTapeLoadTrapAddresses.contains(programCounter)
		let trapsAtCallSite = Self.fastTapeLoadTrapCallSites.contains(programCounter)
		guard trapsAtLoadEntry || trapsAtCallSite else {
			return false
		}
		if fastTapeTrapPolicy == .automatic,
			trapsAtLoadEntry,
			!isAutomaticFastLoadEntryTrapAllowed(stackPointer: trapContext.stackPointer)
		{
			return false
		}
		tapeRuntimeDiagnostics.fastLoadTrapHits &+= 1
		tapeRuntimeDiagnostics.lastTrapProgramCounter = programCounter

		guard let block = tapeDeck.consumeNextBlock() else {
			return false
		}
		tapeRuntimeDiagnostics.fastLoadTrapConsumedBlocks &+= 1
		armSignalPlaybackForFollowingNonFastBlockIfNeeded()
		updateTapeEarInputSignal(forCycles: 0)

		let expectedFlag = trapContext.expectedFlag
		let requestedLength = Int(trapContext.requestedLength)
		let shouldLoadData = trapContext.carrySet
		let stackPointer: UInt16
		if trapsAtCallSite {
			let returnAddress = programCounter &+ 3
			stackPointer = trapContext.stackPointer &- 2
			memory.write(value: returnAddress, to: stackPointer)
			processor.installTrapContext(
				.init(
					programCounter: trapContext.programCounter,
					stackPointer: stackPointer,
					expectedFlag: expectedFlag,
					destinationAddress: trapContext.destinationAddress,
					requestedLength: trapContext.requestedLength,
					carrySet: trapContext.carrySet
				)
			)
		}
		else {
			stackPointer = trapContext.stackPointer
		}

		let consumedBytes = min(requestedLength, block.payload.count)
		var success = block.isChecksumValid && block.flag == expectedFlag && block.payload.count >= requestedLength

		if success {
			tapeRuntimeDiagnostics.fastLoadTrapSuccessfulBlocks &+= 1
			if shouldLoadData {
				for index in 0..<consumedBytes {
					let address = trapContext.destinationAddress &+ UInt16(index)
					memory.write(address, block.payload[block.payload.startIndex + index])
				}
			}
			else {
				for index in 0..<consumedBytes {
					let address = trapContext.destinationAddress &+ UInt16(index)
					if memory.read(address) != block.payload[block.payload.startIndex + index] {
						success = false
						break
					}
				}
			}
		}

		tapeRuntimeDiagnostics.lastTransferredBytes = UInt16(clamping: consumedBytes)
		completeFastTapeLoad(success: success, bytesTransferred: consumedBytes, stackPointer: stackPointer)
		return true
	}

	private func isAutomaticFastLoadEntryTrapAllowed(stackPointer: UInt16) -> Bool {
		let returnAddress: UInt16 = memory.read(valueOfType: UInt16.self, from: stackPointer)
		let callSite = returnAddress &- 3
		return Self.fastTapeLoadTrapCallSites.contains(callSite)
	}

	private func armSignalPlaybackForFollowingNonFastBlockIfNeeded() {
		guard !tapePlaybackActive else {
			return
		}
		guard let nextBlock = tapeDeck.currentBlock else {
			return
		}
		guard !nextBlock.isFastLoadTrapCompatible else {
			return
		}
		tapeReadActivityScore = 0
		tapePlaybackActive = true
	}

	private func executeFastTapeSaveTrapIfNeeded() -> Bool {
		guard processor.registers.PC.value == Self.fastTapeSaveTrapAddress else {
			return false
		}
		let trapContext = processor.makeTrapContext()
		tapeRuntimeDiagnostics.fastSaveTrapHits &+= 1
		tapeRuntimeDiagnostics.lastTrapProgramCounter = trapContext.programCounter

		let byteCount = Int(trapContext.requestedLength)
		var payload = Data()
		payload.reserveCapacity(byteCount)
		for index in 0..<byteCount {
			let address = trapContext.destinationAddress &+ UInt16(index)
			payload.append(memory.read(address))
		}

		tapeDeck.append(flag: trapContext.expectedFlag, payload: payload)
		updateTapeEarInputSignal(forCycles: 0)
		tapeRuntimeDiagnostics.lastTransferredBytes = UInt16(clamping: byteCount)
		completeFastTapeLoad(success: true, bytesTransferred: byteCount, stackPointer: trapContext.stackPointer)
		return true
	}

	private func updateTapePlaybackActivationIfNeeded() {
		guard tapeDeck.remainingBlocks > 0 else {
			tapeReadActivityScore = 0
			return
		}
		guard let currentBlock = tapeDeck.currentBlock else {
			tapeReadActivityScore = 0
			return
		}
		guard !tapePlaybackActive else {
			return
		}
		guard !currentBlock.isFastLoadTrapCompatible || !areFastTapeTrapsActive else {
			tapeReadActivityScore = 0
			return
		}

		pollTapeReadActivity()

		if tapeReadActivityScore >= Self.tapeReadActivityStartThreshold {
			tapeReadActivityScore = 0
			tapePlaybackActive = true
			return
		}

		let programCounter = processor.makeTrapContext().programCounter
		if Self.fastTapeLoadTrapAddresses.contains(programCounter)
			|| Self.fastTapeLoadTrapCallSites.contains(programCounter)
			|| programCounter == Self.fastTapeSaveTrapAddress
		{
			tapeReadActivityScore = 0
			tapePlaybackActive = true
		}
	}

	private func pollTapeReadActivity() {
		let ulaReads = io.consumeULAPortReadCount()
		let tapeOutputHigh = io.tapeOutputHigh

		if ulaReads > 0 {
			tapeReadActivityScore += ulaReads * Self.tapeReadActivityScorePerRead
		}
		else {
			tapeReadActivityScore = max(0, tapeReadActivityScore - Self.tapeReadActivityDecayPerPoll)
		}

		if tapeOutputHigh {
			tapeReadActivityScore += Self.tapeReadActivityScorePerRead
		}
	}

	private func updateTapeEarInputSignal(forCycles cycles: Int) {
		guard tapePlaybackActive else {
			// While idle, the player's output only changes when the deck does,
			// so skip the work (which compares whole tape blocks) if nothing
			// has changed since the last idle update.
			guard idleTapeSignalRevision != tapeDeck.revision else {
				return
			}
			idleTapeSignalRevision = tapeDeck.revision
			let idleResult = tapeSignalPlayer.advance(cycles: 0, currentBlock: tapeDeck.currentBlock)
			mutateIOBus { bus in
				bus.setEarInputHigh(idleResult.earHigh)
			}
			return
		}

		idleTapeSignalRevision = nil // the player is moving; resync when idle again
		var remainingCycles = max(0, cycles)
		var latestEarHigh = true
		var iterationGuard = 0

		while iterationGuard < 4_096 {
			iterationGuard += 1
			let result = tapeSignalPlayer.advance(cycles: remainingCycles, currentBlock: tapeDeck.currentBlock)
			latestEarHigh = result.earHigh
			if remainingCycles > 0 {
				remainingCycles = max(0, remainingCycles - result.cyclesConsumed)
			}

			guard result.blockCompleted else {
				break
			}
			_ = tapeDeck.consumeNextBlock()
			if let nextBlock = tapeDeck.currentBlock, nextBlock.isFastLoadTrapCompatible {
				tapePlaybackActive = false
				tapeReadActivityScore = 0
				break
			}
		}
		if tapeDeck.remainingBlocks == 0 {
			tapePlaybackActive = false
			tapeReadActivityScore = 0
		}

		mutateIOBus { bus in
			bus.setEarInputHigh(latestEarHigh)
		}
	}

	private func completeFastTapeLoad(success: Bool, bytesTransferred: Int, stackPointer: UInt16) {
		let returnAddress: UInt16 = memory.read(valueOfType: UInt16.self, from: stackPointer)
		processor.applyFastTapeLoadTrapResult(
			success: success,
			bytesTransferred: UInt16(clamping: bytesTransferred),
			returnAddress: returnAddress
		)
	}

	private func applyPending128PagingIfNeeded() {
		guard model == .spectrum128k else {
			return
		}

		guard let pageValue = io.consumePending128PagingValue() else {
			return
		}

		guard var memory128 = memory as? ZXMemoryBus128 else {
			return
		}

		memory128.applyPaging(value: pageValue)
		memory = memory128
		refreshHighBankContention()
	}
}

extension ZXSpectrum: Resettable {
	public func reset() {
		processor.reset()
		memory.reset()
		io.reset()
		refreshHighBankContention()
		idleTapeSignalRevision = nil
		totalCycles = 0
		pendingFrame = nil
		pendingAudio = nil
		cyclesUntilFrame = model.cyclesPerFrame
		audioCycleAccumulator = 0
		audioSynthesisCycleAccumulator = 0
		audioSynthesisPendingCycles = 0
		frameCounter = 0
		host60HzCycleAccumulator = 0
		host60HzCycleDebt = 0
		tapeDeck.eject()
		tapeSignalPlayer.reset()
		tapePlaybackActive = false
		tapeHasNonFastLoadBlocks = false
		tapeReadActivityScore = 0
		tapeRuntimeDiagnostics = ZXTapeRuntimeDiagnostics()
		pendingInputEvents.removeAll(keepingCapacity: false)
		updateTapeEarInputSignal(forCycles: 0)
	}
}

public extension ZXSpectrum {
	struct Snapshot: Sendable, Codable {
		enum MemorySnapshot: Sendable, Codable {
			case spectrum16(ZXMemoryBus16.Snapshot)
			case spectrum48(ZXMemoryBus48.Snapshot)
			case spectrum128(ZXMemoryBus128.Snapshot)
		}

		let model: Model
		let processorState: Z80.State
		let memorySnapshot: MemorySnapshot
		let ioSnapshot: ZXIOBus.Snapshot
		let totalCycles: UInt64
		let pendingFrame: FrameBuffer<UInt32>?
		let pendingAudio: AudioBuffer<Int16>?
		let cyclesUntilFrame: Int
		let audioCycleAccumulator: Int
		let audioSynthesisCycleAccumulator: Int?
		let audioSynthesisPendingCycles: Int?
		let frameCounter: UInt64
		let host60HzCycleAccumulator: Int
		let host60HzCycleDebt: Int
		let tapeReadActivityScore: Int?
		let fastTapeTrapPolicy: ZXFastTapeTrapPolicy?
		let tapeDeckSnapshot: ZXTapeDeck.Snapshot
		let tapeSignalPlayerSnapshot: ZXTapeSignalPlayer.Snapshot
		let tapePlaybackActive: Bool
		let tapeRuntimeDiagnostics: ZXTapeRuntimeDiagnostics
		let pendingInputEvents: [ZXInputEvent]
	}
}

extension ZXSpectrum: SnapshotCodableMachine {
	public func makeSnapshot() -> Snapshot {
		return Snapshot(
			model: model,
			processorState: processor.makeState(),
			memorySnapshot: makeMemorySnapshot(),
			ioSnapshot: io.makeSnapshot(),
			totalCycles: totalCycles,
			pendingFrame: pendingFrame,
			pendingAudio: pendingAudio,
			cyclesUntilFrame: cyclesUntilFrame,
			audioCycleAccumulator: audioCycleAccumulator,
			audioSynthesisCycleAccumulator: audioSynthesisCycleAccumulator,
			audioSynthesisPendingCycles: audioSynthesisPendingCycles,
			frameCounter: frameCounter,
			host60HzCycleAccumulator: host60HzCycleAccumulator,
			host60HzCycleDebt: host60HzCycleDebt,
			tapeReadActivityScore: tapeReadActivityScore,
			fastTapeTrapPolicy: fastTapeTrapPolicy,
			tapeDeckSnapshot: tapeDeck.makeSnapshot(),
			tapeSignalPlayerSnapshot: tapeSignalPlayer.makeSnapshot(),
			tapePlaybackActive: tapePlaybackActive,
			tapeRuntimeDiagnostics: tapeRuntimeDiagnostics,
			pendingInputEvents: pendingInputEvents
		)
	}

	public func restore(snapshot: Snapshot) throws {
		guard snapshot.model == model else {
			throw ZXError.invalidSnapshot(
				reason: "Snapshot model mismatch. Snapshot is \(snapshot.model.displayName), machine is \(model.displayName)."
			)
		}

		processor.restore(state: snapshot.processorState)
		try restoreMemory(from: snapshot.memorySnapshot)
		refreshHighBankContention()
		idleTapeSignalRevision = nil

		try io.restore(snapshot: snapshot.ioSnapshot)

		totalCycles = snapshot.totalCycles
		pendingFrame = snapshot.pendingFrame
		pendingAudio = snapshot.pendingAudio
		cyclesUntilFrame = snapshot.cyclesUntilFrame
		audioCycleAccumulator = snapshot.audioCycleAccumulator
		audioSynthesisCycleAccumulator = snapshot.audioSynthesisCycleAccumulator ?? 0
		audioSynthesisPendingCycles = snapshot.audioSynthesisPendingCycles ?? 0
		frameCounter = snapshot.frameCounter
		host60HzCycleAccumulator = snapshot.host60HzCycleAccumulator
		host60HzCycleDebt = snapshot.host60HzCycleDebt
		tapeReadActivityScore = snapshot.tapeReadActivityScore ?? 0
		fastTapeTrapPolicy = snapshot.fastTapeTrapPolicy ?? .enabled
		try tapeDeck.restore(snapshot: snapshot.tapeDeckSnapshot)
		tapeHasNonFastLoadBlocks = snapshot.tapeDeckSnapshot.blocks.contains(where: { !$0.isFastLoadTrapCompatible })
		tapeSignalPlayer.restore(snapshot: snapshot.tapeSignalPlayerSnapshot)
		tapePlaybackActive = snapshot.tapePlaybackActive
		tapeRuntimeDiagnostics = snapshot.tapeRuntimeDiagnostics
		pendingInputEvents = snapshot.pendingInputEvents
		updateTapeEarInputSignal(forCycles: 0)
	}

	private func makeMemorySnapshot() -> Snapshot.MemorySnapshot {
		switch model {
			case .spectrum16K:
				guard let memory16 = memory as? ZXMemoryBus16 else {
					preconditionFailure("Unexpected memory bus type \(type(of: memory)); expected ZXMemoryBus16.")
				}
				return .spectrum16(memory16.makeSnapshot())
			case .spectrum48K:
				guard let memory48 = memory as? ZXMemoryBus48 else {
					preconditionFailure("Unexpected memory bus type \(type(of: memory)); expected ZXMemoryBus48.")
				}
				return .spectrum48(memory48.makeSnapshot())
			case .spectrum128k:
				guard let memory128 = memory as? ZXMemoryBus128 else {
					preconditionFailure("Unexpected memory bus type \(type(of: memory)); expected ZXMemoryBus128.")
				}
				return .spectrum128(memory128.makeSnapshot())
		}
	}

	private func restoreMemory(from snapshot: Snapshot.MemorySnapshot) throws {
		switch snapshot {
			case .spectrum16(let snapshot16):
				guard var memory16 = memory as? ZXMemoryBus16 else {
					throw ZXError.invalidSnapshot(
						reason: "Unexpected memory bus type \(type(of: memory)); expected ZXMemoryBus16."
					)
				}
				try memory16.restore(snapshot: snapshot16)
				memory = memory16
			case .spectrum48(let snapshot48):
				guard var memory48 = memory as? ZXMemoryBus48 else {
					throw ZXError.invalidSnapshot(
						reason: "Unexpected memory bus type \(type(of: memory)); expected ZXMemoryBus48."
					)
				}
				try memory48.restore(snapshot: snapshot48)
				memory = memory48
			case .spectrum128(let snapshot128):
				guard var memory128 = memory as? ZXMemoryBus128 else {
					throw ZXError.invalidSnapshot(
						reason: "Unexpected memory bus type \(type(of: memory)); expected ZXMemoryBus128."
					)
				}
				try memory128.restore(snapshot: snapshot128)
				memory = memory128
		}
	}
}
