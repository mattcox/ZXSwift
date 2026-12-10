//
//  ZXSpectrum.swift
//  ZXSwift
//
//  Created by Matt Cox on 06/06/2024.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import AY38910
import Z80Core

/// A change to the keyboard or joystick, queued until the next step.
///
public enum ZXInputEvent: Sendable, Equatable, Codable {
/// A key was pressed.
///
	case keyDown(ZXKey)

/// A key was released.
///
	case keyUp(ZXKey)

/// Every key was released.
///
	case clearAllKeys

/// A joystick now holds this.
///
	case setJoystick(ZXJoystick, ZXJoystickState)
}

/// Whether BASIC is ready for typed input after power-on, and if not, why.
///
public struct ZXStartupKeyboardInputReadiness: Sendable, Equatable {
/// What typed input is waiting for.
///
	public enum State: String, Sendable, Equatable {
/// Nothing: the editor is waiting for a key.
///
		case ready

/// Input already queued to reach the keyboard.
///
		case pendingInputQueue

/// The CPU to be running the ROM.
///
		case waitingForROMLoop

/// The ROM to set up the system variables.
///
		case waitingForSystemVariables

/// The ROM to clear the edit line.
///
		case waitingForEditorTerminator
	}

/// What typed input is waiting for.
///
	public let state: State

/// The CPU's PC when checked.
///
	public let programCounter: UInt16

/// The input events queued when checked.
///
	public let pendingInputEventCount: Int

/// The PROG system variable: where the BASIC program starts.
///
	public let progPointer: UInt16

/// The E_LINE system variable: where the edit line starts.
///
	public let eLinePointer: UInt16

/// The WORKSP system variable: where workspace starts.
///
	public let workspPointer: UInt16

/// The byte at E_LINE: `0D` when the edit line is empty.
///
	public let editorTerminatorByte: UInt8

/// Whether typed input can go in now.
///
	public var isReady: Bool {
		state == .ready
	}
}

/// Counts of what the tape traps have done, for testing and debugging.
///
public struct ZXTapeRuntimeDiagnostics: Sendable, Equatable, Codable {
/// Times the load trap ran.
///
	public var fastLoadTrapHits: UInt64 = 0

/// Blocks the load trap loaded or verified without error.
///
	public var fastLoadTrapSuccessfulBlocks: UInt64 = 0

/// Blocks the load trap took from the tape.
///
	public var fastLoadTrapConsumedBlocks: UInt64 = 0

/// Times the save trap ran.
///
	public var fastSaveTrapHits: UInt64 = 0

/// Where the last trap ran, or `nil` if none has.
///
	public var lastTrapProgramCounter: UInt16? = nil

/// The bytes the last trap loaded or saved.
///
	public var lastTransferredBytes: UInt16 = 0
}

/// When the tape traps load and save blocks instantly.
///
public enum ZXFastTapeTrapPolicy: String, Sendable, Equatable, Codable {
/// Only for tapes of nothing but standard blocks, and at LD-BYTES only
/// when the ROM's LOAD command called it. A custom loader plays the tape.
///
	case automatic

/// Always, for every standard block.
///
	case enabled

/// Never: tapes play in real time.
///
	case disabled
}

/// A Spectrum for the desktop apps: a ``ZXMachine`` plus tapes, host-frame
/// pacing, RGBA video, audio buffers, input queueing and snapshots.
///
/// The machine itself (CPU, memory, ULA, sound) lives in ZXCore, which builds
/// in Embedded Swift too. This class adds what only a desktop needs.
///
public final class ZXSpectrum {
/// The Spectrum being emulated.
///
	public let model: Model

/// The emulated hardware.
///
	var machine: ZXMachine

/// T-states run since power-on or the last reset.
///
	public private(set) var totalCycles: UInt64 = 0

