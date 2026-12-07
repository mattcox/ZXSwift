//
//  Spectrum.swift
//  ZXSwift
//
//  Created by Matt Cox on 06/06/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import AY38910
import Z80Core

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

/// A Spectrum for the desktop apps: a ``ZXMachine`` plus tapes, host-frame
/// pacing, RGBA video, audio buffers, input queueing and snapshots.
///
/// The machine itself (CPU, memory, ULA, sound) lives in ZXCore, which builds
/// for the hardware box too. This class adds what only a desktop needs.
public final class ZXSpectrum {
	public let model: Model

	/// The emulated hardware.
	var machine: ZXMachine

	public private(set) var totalCycles: UInt64 = 0

	private var pendingFrame: FrameBuffer<UInt32>?
	private var pendingAudio: AudioBuffer<Int16>?
	private var hostFrames: HostFrameBudget
	private var tapeDeck = ZXTapeDeck()
	private var tapeSignalPlayer = ZXTapeSignalPlayer()
	private var tapePlaybackActive: Bool = false
	private var tapeHasNonFastLoadBlocks: Bool = false
	private var tapeReadActivityScore: Int = 0
	private var tapeRuntimeDiagnostics = ZXTapeRuntimeDiagnostics()
	private var pendingInputEvents: [ZXInputEvent] = []

	/// The tape deck revision the idle tape signal was last synchronised to,
	/// or `nil` when it needs synchronising.
	private var idleTapeSignalRevision: Int?
	public var tzxSelectChoicePolicy: ZXTapeImage.TZXSelectChoicePolicy
	public var fastTapeTrapPolicy: ZXFastTapeTrapPolicy = .enabled
	@available(*, deprecated, message: "Use fastTapeTrapPolicy instead.")
	public var fastTapeTrapsEnabled: Bool {
		get { fastTapeTrapPolicy == .enabled }
		set { fastTapeTrapPolicy = newValue ? .enabled : .disabled }
	}

	/// The T-states a tape trap takes in place of the ROM routine.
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
		let rom = try romProvider.romData(for: model)
		guard rom.count == model.romSize else {
			throw ZXError.invalidROMSize(model: model, expected: model.romSize, actual: rom.count)
		}
		self.model = model
		self.machine = ZXMachine(model: model, rom: [UInt8](rom))
		self.hostFrames = HostFrameBudget(cyclesPerSecond: model.cpuClockHz, framesPerSecond: 60)
		self.tzxSelectChoicePolicy = tzxSelectChoicePolicy
	}

	// MARK: - Hardware access

	/// The Z80's registers and interrupt state.
	public var cpu: Z80CPU {
		get { machine.cpu }
		set { machine.cpu = newValue }
	}

	/// Memory as the CPU sees it, through the current paging, without
	/// contention. Writes to ROM are ignored.
	public var memory: MemoryAccess {
		MemoryAccess(spectrum: self)
	}

	/// The I/O ports as the CPU sees them, without contention. Writes take
	/// effect at once (a paging write pages immediately).
	public var ports: PortAccess {
		PortAccess(spectrum: self)
	}

	/// A view of the machine's memory, through the CPU's current mapping.
	public struct MemoryAccess {
		unowned let spectrum: ZXSpectrum

		public func read(_ address: UInt16) -> UInt8 {
			spectrum.machine.bus.memory.read(address)
		}

		public func write(_ address: UInt16, _ value: UInt8) {
			spectrum.machine.bus.memory.write(address, value)
		}

		/// Reads a little-endian word.
		public func readWord(_ address: UInt16) -> UInt16 {
			UInt16(read(address)) | UInt16(read(address &+ 1)) << 8
		}

		/// Writes a little-endian word.
		public func write(value: UInt16, to address: UInt16) {
			write(address, UInt8(truncatingIfNeeded: value))
			write(address &+ 1, UInt8(truncatingIfNeeded: value >> 8))
		}
	}

	/// A view of the machine's I/O ports.
	public struct PortAccess {
		unowned let spectrum: ZXSpectrum

		public func read(_ port: UInt16) -> UInt8 {
			let cycle = spectrum.machine.cycles
			return spectrum.machine.bus.input(port, at: cycle)
		}

		public func write(_ port: UInt16, _ value: UInt8) {
			let cycle = spectrum.machine.cycles
			spectrum.machine.bus.output(port, value, at: cycle)
		}
	}

	// MARK: - Output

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
		machine.bus.borderColor
	}

	// MARK: - Tape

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
		insertTape(tape)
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

	// MARK: - Input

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

	/// Queues input; it reaches the keyboard matrix at the start of the next
	/// step, so a key never changes in the middle of one.
	public func enqueueInput(_ event: ZXInputEvent) {
		pendingInputEvents.append(event)
	}

	private func flushInputEvents() {
		guard !pendingInputEvents.isEmpty else {
			return
		}

		for event in pendingInputEvents {
			switch event {
				case .keyDown(let key):
					let (row, bit) = key.matrixAddress
					machine.bus.keyboard.setKey(row: row, column: Int(bit), pressed: true)
				case .keyUp(let key):
					let (row, bit) = key.matrixAddress
					machine.bus.keyboard.setKey(row: row, column: Int(bit), pressed: false)
				case .clearAllKeys:
					machine.bus.keyboard.releaseAllKeys()
				case .setKempston(let state):
					machine.bus.kempston = ZXKempstonJoystickState(rawValue: state.rawValue & 0x1F)
			}
		}
		pendingInputEvents.removeAll(keepingCapacity: true)
	}

	/// Reports whether startup keyboard automation can safely inject BASIC input.
	///
	/// This is intended for boot-time scripted input (for example auto-typing
	/// `LOAD ""`), not for game-time controls.
	public var startupKeyboardInputReadiness: ZXStartupKeyboardInputReadiness {
		let programCounter = machine.cpu.pc
		let pendingInputEventCount = pendingInputEvents.count
		let progPointer = memory.readWord(SpectrumSystemVariable.prog)
		let eLinePointer = memory.readWord(SpectrumSystemVariable.eLine)
		let workspPointer = memory.readWord(SpectrumSystemVariable.worksp)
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

	// MARK: - Host pacing

	/// Returns the next cycle budget for a host-driven 60Hz update tick.
	///
	/// This preserves fractional cycles across calls so 60 ticks represent
	/// exactly one second of emulated CPU time.
	public func nextHostFrameCycleBudget60Hz() -> Int {
		hostFrames.clock.nextInterval()
	}

	/// Steps the machine using the next host-driven 60Hz cycle budget.
	public func stepHostFrame60Hz() throws -> MachineStepResult {
		let frame = hostFrames.nextFrame()
		let result = try step(cycleBudget: frame.cycles)
		hostFrames.finish(frame, executedCycles: result.cyclesExecuted)
		return result
	}
}