	private var pendingFrame: FrameBuffer<UInt32>?
	private var pendingAudio: AudioBuffer<Int16>?
	private var hostFrames: HostFrameBudget
	private var tapeDeck = ZXTapeDeck()
	private var tapeHasNonFastLoadBlocks: Bool = false
	private var tapeReadActivityScore: Int = 0
	private var tapeReadActivityPolledAt: UInt64 = 0
	private var tapeRuntimeDiagnostics = ZXTapeRuntimeDiagnostics()
	private var pendingInputEvents: [ZXInputEvent] = []

// The blocks of the input recording playing back, or none.
//
	private var playbackBlocks: [ZXInputRecording.Block] = []

// The block of frames playing, and the frame in it.
//
	private var playbackBlockIndex = 0
	private var playbackFrameIndex = 0

/// The frames of the input recording played so far.
///
	public private(set) var playedFrameCount = 0

/// Why the last input recording stopped before its end, or `nil` if it
/// played to the end or is still playing.
///
	public private(set) var playbackError: String?

// The block the machine's tape player has loaded, and the deck revision
// that was checked at, so a deck change loads the new current block.
//
	private var loadedTapeBlock: ZXTapeBlock?
	private var loadedTapeRevision: Int?

// Whether the tape is moving. The machine plays it; this starts and stops
// it.
//
	private var tapePlaybackActive: Bool {
		get {
			machine.isTapePlaying
		}
		set {
			if newValue {
				machine.startTape()
			}
			else {
				machine.stopTape()
			}
		}
	}

/// Which option TZX select blocks take in tapes inserted from now on.
///
	public var tzxSelectChoicePolicy: ZXTapeImage.TZXSelectChoicePolicy

/// When the tape traps load and save blocks instantly.
///
	public var fastTapeTrapPolicy: ZXFastTapeTrapPolicy = .enabled

/// Whether the tape traps are always on.
///
	@available(*, deprecated, message: "Use fastTapeTrapPolicy instead.")
	public var fastTapeTrapsEnabled: Bool {
		get { fastTapeTrapPolicy == .enabled }
		set { fastTapeTrapPolicy = newValue ? .enabled : .disabled }
	}

// The T-states a tape trap takes in place of the ROM routine.
//
	private static let fastTapeLoadTrapCycles = 64
// How the tape tells a loader from other reads of the ULA's port: each
// read scores 128 and each T-state takes 1 away, so a loader, reading
// every 60 T-states or so, starts the tape within about 30 reads. The
// ROM's keyboard scan, 8 reads once a frame, never reaches it.
//
	private static let tapeReadActivityScorePerRead = 128
	private static let tapeReadActivityStartThreshold = 2_048
	private static let romUpperBoundExclusive: UInt16 = 0x4000
	private static let ramLowerBoundInclusive: UInt16 = 0x4000

// The addresses of the system variables startup input checks.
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

/// Initialize a new Spectrum, powered on, with no tape.
///
/// - Parameters:
///   - model: The Spectrum to emulate.
///   - romProvider: Where the ROM comes from.
///   - tzxSelectChoicePolicy: Which option TZX select blocks take.
///
/// - Throws: ``ZXError`` if the ROM can't be found or is the wrong size.
///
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

/// Initialize a new Spectrum from a `.sna`, `.z80` or `.szx` snapshot file,
/// of the model the snapshot was taken on, with no tape.
///
/// - Parameters:
///   - snapshotFile: The snapshot.
///   - romProvider: Where the ROM comes from.
///   - tzxSelectChoicePolicy: Which option TZX select blocks take.
///
/// - Throws: ``ZXError`` if the ROM can't be found or is the wrong size.
///
	public convenience init(
		snapshotFile: ZXSnapshotFile,
		romProvider: any ROMProvider = BundleROMProvider(),
		tzxSelectChoicePolicy: ZXTapeImage.TZXSelectChoicePolicy = .firstOption
	) throws {
		try self.init(model: snapshotFile.model, romProvider: romProvider, tzxSelectChoicePolicy: tzxSelectChoicePolicy)
		try load(snapshotFile)
	}

/// Loads a `.sna`, `.z80` or `.szx` snapshot file. The machine is reset
/// first, which ejects the tape.
///
/// - Parameters:
///   - snapshotFile: The snapshot.
///
/// - Throws: ``ZXError/invalidSnapshot(reason:)`` if the snapshot is from a
///   different model.
///
	public func load(_ snapshotFile: ZXSnapshotFile) throws {
		guard snapshotFile.model == model else {
			throw ZXError.invalidSnapshot(
				reason: "The snapshot is from a \(snapshotFile.model.displayName) Spectrum; this machine is a \(model.displayName)."
			)
		}
		reset()
		snapshotFile.apply(to: &machine)
	}

/// The Z80's registers and interrupt state.
///
	public var cpu: Z80CPU {
		get { machine.cpu }
		set { machine.cpu = newValue }
	}

/// Memory as the CPU sees it, through the current paging, without
/// contention. Writes to ROM are ignored.
///
	public var memory: MemoryAccess {
		MemoryAccess(spectrum: self)
	}

/// The I/O ports as the CPU sees them, without contention. Writes take
/// effect at once (a paging write pages immediately).
///
	public var ports: PortAccess {
		PortAccess(spectrum: self)
	}

/// A view of the machine's memory, through the CPU's current mapping.
///
	public struct MemoryAccess {
		unowned let spectrum: ZXSpectrum

/// Reads a byte.
///
/// - Parameters:
///   - address: The address.
///
/// - Returns: The byte.
///
		public func read(_ address: UInt16) -> UInt8 {
			spectrum.machine.bus.memory.read(address)
		}

/// Writes a byte. Writes to ROM are ignored.
///
/// - Parameters:
///   - address: The address.
///   - value: The byte.
///
		public func write(_ address: UInt16, _ value: UInt8) {
			spectrum.machine.bus.memory.write(address, value)
		}

/// Reads a little-endian word.
///
/// - Parameters:
///   - address: The address of the low byte.
///
/// - Returns: The word.
///
		public func readWord(_ address: UInt16) -> UInt16 {
			UInt16(read(address)) | UInt16(read(address &+ 1)) << 8
		}

/// Writes a little-endian word.
///
/// - Parameters:
///   - value: The word.
///   - address: The address of the low byte.
///
		public func write(value: UInt16, to address: UInt16) {
			write(address, UInt8(truncatingIfNeeded: value))
			write(address &+ 1, UInt8(truncatingIfNeeded: value >> 8))
		}
	}

/// A view of the machine's I/O ports.
///
	public struct PortAccess {
		unowned let spectrum: ZXSpectrum

/// Reads a port as the CPU would at this T-state, with the same effects,
/// such as the 128K's paging register taking the byte read from a port
/// that decodes as `7FFD`.
///
/// - Parameters:
///   - port: The full 16-bit port address.
///
/// - Returns: The byte read.
///
		public func read(_ port: UInt16) -> UInt8 {
			let cycle = spectrum.machine.cycles
			return spectrum.machine.bus.input(port, at: cycle)
		}

/// Writes a port.
///
/// - Parameters:
///   - port: The full 16-bit port address.
///   - value: The byte.
///
		public func write(_ port: UInt16, _ value: UInt8) {
			let cycle = spectrum.machine.cycles
			spectrum.machine.bus.output(port, value, at: cycle)
		}
	}

/// Takes the last finished frame, if one has finished since the last call.
///
/// - Returns: The frame, or `nil`.
///
	public func consumeFrameIfReady() -> FrameBuffer<UInt32>? {
		defer {
			pendingFrame = nil
		}
		return pendingFrame
	}

/// Takes the samples made since the last call, if there are any.
///
/// - Returns: The samples, or `nil`.
///
	public func consumeAudioIfReady() -> AudioBuffer<Int16>? {
		defer {
			pendingAudio = nil
		}
		return pendingAudio
	}

/// The border colour, 0 to 7.
///
	public var borderColor: UInt8 {
		machine.bus.borderColor
	}

/// The blocks left on the tape, including the one playing.
///
	public var remainingTapeBlocks: Int {
		tapeDeck.remainingBlocks
	}

/// Whether the tape is moving.
///
	public var isTapePlaying: Bool {
		tapePlaybackActive
	}

/// What the tape traps have done.
///
	public var tapeDiagnostics: ZXTapeRuntimeDiagnostics {
		tapeRuntimeDiagnostics
	}

/// Inserts a TAP or TZX file, rewound and stopped.
///
/// - Parameters:
///   - data: The whole file.
///
/// - Throws: ``ZXError/invalidTapeImage(reason:)`` if it can't be parsed.
///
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

/// Inserts a tape, rewound and stopped.
///
/// - Parameters:
///   - tape: The tape.
///
	public func insertTape(_ tape: ZXTapeImage) {
		tapeHasNonFastLoadBlocks = tape.blocks.contains(where: { !$0.isFastLoadTrapCompatible })
		tapeDeck.insert(tape)
		tapePlaybackActive = false
		syncTapeBlock()
	}

/// Removes the tape.
///
	public func ejectTape() {
		tapeDeck.eject()
		tapePlaybackActive = false
		tapeHasNonFastLoadBlocks = false
		syncTapeBlock()
	}

/// The blocks left on the tape, including any the save trap added.
///
/// - Returns: The tape, or `nil` if there is none.
///
	public func makeTapeImage() -> ZXTapeImage? {
		tapeDeck.makeTapeImage()
	}

/// The blocks left on the tape as a TAP file.
///
/// - Returns: The file, or `nil` if there is no tape.
///
	public func makeTapeData() -> Data? {
		tapeDeck.makeTapeImage()?.encodedTAPData()
	}

/// Puts a `.dsk` disk image in one of the +3's drives.
///
/// - Parameters:
///   - data: The whole file.
///   - drive: 0 for drive A, or 1 for drive B, which putting a disk in plugs
///   in.
///
/// - Throws: ``ZXError/invalidDiskImage(reason:)`` if it can't be parsed, or
/// ``ZXError/noDiskDrive(_:)`` if the model isn't a +3.
///
	public func insertDisk(data: Data, drive: Int = 0) throws {
		try insertDisk(DiskImage(data: data), drive: drive)
	}

/// Puts a disk in one of the +3's drives.
///
/// - Parameters:
///   - disk: The disk.
///   - drive: 0 for drive A, or 1 for drive B, which putting a disk in plugs
///   in.
///
/// - Throws: ``ZXError/noDiskDrive(_:)`` if the model isn't a +3.
///
	public func insertDisk(_ disk: DiskImage, drive: Int = 0) throws {
		guard machine.bus.disk != nil else {
			throw ZXError.noDiskDrive(model)
		}
		machine.bus.disk?.insert(disk, drive: drive)
	}

/// Takes the disk out of one of the +3's drives.
///
/// - Parameters:
///   - drive: 0 for drive A, or 1 for drive B.
///
	public func ejectDisk(drive: Int = 0) {
		machine.bus.disk?.insert(nil, drive: drive)
	}

/// The disk in one of the +3's drives, with anything written to it.
///
/// - Parameters:
///   - drive: 0 for drive A, or 1 for drive B.
///
/// - Returns: The disk, or `nil` if the drive is empty or there is none.
///
	public func disk(inDrive drive: Int = 0) -> DiskImage? {
		guard let drives = machine.bus.disk?.drives, drives.indices.contains(drive) else {
			return nil
		}
		return drives[drive].disk
	}

/// Whether the disk in one of the +3's drives has been written to since it
/// was put in.
///
/// - Parameters:
///   - drive: 0 for drive A, or 1 for drive B.
///
/// - Returns: Whether it has changed.
///
	public func isDiskModified(inDrive drive: Int = 0) -> Bool {
		guard let drives = machine.bus.disk?.drives, drives.indices.contains(drive) else {
			return false
		}
		return drives[drive].isModified
	}

/// Presses a key at the start of the next step.
///
/// - Parameters:
///   - key: The key.
///
	public func keyDown(_ key: ZXKey) {
		enqueueInput(.keyDown(key))
	}

/// Releases a key at the start of the next step.
///
/// - Parameters:
///   - key: The key.
///
	public func keyUp(_ key: ZXKey) {
		enqueueInput(.keyUp(key))
	}

/// Releases every key at the start of the next step.
///
	public func clearAllKeys() {
		enqueueInput(.clearAllKeys)
	}

/// Sets what a joystick holds at the start of the next step.
///
/// - Parameters:
///   - state: The directions and fire button held.
///   - joystick: The joystick: a Kempston, or one that presses keys.
///
	public func setJoystickState(_ state: ZXJoystickState, on joystick: ZXJoystick = .kempston) {
		enqueueInput(.setJoystick(joystick, state))
	}

/// Queues input; it reaches the keyboard matrix at the start of the next
/// step, so a key never changes in the middle of one.
///
/// - Parameters:
///   - event: The input.
///
	public func enqueueInput(_ event: ZXInputEvent) {
		pendingInputEvents.append(event)
	}

// Applies the queued input to the keyboard and joystick.
//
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
				case .setJoystick(let joystick, let state):
					machine.bus.setJoystick(state, on: joystick)
			}
		}
		pendingInputEvents.removeAll(keepingCapacity: true)
	}

/// Reports whether startup keyboard automation can safely inject BASIC input.
///
/// This is intended for boot-time scripted input (for example auto-typing
/// `LOAD ""`), not for game-time controls.
///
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

/// Whether BASIC is ready for typed input.
///
	public var isStartupKeyboardInputReady: Bool {
		startupKeyboardInputReadiness.isReady
	}

// Whether the system variables look set up: all in RAM, and in order.
//
// - Parameters:
//   - prog: PROG.
//   - eLine: E_LINE.
//   - worksp: WORKSP.
//
// - Returns: Whether they look set up.
//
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

/// Returns the next cycle budget for a host-driven 60Hz update tick.
///
/// This preserves fractional cycles across calls so 60 ticks represent
/// exactly one second of emulated CPU time.
///
/// - Returns: The T-states for the tick.
///
	public func nextHostFrameCycleBudget60Hz() -> Int {
		hostFrames.clock.nextInterval()
	}

/// Steps the machine using the next host-driven 60Hz cycle budget.
///
/// - Returns: What the step did.
///
/// - Throws: Nothing at present: a step can't fail, but
/// ``ClockedMachine`` allows it to.
///
	public func stepHostFrame60Hz() throws -> MachineStepResult {
		let frame = hostFrames.nextFrame()
		let result = try step(cycleBudget: frame.cycles)
		hostFrames.finish(frame, executedCycles: result.cyclesExecuted)
		return result
	}
}