// MARK: - Running

extension ZXSpectrum: ClockedMachine {
	public func step(cycleBudget: Int) throws -> MachineStepResult {
		precondition(cycleBudget >= 0, "cycleBudget must be positive")

		guard cycleBudget > 0 else {
			return MachineStepResult(cyclesExecuted: 0)
		}

		flushInputEvents()
		updateTapeEarInputSignal(forCycles: 0)

		let framesBefore = machine.frameCount
		var cyclesExecuted = 0
		while cyclesExecuted < cycleBudget {
			let frameBefore = machine.frameCount
			let cycles = runSlice(upTo: cycleBudget - cyclesExecuted)
			cyclesExecuted += cycles
			totalCycles &+= UInt64(cycles)

			// A finished frame is taken now, before the next one draws over
			// it. Only the most recent is kept for consumers.
			if machine.frameCount != frameBefore {
				var frame = machine.video.frame.converted(using: ZXScreen.palette)
				frame.timestampCycles = totalCycles &- UInt64(machine.cycles)
				pendingFrame = frame
			}
		}
		let frameReady = machine.frameCount != framesBefore

		machine.bus.sound.catchUp(to: machine.cycles)
		var audioSamplesProduced = 0
		if pendingAudio == nil && !machine.bus.sound.samples.isEmpty {
			audioSamplesProduced = machine.bus.sound.samples.count
			pendingAudio = AudioBuffer(
				sampleRate: ZXSound.sampleRate,
				channels: 1,
				samples: machine.bus.sound.samples,
				timestampCycles: totalCycles
			)
		}
		machine.bus.sound.samples.removeAll(keepingCapacity: true)

		return MachineStepResult(
			cyclesExecuted: cyclesExecuted,
			interruptRequested: frameReady,
			frameReady: pendingFrame != nil,
			audioSamplesProduced: audioSamplesProduced
		)
	}

	/// Runs one instruction with the full machine timing, ignoring tape traps,
	/// and returns the T-states it took. For tracing and debugging.
	public func stepInstruction() -> Int {
		let cycles = runOneInstruction()
		totalCycles &+= UInt64(cycles)
		return cycles
	}