extension ZXSpectrum: ClockedMachine {
	public func step(cycleBudget: Int) throws -> MachineStepResult {
		precondition(cycleBudget >= 0, "cycleBudget must be positive")

		guard cycleBudget > 0 else {
			return MachineStepResult(cyclesExecuted: 0)
		}

		flushInputEvents()
		syncTapeBlock()

		let framesBefore = machine.frameCount
		var cyclesExecuted = 0
		while cyclesExecuted < cycleBudget {
			let frameBefore = machine.frameCount
			let cycles = runSlice(upTo: cycleBudget - cyclesExecuted)
			cyclesExecuted += cycles
			totalCycles &+= UInt64(cycles)

			// A finished frame is taken now, before the next one draws over
			// it. Only the most recent is kept for consumers.
			//
			if machine.frameCount != frameBefore {
				var frame = machine.video.frame.converted(using: ZXScreen.palette)
				frame.timestampCycles = totalCycles &- UInt64(machine.cycles)
				pendingFrame = frame
				if machine.isPlayingBack {
					playNextRecordedFrame()
				}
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
///
/// - Returns: The T-states it took.
///
	public func stepInstruction() -> Int {
		let cycles = runOneInstruction()
		totalCycles &+= UInt64(cycles)
		return cycles
	}

// Runs at most `limit` T-states (but always at least one instruction,
// which may overrun it) and returns how many passed.
//
// Usually this hands the whole budget to the machine, stopping only at
// tape edges while a tape plays. Two tape cases are handled here, between
// instructions: a tape trap at the CPU's PC, and a tape waiting to be
// started by a loader, which is watched for one instruction at a time.
//
// - Parameters:
//   - limit: The most T-states to run.
//
// - Returns: The T-states that passed.
//
	private func runSlice(upTo limit: Int) -> Int {
		// A recording plays without the tape: its port reads hold the tape's
		// signal.
		//
		if machine.isPlayingBack {
			return machine.run(for: limit).cycles
		}

		let waitingForLoader = updateTapePlaybackActivationIfNeeded()
		let fastTapeTrapsActive = areFastTapeTrapsActive

		if fastTapeTrapsActive, machine.isAtTapeTrap {
			if executeFastTapeSaveTrapIfNeeded() || executeFastTapeLoadTrapIfNeeded() {
				let trapCycles = Self.fastTapeLoadTrapCycles
				machine.idle(for: trapCycles)
				finishTapeBlocks()
				return trapCycles
			}
			// Not a load or save the trap can do: run the ROM routine.
			//
			return runOneInstruction()
		}

		if waitingForLoader {
			return runOneInstruction()
		}

		machine.stopsAtTapeTraps = fastTapeTrapsActive
		let result = machine.run(for: limit)
		finishTapeBlocks()
		return result.cycles
	}

// Runs one instruction and moves the deck on past any block it finished.
// Returns the T-states it took.
//
// - Returns: The T-states it took.
//
	private func runOneInstruction() -> Int {
		let cycles = machine.step()
		finishTapeBlocks()
		return cycles
	}
}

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

// Starts the tape playing once a loader seems to be reading it, and
// returns whether the tape is still waiting for one.
//
// While waiting, this is called before every instruction: a loader shows
// itself by reading the ULA port in a tight loop, by turning on the tape
// output (the ROM's loader sets MIC), or by reaching a ROM tape routine.
//
// - Returns: Whether the tape is still waiting for a loader.
//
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

// Scores how much the CPU seems to be reading the tape since the last poll:
// reads of the ULA's port add, and the T-states since take away.
//
// MIC and the beeper aren't counted: the ROM's key click sets both, which
// started the tape while LOAD was still being typed.
//
	private func pollTapeReadActivity() {
		let ulaReads = machine.bus.ulaReadCount
		machine.bus.ulaReadCount = 0
		let elapsed = Int(clamping: totalCycles &- tapeReadActivityPolledAt)
		tapeReadActivityPolledAt = totalCycles
		tapeReadActivityScore = max(0, tapeReadActivityScore - elapsed) &+ ulaReads &* Self.tapeReadActivityScorePerRead
	}

// Loads the deck's current block into the machine's tape player, if the
// deck has changed since it was loaded.
//
	private func syncTapeBlock() {
		guard loadedTapeRevision != tapeDeck.revision else {
			return
		}
		loadedTapeRevision = tapeDeck.revision
		let block = tapeDeck.currentBlock
		guard block != loadedTapeBlock else {
			return
		}
		loadedTapeBlock = block
		machine.loadTapeBlock(block?.signal)
	}

// Moves the deck on past each block the machine's tape has finished.
// Playing stops before a block the traps can load, and at the end of the
// tape.
//
	private func finishTapeBlocks() {
		var iterationGuard = 0
		while machine.isTapeBlockFinished && iterationGuard < 4_096 {
			iterationGuard += 1
			_ = tapeDeck.consumeNextBlock()
			let stopsForTraps = tapeDeck.currentBlock?.isFastLoadTrapCompatible ?? false
			if stopsForTraps {
				tapePlaybackActive = false
				tapeReadActivityScore = 0
			}
			// Load even a block identical to the one just finished. A playing
			// tape carries straight on into it.
			//
			loadedTapeBlock = nil
			syncTapeBlock()
			if stopsForTraps {
				break
			}
		}
		if tapeDeck.remainingBlocks == 0 && tapePlaybackActive {
			tapePlaybackActive = false
			tapeReadActivityScore = 0
		}
	}

// Loads (or verifies) a block straight into memory when the CPU reaches
// LD-BYTES, or one of the ROM's calls to it.
//
// - Returns: Whether the trap ran.
//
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
		syncTapeBlock()

		// LD-BYTES takes the flag byte in A, the address in IX, the length in
		// DE, and loads if carry is set (verifies if clear).
		//
		let expectedFlag = machine.cpu.a
		let destination = machine.cpu.ix
		let requestedLength = Int(machine.cpu.de)
		let shouldLoadData = machine.cpu.f & Z80CPU.Flag.carry != 0

		if trapsAtCallSite {
			// Do what the CALL would have: push the address after it.
			//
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

// Whether LD-BYTES was called from the ROM's LOAD command, so the
// automatic policy may trap it. A custom loader that jumps in is left to
// run. On the +2A and +3, the editor ROM's LOAD command calls it through
// the ROM switch routine in RAM.
//
// - Parameters:
//   - stackPointer: SP, pointing at LD-BYTES's return address.
//
// - Returns: Whether the trap may run.
//
	private func isAutomaticFastLoadEntryTrapAllowed(stackPointer: UInt16) -> Bool {
		let returnAddress = memory.readWord(stackPointer)
		if model.paging == .plus3 && returnAddress == ZXTapeTrap.plus3ROMSwitchReturn.address {
			return ZXTapeTrap.isPlus3LoadReturn(memory.readWord(ZXTapeTrap.plus3ROMSwitchReturn.savedReturn))
		}
		return ZXTapeTrap.isLoadCallSite(returnAddress &- 3)
	}

// Starts the tape if the block after a trapped one can only be played, so
// the loader that follows finds it moving.
//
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

// Saves a block straight from memory when the CPU reaches SA-BYTES.
//
// - Returns: Whether the trap ran.
//
	private func executeFastTapeSaveTrapIfNeeded() -> Bool {
		guard machine.cpu.pc == ZXTapeTrap.saveBytes else {
			return false
		}
		tapeRuntimeDiagnostics.fastSaveTrapHits &+= 1
		tapeRuntimeDiagnostics.lastTrapProgramCounter = machine.cpu.pc

		// SA-BYTES takes the flag byte in A, the address in IX and the length in DE.
		//
		let byteCount = Int(machine.cpu.de)
		var payload: [UInt8] = []
		payload.reserveCapacity(byteCount)
		for index in 0..<byteCount {
			payload.append(memory.read(machine.cpu.ix &+ UInt16(index)))
		}

		tapeDeck.append(flag: machine.cpu.a, payload: payload)
		syncTapeBlock()
		tapeRuntimeDiagnostics.lastTransferredBytes = UInt16(clamping: byteCount)
		completeFastTapeLoad(success: true, bytesTransferred: byteCount)
		return true
	}

// Leaves the registers as the ROM routine would on return: IX and DE
// moved past the bytes transferred, carry set on success, and the
// routine's return address popped into PC.
//
// - Parameters:
//   - success: Whether the load, verify or save worked.
//   - bytesTransferred: The bytes moved.
//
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
		loadedTapeBlock = nil
		loadedTapeRevision = nil
		totalCycles = 0
		pendingFrame = nil
		pendingAudio = nil
		hostFrames = HostFrameBudget(cyclesPerSecond: model.cpuClockHz, framesPerSecond: 60)
		tapeDeck.eject()
		tapeHasNonFastLoadBlocks = false
		tapeReadActivityScore = 0
		tapeRuntimeDiagnostics = ZXTapeRuntimeDiagnostics()
		pendingInputEvents.removeAll(keepingCapacity: false)
		syncTapeBlock()
	}
}

public extension ZXSpectrum {
/// Everything needed to put a machine back exactly as it was.
///
	struct Snapshot: Sendable, Codable {
/// The model the snapshot was taken of.
///
		let model: Model

/// The Z80's registers.
///
		let cpu: CPUState

/// Memory, ports, sound and frame timing.
///
		let hardware: HardwareState

/// T-states run since power-on.
///
		let totalCycles: UInt64

/// The frame the host hadn't taken.
///
		let pendingFrame: FrameBuffer<UInt32>?

/// The samples the host hadn't taken.
///
		let pendingAudio: AudioBuffer<Int16>?

/// The fraction of a T-state the 60 Hz pacing carries.
///
		let host60HzCycleAccumulator: Int

/// The T-states earlier steps overran by.
///
		let host60HzCycleDebt: Int

/// How much the CPU seemed to be reading the tape.
///
		let tapeReadActivityScore: Int

/// When the tape traps load and save.
///
		let fastTapeTrapPolicy: ZXFastTapeTrapPolicy

/// The tape and how far through it the deck is.
///
		let tapeDeckSnapshot: ZXTapeDeck.Snapshot

/// The tape player, part way through its block.
///
		let tapePlayer: ZXTapePlayer

/// Whether the tape was moving.
///
		let tapePlaybackActive: Bool

/// The frame T-state the tape had played up to.
///
		let tapeCycle: Int

/// Whether the tape had finished its block.
///
		let tapeBlockFinished: Bool

/// What the tape traps had done.
///
		let tapeRuntimeDiagnostics: ZXTapeRuntimeDiagnostics

/// Input queued for the next step.
///
		let pendingInputEvents: [ZXInputEvent]
	}

/// The Z80's registers, as saved in a snapshot.
///
	struct CPUState: Sendable, Codable, Equatable {
/// The main register pairs.
///
		var af, bc, de, hl: UInt16

/// The alternate register pairs.
///
		var afAlternate, bcAlternate, deAlternate, hlAlternate: UInt16

/// The index registers, stack pointer, program counter and MEMPTR.
///
		var ix, iy, sp, pc, wz: UInt16

/// The interrupt vector base, refresh counter and interrupt mode.
///
		var i, r, interruptMode: UInt8

/// Q, missing from snapshots saved before it was modelled.
///
		var q: UInt8?

/// The interrupt flip-flops and state.
///
		var iff1, iff2, isHalted, interruptLine, isNonMaskableInterruptPending, isAfterEI: Bool

/// The frame T-state.
///
		var cycles: Int

/// Initialize a new state from a CPU.
///
/// - Parameters:
///   - cpu: The CPU to save.
///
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
			q = cpu.q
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

/// Puts the registers back into a CPU.
///
/// - Parameters:
///   - cpu: The CPU to restore.
///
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
			cpu.q = q ?? 0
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
///
	struct HardwareState: Sendable, Codable {
/// Each RAM bank's bytes.
///
		let ramBanks: [Data]

/// The last value written to port `7FFD`.
///
		let pagingRegister: UInt8

/// The last value written to port `1FFD`, on the +2A and +3. Absent in
/// snapshots saved before those models were added.
///
		let plus3PagingRegister: UInt8?

/// Whether paging is locked.
///
		let pagingLocked: Bool

/// The keys held, one byte per half-row.
///
		let keyboardRows: [UInt8]

/// The Kempston joystick.
///
		let kempston: UInt8

/// What the Sinclair 1, Sinclair 2 and Cursor joysticks hold. Absent in
/// snapshots saved before they were added.
///
		let keyJoysticks: [UInt8]?

/// The border colour.
///
		let borderColor: UInt8

/// The tape output.
///
		let micHigh: Bool

/// The tape input.
///
		let earHigh: Bool

/// ULA port reads not yet counted towards tape activity.
///
		let ulaReadCount: Int

/// The speaker.
///
		let beeperHigh: Bool

/// The AY chip, on the 128K and later.
///
		let ay: AY38910.Snapshot?

/// The disk controller and its drives, with their disks, on the +3. Absent
/// in snapshots saved before the +3 was added.
///
		let disk: UPD765?

/// The fraction of a sample the sample clock carries.
///
		let sampleClockRemainder: Int

/// The frame T-state of the next sample.
///
		let nextSampleCycle: Int

/// The frame T-state the AY had run up to.
///
		let ayCycle: Int

/// Frames completed since power-on.
///
		let frameCount: UInt64

/// The next frame event, as a ``ZXMachine/Event`` raw value.
///
		let nextEvent: UInt8

/// The frame T-state of the next frame event.
///
		let nextEventCycle: Int

/// The picture, as palette indices.
///
		let videoFrame: Data

/// The row of the picture drawn next.
///
		let videoNextRow: Int
	}
}

extension ZXSpectrum: SnapshotCodableMachine {
	public func makeSnapshot() -> Snapshot {
		let bus = machine.bus
		let hardware = HardwareState(
			ramBanks: (0..<bus.memory.ramBankCount).map { Data(bus.memory.pages.bytes(ofPage: $0)) },
			pagingRegister: bus.memory.pagingRegister,
			plus3PagingRegister: bus.memory.plus3PagingRegister,
			pagingLocked: bus.memory.isPagingLocked,
			keyboardRows: bus.keyboard.rows,
			kempston: bus.kempston.rawValue,
			keyJoysticks: bus.keyJoysticks.map(\.rawValue),
			borderColor: bus.borderColor,
			micHigh: bus.micHigh,
			earHigh: bus.earHigh,
			ulaReadCount: bus.ulaReadCount,
			beeperHigh: bus.sound.beeperHigh,
			ay: bus.sound.ay?.makeSnapshot(),
			disk: bus.disk,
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
			tapePlayer: machine.tape,
			tapePlaybackActive: machine.isTapePlaying,
			tapeCycle: machine.tapeCycle,
			tapeBlockFinished: machine.isTapeBlockFinished,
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
		restored.bus.memory.restorePaging(register: hardware.pagingRegister, plus3Register: hardware.plus3PagingRegister ?? 0, locked: hardware.pagingLocked)
		restored.bus.keyboard.restore(rows: hardware.keyboardRows)
		restored.bus.setJoystick(ZXJoystickState(rawValue: hardware.kempston), on: .kempston)
		for (raw, joystick) in zip(hardware.keyJoysticks ?? [0, 0, 0], [ZXJoystick.sinclair1, .sinclair2, .cursor]) {
			restored.bus.setJoystick(ZXJoystickState(rawValue: raw), on: joystick)
		}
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
		if let disk = hardware.disk, restored.bus.disk != nil {
			restored.bus.disk = disk
		}
		restored.bus.sound.sampleClock.remainder = hardware.sampleClockRemainder
		restored.bus.sound.nextSampleCycle = hardware.nextSampleCycle
		restored.bus.sound.ayCycle = hardware.ayCycle
		restored.bus.sound.samples.removeAll(keepingCapacity: true)
		restored.frameCount = hardware.frameCount
		restored.restoreEvents(next: nextEvent, at: hardware.nextEventCycle)
		restored.video.frame.pixels = Array(hardware.videoFrame)
		restored.video.nextRow = hardware.videoNextRow
		restored.resumeRow()
		machine = restored

		totalCycles = snapshot.totalCycles
		pendingFrame = snapshot.pendingFrame
		pendingAudio = snapshot.pendingAudio
		hostFrames.clock.remainder = snapshot.host60HzCycleAccumulator
		hostFrames.debt = snapshot.host60HzCycleDebt
		tapeReadActivityScore = snapshot.tapeReadActivityScore
		fastTapeTrapPolicy = snapshot.fastTapeTrapPolicy
		try tapeDeck.restore(snapshot: snapshot.tapeDeckSnapshot)
		tapeHasNonFastLoadBlocks = snapshot.tapeDeckSnapshot.blocks.contains(where: { !$0.isFastLoadTrapCompatible })
		machine.restoreTape(
			snapshot.tapePlayer,
			playing: snapshot.tapePlaybackActive,
			cycle: snapshot.tapeCycle,
			blockFinished: snapshot.tapeBlockFinished
		)
		loadedTapeBlock = tapeDeck.currentBlock
		loadedTapeRevision = tapeDeck.revision
		tapeRuntimeDiagnostics = snapshot.tapeRuntimeDiagnostics
		pendingInputEvents = snapshot.pendingInputEvents
		syncTapeBlock()
	}
}

extension ZXSpectrum {
/// Whether the screen shows snow, as a real 48K, 128K or +2 does when code
/// runs with `I` in the memory the ULA shares. On by default.
///
	public var showsScreenSnow: Bool {
		get { machine.bus.showsSnow }
		set { machine.bus.showsSnow = newValue }
	}

/// Whether an input recording is playing back.
///
	public var isPlayingRecording: Bool {
		machine.isPlayingBack
	}

/// Starts playing an input recording, from its first snapshot, or from
/// power-on if it has none. Input from the keyboard and joysticks is
/// ignored while it plays; it stops at its end, or if the machine strays
/// from it, saying why in ``playbackError``.
///
/// - Parameters:
///   - recording: The recording.
///
/// - Throws: ``ZXError/invalidRecording(reason:)`` if it was recorded on
///   another model, or a snapshot in it can't be put back.
///
	public func play(_ recording: ZXInputRecording) throws {
		if let recordedModel = recording.model, recordedModel != model {
			throw ZXError.invalidRecording(
				reason: "The recording is from a \(recordedModel.displayName) Spectrum; this machine is a \(model.displayName)."
			)
		}
		reset()
		playbackBlocks = recording.blocks
		playedFrameCount = 0
		playbackError = nil
		guard try startRecordedFrames(from: 0, isStart: true) else {
			throw ZXError.invalidRecording(reason: "The recording has no frames.")
		}
	}

/// Stops playing an input recording, leaving the machine running from
/// where it got to.
///
	public func stopPlayback() {
		machine.stopPlayback()
		playbackBlocks = []
	}

// Starts the next run of frames from a block on, putting the machine in
// any snapshot before it. Returns whether there was one.
//
// As in Fuse, the first run starts at its recorded frame T-state; later
// runs carry on from where the frames or snapshot before left the machine.
//
// - Parameters:
//   - index: The block to look from.
//   - isStart: Whether playback is starting.
//
// - Returns: Whether frames are playing.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if a snapshot can't be
//   put back.
//
	private func startRecordedFrames(from index: Int, isStart: Bool) throws -> Bool {
		for blockIndex in index..<playbackBlocks.count {
			switch playbackBlocks[blockIndex] {
				case .snapshot(let snapshot):
					guard snapshot.model == model else {
						throw ZXError.invalidRecording(reason: "A snapshot in the recording is from a \(snapshot.model.displayName) Spectrum.")
					}
					machine.reset()
					snapshot.apply(to: &machine)

				case .frames(let run):
					guard let first = run.frames.first else {
						continue
					}
					if isStart && run.startCycle < model.cyclesPerFrame {
						machine.move(toFrameCycle: run.startCycle)
					}
					playbackBlockIndex = blockIndex
					playbackFrameIndex = 0
					machine.playRecordedFrame(fetches: first.fetches, input: first.input)
					return true
			}
		}
		return false
	}

// Moves playback on to the next frame once one has ended, stopping if the
// frame's port reads didn't match the recording or the recording is over.
//
	private func playNextRecordedFrame() {
		guard case .frames(let run) = playbackBlocks[playbackBlockIndex] else {
			return
		}
		let frame = run.frames[playbackFrameIndex]
		let read = machine.bus.recordedInputRead
		playedFrameCount += 1
		guard read == frame.input.count else {
			stopPlayback()
			playbackError = "Frame \(playedFrameCount) read \(read) ports, where the recording has \(frame.input.count)."
			return
		}

		playbackFrameIndex += 1
		if playbackFrameIndex < run.frames.count {
			let next = run.frames[playbackFrameIndex]
			machine.playRecordedFrame(fetches: next.fetches, input: next.input)
			return
		}
		do {
			if try !startRecordedFrames(from: playbackBlockIndex + 1, isStart: false) {
				stopPlayback()
			}
		}
		catch {
			stopPlayback()
			playbackError = "\(error)"
		}
	}
}