	/// Runs at most `limit` T-states (but always at least one instruction,
	/// which may overrun it) and returns how many passed.
	///
	/// Usually this hands the whole budget to the machine, stopping only at
	/// tape edges while a tape plays. Two tape cases are handled here, between
	/// instructions: a tape trap at the CPU's PC, and a tape waiting to be
	/// started by a loader, which is watched for one instruction at a time.
	private func runSlice(upTo limit: Int) -> Int {
		let waitingForLoader = updateTapePlaybackActivationIfNeeded()
		let fastTapeTrapsActive = areFastTapeTrapsActive

		if fastTapeTrapsActive, machine.isAtTapeTrap {
			if executeFastTapeSaveTrapIfNeeded() || executeFastTapeLoadTrapIfNeeded() {
				let trapCycles = Self.fastTapeLoadTrapCycles
				machine.idle(for: trapCycles)
				updateTapeEarInputSignal(forCycles: trapCycles)
				return trapCycles
			}
			// Not a load or save the trap can do: run the ROM routine.
			return runOneInstruction()
		}

		if waitingForLoader {
			return runOneInstruction()
		}

		var slice = limit
		if tapePlaybackActive {
			slice = min(slice, nextTapeTransitionDeadlineCycles())
		}
		machine.stopsAtTapeTraps = fastTapeTrapsActive
		let result = machine.run(for: slice)
		updateTapeEarInputSignal(forCycles: result.cycles)
		return result.cycles
	}

	private func runOneInstruction() -> Int {
		let cycles = machine.step()
		updateTapeEarInputSignal(forCycles: cycles)
		return cycles
	}
}

// MARK: - Tape playback and traps

extension ZXSpectrum {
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

	/// Starts the tape playing once a loader seems to be reading it, and
	/// returns whether the tape is still waiting for one.
	///
	/// While waiting, this is called before every instruction: a loader shows
	/// itself by reading the ULA port in a tight loop, by turning on the tape
	/// output (the ROM's loader sets MIC), or by reaching a ROM tape routine.
	private func updateTapePlaybackActivationIfNeeded() -> Bool {
		guard tapeDeck.remainingBlocks > 0 else {
			tapeReadActivityScore = 0
			return false
		}
		guard let currentBlock = tapeDeck.currentBlock else {
			tapeReadActivityScore = 0
			return false
		}
		guard !tapePlaybackActive else {
			return false
		}
		guard !currentBlock.isFastLoadTrapCompatible || !areFastTapeTrapsActive else {
			tapeReadActivityScore = 0
			return false
		}

		pollTapeReadActivity()

		if tapeReadActivityScore >= Self.tapeReadActivityStartThreshold {
			tapeReadActivityScore = 0
			tapePlaybackActive = true
			return false
		}

		if ZXTapeTrap.isTrap(machine.cpu.pc) {
			tapeReadActivityScore = 0
			tapePlaybackActive = true
			return false
		}
		return true
	}

	private func pollTapeReadActivity() {
		let ulaReads = machine.bus.ulaReadCount
		machine.bus.ulaReadCount = 0

		if ulaReads > 0 {
			tapeReadActivityScore += ulaReads * Self.tapeReadActivityScorePerRead
		}
		else {
			tapeReadActivityScore = max(0, tapeReadActivityScore - Self.tapeReadActivityDecayPerPoll)
		}

		if machine.bus.micHigh || machine.bus.sound.beeperHigh {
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
			machine.bus.earHigh = idleResult.earHigh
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

		machine.bus.earHigh = latestEarHigh
	}

	/// Loads (or verifies) a block straight into memory when the CPU reaches
	/// LD-BYTES, or one of the ROM's calls to it.
	private func executeFastTapeLoadTrapIfNeeded() -> Bool {
		let programCounter = machine.cpu.pc
		let trapsAtLoadEntry = ZXTapeTrap.isLoadEntry(programCounter)
		let trapsAtCallSite = ZXTapeTrap.isLoadCallSite(programCounter)
		guard trapsAtLoadEntry || trapsAtCallSite else {
			return false
		}
		guard tapeDeck.remainingBlocks > 0 else {
			return false
		}
		guard let currentBlock = tapeDeck.currentBlock else {
			return false
		}
		guard currentBlock.isFastLoadTrapCompatible else {
			return false
		}
		if fastTapeTrapPolicy == .automatic,
			trapsAtLoadEntry,
			!isAutomaticFastLoadEntryTrapAllowed(stackPointer: machine.cpu.sp)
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

		// LD-BYTES takes the flag byte in A, the address in IX, the length in
		// DE, and loads if carry is set (verifies if clear).
		let expectedFlag = machine.cpu.a
		let destination = machine.cpu.ix
		let requestedLength = Int(machine.cpu.de)
		let shouldLoadData = machine.cpu.f & Z80CPU.Flag.carry != 0

		if trapsAtCallSite {
			// Do what the CALL would have: push the address after it.
			machine.cpu.sp &-= 2
			memory.write(value: programCounter &+ 3, to: machine.cpu.sp)
		}

		let consumedBytes = min(requestedLength, block.payload.count)
		var success = block.isChecksumValid && block.flag == expectedFlag && block.payload.count >= requestedLength

		if success {
			tapeRuntimeDiagnostics.fastLoadTrapSuccessfulBlocks &+= 1
			for index in 0..<consumedBytes {
				let address = destination &+ UInt16(index)
				let byte = block.payload[block.payload.startIndex + index]
				if shouldLoadData {
					memory.write(address, byte)
				}
				else if memory.read(address) != byte {
					success = false
					break
				}
			}
		}

		tapeRuntimeDiagnostics.lastTransferredBytes = UInt16(clamping: consumedBytes)
		completeFastTapeLoad(success: success, bytesTransferred: consumedBytes)
		return true
	}

	private func isAutomaticFastLoadEntryTrapAllowed(stackPointer: UInt16) -> Bool {
		let returnAddress = memory.readWord(stackPointer)
		return ZXTapeTrap.isLoadCallSite(returnAddress &- 3)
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

	/// Saves a block straight from memory when the CPU reaches SA-BYTES.
	private func executeFastTapeSaveTrapIfNeeded() -> Bool {
		guard machine.cpu.pc == ZXTapeTrap.saveBytes else {
			return false
		}
		tapeRuntimeDiagnostics.fastSaveTrapHits &+= 1
		tapeRuntimeDiagnostics.lastTrapProgramCounter = machine.cpu.pc

		// SA-BYTES takes the flag byte in A, the address in IX and the length in DE.
		let byteCount = Int(machine.cpu.de)
		var payload = Data()
		payload.reserveCapacity(byteCount)
		for index in 0..<byteCount {
			payload.append(memory.read(machine.cpu.ix &+ UInt16(index)))
		}

		tapeDeck.append(flag: machine.cpu.a, payload: payload)
		updateTapeEarInputSignal(forCycles: 0)
		tapeRuntimeDiagnostics.lastTransferredBytes = UInt16(clamping: byteCount)
		completeFastTapeLoad(success: true, bytesTransferred: byteCount)
		return true
	}

	/// Leaves the registers as the ROM routine would on return: IX and DE
	/// moved past the bytes transferred, carry set on success, and the
	/// routine's return address popped into PC.
	private func completeFastTapeLoad(success: Bool, bytesTransferred: Int) {
		let count = UInt16(clamping: bytesTransferred)
		machine.cpu.ix &+= count
		machine.cpu.de &-= count
		machine.cpu.pc = memory.readWord(machine.cpu.sp)
		machine.cpu.sp &+= 2
		machine.cpu.a = success ? 0x00 : 0xFF
		var flags = machine.cpu.f & ~(Z80CPU.Flag.carry | Z80CPU.Flag.zero | Z80CPU.Flag.subtract)
		flags |= success ? Z80CPU.Flag.carry : Z80CPU.Flag.zero
		machine.cpu.f = flags
		machine.cpu.isHalted = false
	}
}

extension ZXSpectrum: Resettable {
	public func reset() {
		machine.reset()
		idleTapeSignalRevision = nil
		totalCycles = 0
		pendingFrame = nil
		pendingAudio = nil
		hostFrames = HostFrameBudget(cyclesPerSecond: model.cpuClockHz, framesPerSecond: 60)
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

// MARK: - Snapshots

public extension ZXSpectrum {
	/// Everything needed to put a machine back exactly as it was.
	struct Snapshot: Sendable, Codable {
		let model: Model
		let cpu: CPUState
		let hardware: HardwareState
		let totalCycles: UInt64
		let pendingFrame: FrameBuffer<UInt32>?
		let pendingAudio: AudioBuffer<Int16>?
		let host60HzCycleAccumulator: Int
		let host60HzCycleDebt: Int
		let tapeReadActivityScore: Int
		let fastTapeTrapPolicy: ZXFastTapeTrapPolicy
		let tapeDeckSnapshot: ZXTapeDeck.Snapshot
		let tapeSignalPlayerSnapshot: ZXTapeSignalPlayer.Snapshot
		let tapePlaybackActive: Bool
		let tapeRuntimeDiagnostics: ZXTapeRuntimeDiagnostics
		let pendingInputEvents: [ZXInputEvent]
	}

	/// The Z80's registers, as saved in a snapshot.
	struct CPUState: Sendable, Codable, Equatable {
		var af, bc, de, hl: UInt16
		var afAlternate, bcAlternate, deAlternate, hlAlternate: UInt16
		var ix, iy, sp, pc, wz: UInt16
		var i, r, interruptMode: UInt8
		var iff1, iff2, isHalted, interruptLine, isNonMaskableInterruptPending, isAfterEI: Bool
		var cycles: Int

		init(_ cpu: Z80CPU) {
			af = cpu.af
			bc = cpu.bc
			de = cpu.de
			hl = cpu.hl
			afAlternate = cpu.afAlternate
			bcAlternate = cpu.bcAlternate
			deAlternate = cpu.deAlternate
			hlAlternate = cpu.hlAlternate
			ix = cpu.ix
			iy = cpu.iy
			sp = cpu.sp
			pc = cpu.pc
			wz = cpu.wz
			i = cpu.i
			r = cpu.r
			interruptMode = cpu.interruptMode
			iff1 = cpu.iff1
			iff2 = cpu.iff2
			isHalted = cpu.isHalted
			interruptLine = cpu.interruptLine
			isNonMaskableInterruptPending = cpu.isNonMaskableInterruptPending
			isAfterEI = cpu.isAfterEI
			cycles = cpu.cycles
		}

		func apply(to cpu: inout Z80CPU) {
			cpu.af = af
			cpu.bc = bc
			cpu.de = de
			cpu.hl = hl
			cpu.afAlternate = afAlternate
			cpu.bcAlternate = bcAlternate
			cpu.deAlternate = deAlternate
			cpu.hlAlternate = hlAlternate
			cpu.ix = ix
			cpu.iy = iy
			cpu.sp = sp
			cpu.pc = pc
			cpu.wz = wz
			cpu.i = i
			cpu.r = r
			cpu.interruptMode = interruptMode
			cpu.iff1 = iff1
			cpu.iff2 = iff2
			cpu.isHalted = isHalted
			cpu.interruptLine = interruptLine
			cpu.isNonMaskableInterruptPending = isNonMaskableInterruptPending
			cpu.isAfterEI = isAfterEI
			cpu.cycles = cycles
		}
	}

	/// Memory, ports, sound and frame timing, as saved in a snapshot.
	struct HardwareState: Sendable, Codable {
		let ramBanks: [Data]
		let pagingRegister: UInt8
		let pagingLocked: Bool
		let keyboardRows: [UInt8]
		let kempston: UInt8
		let borderColor: UInt8
		let micHigh: Bool
		let earHigh: Bool
		let ulaReadCount: Int
		let beeperHigh: Bool
		let ay: AY38910.Snapshot?
		let sampleClockRemainder: Int
		let nextSampleCycle: Int
		let ayCycle: Int
		let frameCount: UInt64
		let nextEvent: UInt8
		let nextEventCycle: Int
		let videoFrame: Data
		let videoNextRow: Int
	}
}

extension ZXSpectrum: SnapshotCodableMachine {
	public func makeSnapshot() -> Snapshot {
		let bus = machine.bus
		let hardware = HardwareState(
			ramBanks: (0..<bus.memory.ramBankCount).map { Data(bus.memory.pages.bytes(ofPage: $0)) },
			pagingRegister: bus.memory.pagingRegister,
			pagingLocked: bus.memory.isPagingLocked,
			keyboardRows: bus.keyboard.rows,
			kempston: bus.kempston.rawValue,
			borderColor: bus.borderColor,
			micHigh: bus.micHigh,
			earHigh: bus.earHigh,
			ulaReadCount: bus.ulaReadCount,
			beeperHigh: bus.sound.beeperHigh,
			ay: bus.sound.ay?.makeSnapshot(),
			sampleClockRemainder: bus.sound.sampleClock.remainder,
			nextSampleCycle: bus.sound.nextSampleCycle,
			ayCycle: bus.sound.ayCycle,
			frameCount: machine.frameCount,
			nextEvent: machine.nextEvent.rawValue,
			nextEventCycle: machine.nextEventCycle,
			videoFrame: Data(machine.video.frame.pixels),
			videoNextRow: machine.video.nextRow
		)
		return Snapshot(
			model: model,
			cpu: CPUState(machine.cpu),
			hardware: hardware,
			totalCycles: totalCycles,
			pendingFrame: pendingFrame,
			pendingAudio: pendingAudio,
			host60HzCycleAccumulator: hostFrames.clock.remainder,
			host60HzCycleDebt: hostFrames.debt,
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
		let hardware = snapshot.hardware
		guard hardware.ramBanks.count == machine.bus.memory.ramBankCount,
			hardware.ramBanks.allSatisfy({ $0.count == ZXMemory.pageSize })
		else {
			throw ZXError.invalidSnapshot(reason: "Snapshot RAM doesn't match a \(model.displayName) Spectrum.")
		}
		guard hardware.keyboardRows.count == 8, hardware.keyboardRows.allSatisfy({ $0 & 0xE0 == 0 }) else {
			throw ZXError.invalidSnapshot(reason: "Snapshot keyboard rows are malformed.")
		}
		guard let nextEvent = ZXMachine.Event(rawValue: hardware.nextEvent),
			hardware.videoFrame.count == machine.video.frame.pixels.count,
			hardware.videoFrame.allSatisfy({ $0 < ZXScreen.palette.count }),
			(0...ZXScreen.height).contains(hardware.videoNextRow)
		else {
			throw ZXError.invalidSnapshot(reason: "Snapshot frame timing or picture is malformed.")
		}

		var restored = machine
		snapshot.cpu.apply(to: &restored.cpu)
		for (bank, bytes) in hardware.ramBanks.enumerated() {
			restored.bus.memory.pages.load(bytes, intoPage: bank)
		}
		restored.bus.memory.restorePaging(register: hardware.pagingRegister, locked: hardware.pagingLocked)
		restored.bus.keyboard.restore(rows: hardware.keyboardRows)
		restored.bus.kempston = ZXKempstonJoystickState(rawValue: hardware.kempston & 0x1F)
		restored.bus.borderColor = hardware.borderColor & 0x07
		restored.bus.micHigh = hardware.micHigh
		restored.bus.earHigh = hardware.earHigh
		restored.bus.ulaReadCount = hardware.ulaReadCount
		restored.bus.sound.restoreBeeper(hardware.beeperHigh)
		if let ay = hardware.ay {
			restored.bus.sound.ay?.restore(snapshot: ay)
		}
		else {
			restored.bus.sound.ay?.reset()
		}
		restored.bus.sound.sampleClock.remainder = hardware.sampleClockRemainder
		restored.bus.sound.nextSampleCycle = hardware.nextSampleCycle
		restored.bus.sound.ayCycle = hardware.ayCycle
		restored.bus.sound.samples.removeAll(keepingCapacity: true)
		restored.frameCount = hardware.frameCount
		restored.restoreEvents(next: nextEvent, at: hardware.nextEventCycle)
		restored.video.frame.pixels = Array(hardware.videoFrame)
		restored.video.nextRow = hardware.videoNextRow
		machine = restored

		idleTapeSignalRevision = nil
		totalCycles = snapshot.totalCycles
		pendingFrame = snapshot.pendingFrame
		pendingAudio = snapshot.pendingAudio
		hostFrames.clock.remainder = snapshot.host60HzCycleAccumulator
		hostFrames.debt = snapshot.host60HzCycleDebt
		tapeReadActivityScore = snapshot.tapeReadActivityScore
		fastTapeTrapPolicy = snapshot.fastTapeTrapPolicy
		try tapeDeck.restore(snapshot: snapshot.tapeDeckSnapshot)
		tapeHasNonFastLoadBlocks = snapshot.tapeDeckSnapshot.blocks.contains(where: { !$0.isFastLoadTrapCompatible })
		tapeSignalPlayer.restore(snapshot: snapshot.tapeSignalPlayerSnapshot)
		tapePlaybackActive = snapshot.tapePlaybackActive
		tapeRuntimeDiagnostics = snapshot.tapeRuntimeDiagnostics
		pendingInputEvents = snapshot.pendingInputEvents
		updateTapeEarInputSignal(forCycles: 0)
	}
}
