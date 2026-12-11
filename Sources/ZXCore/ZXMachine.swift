//
//  ZXMachine.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Z80Core

/// A whole Spectrum: the Z80, its bus, and the ULA's frame.
///
/// The machine is a plain value. Its run loop executes instructions until the
/// next event in the frame, then handles the event:
///
/// - **Frame start** (T-state 0): the ULA raises INT, and the CPU takes the
///   interrupt at the end of the next instruction if interrupts are enabled.
/// - **Interrupt end** (T-state 32, or 36 on the 128K): the ULA drops INT. An
///   interrupt not taken by then is missed, as on the real machine.
/// - **Scanline**: as the beam finishes each row the picture shows, the ULA
///   draws it into ``video``'s frame or hands it to ``rowHandler``, and
///   captures the row below, ahead of the beam. The bus keeps the row up
///   to date with the changes the beam reaches in time.
/// - **Frame end**: the last row is finished, the sound catches up, and the
///   CPU's T-state count starts again at 0 for the next frame. Runs stop here,
///   so the host can take the frame before the next one draws over it.
///
/// While the tape plays, each of its edges is an event too: the EAR level
/// changes after the instruction that reaches it. Runs stop when a block
/// finishes, so the host can load the next one.
///
/// Between events the loop does nothing but step the CPU: contention, paging,
/// ports and sound all happen inside the bus, at the moment of each access.
///
public struct ZXMachine: Sendable {
/// The Spectrum being emulated.
///
	public let model: Model

/// The Z80.
///
	public var cpu: Z80CPU

/// Everything the Z80 is wired to.
///
	public var bus: ZXBus

/// Frames completed since power-on.
///
	public var frameCount: UInt64 = 0

/// The picture, drawn a row at a time as the frame goes by.
///
	public var video: ZXVideo

/// Where each row of the picture goes, once the beam has crossed it, instead
/// of being drawn into ``video``'s frame.
///
/// `nil`, the default, draws every row at once. A host that draws rows
/// some other way, on another thread or processor, or skips drawing them,
/// takes them here; ``video``'s frame is then left as it was. The handler
/// is called during ``run(for:)``, so should return quickly.
///
	public var rowHandler: (@Sendable (ZXVideoRow) -> Void)?

/// Whether ``run(for:)`` stops at the ROM's tape routines, so the host can
/// load or save a block instantly instead.
///
	public var stopsAtTapeTraps = false

/// The tape player, which drives EAR.
///
	public private(set) var tape = ZXTapePlayer()

/// Whether the tape is moving. A stopped tape holds its level.
///
	public private(set) var isTapePlaying = false

/// The frame T-state the tape has played up to.
///
	public private(set) var tapeCycle = 0

/// Whether the tape has finished its block. It stays there until the host
/// loads the next one or stops the tape.
///
	public private(set) var isTapeBlockFinished = false

// The frame T-state at which the tape next needs playing: its next edge,
// or never.
//
	private var tapeEventCycle = Int.max

/// What happens next in the frame.
///
	public private(set) var nextEvent = Event.interruptEnd

/// The frame T-state at which ``nextEvent`` happens.
///
	public private(set) var nextEventCycle = 0

/// Something that happens at a fixed point in every frame.
///
	public enum Event: UInt8, Sendable {
/// The ULA stops asserting the interrupt.
///
		case interruptEnd

/// A row of the picture is drawn.
///
		case scanline

/// The frame ends and the next one starts with an interrupt.
///
		case frameEnd
	}

/// What a run did.
///
	public struct RunResult: Sendable, Equatable {
/// The T-states that passed.
///
		public var cycles: Int

/// Whether the run stopped early, before the instruction at a tape trap
/// (see ``ZXTapeTrap``).
///
		public var stoppedAtTapeTrap: Bool

/// Whether the run stopped early because the frame ended: ``video``'s
/// frame is finished.
///
		public var endedFrame: Bool

/// Whether the run stopped early because the tape finished a block.
///
		public var endedTapeBlock: Bool
	}

/// A machine as at power-on, with `rom` (the model's ROM image) in place.
///
/// - Parameters:
///   - model: The Spectrum to emulate.
///   - rom: The ROM, ``Model/romSize`` bytes.
///
	public init(model: Model, rom: [UInt8]) {
		self.model = model
		cpu = Z80CPU()
		bus = ZXBus(model: model, rom: rom)
		video = ZXVideo(model: model)
		startFrame()
	}

/// What the reset button does: the CPU restarts at `0000`, memory is
/// cleared and the paging is reset. (Real RAM keeps its contents through a
/// reset; clearing it makes runs repeatable.)
///
	public mutating func reset() {
		cpu.reset()
		cpu.cycles = 0
		bus.reset()
		frameCount = 0
		isPlayingBack = false
		stopTape()
		tape = ZXTapePlayer()
		tapeCycle = 0
		startFrame()
	}

/// The T-state within the current frame.
///
	public var cycles: Int {
		cpu.cycles
	}

/// Runs whole instructions until at least `count` T-states have passed.
/// Stops early at the end of the frame, when the tape finishes a block,
/// and before a tape trap if ``stopsAtTapeTraps`` is set.
///
/// - Parameters:
///   - count: The T-states to run for.
///
/// - Returns: What the run did.
///
	public mutating func run(for count: Int) -> RunResult {
		if isPlayingBack {
			return runRecorded(for: count)
		}
		if snowPages & (1 &<< (cpu.i &>> 6)) != 0 {
			return runSnowing(for: count)
		}
		var elapsed = 0
		while elapsed < count {
			let start = cpu.cycles
			let limit = min(start &+ (count &- elapsed), nextEventCycle, tapeEventCycle)
			let stoppedAtTrap: Bool
			if stopsAtTapeTraps {
				stoppedAtTrap = runUntilTapeTrap(before: limit)
			}
			else {
				cpu.run(until: limit, &bus)
				stoppedAtTrap = false
			}
			elapsed &+= cpu.cycles &- start
			let endedFrame = handleDueEvents()
			if stoppedAtTrap || endedFrame || isTapeBlockFinished {
				return RunResult(
					cycles: elapsed,
					stoppedAtTapeTrap: stoppedAtTrap,
					endedFrame: endedFrame,
					endedTapeBlock: isTapeBlockFinished
				)
			}
		}
		return RunResult(cycles: elapsed, stoppedAtTapeTrap: false, endedFrame: false, endedTapeBlock: false)
	}

/// Whether an input recording is playing back: each frame ends once the
/// CPU has fetched the opcodes the recording says, rather than after the
/// model's T-states, and port reads return the recording's bytes.
///
	public private(set) var isPlayingBack = false

// The quarters of memory, by the top two bits of `I`, whose refreshes can
// snow the screen: those the ULA shares, while the screen shows snow.
//
	private var snowPages: UInt8 {
		guard bus.showsSnow && !model.hasGateArray else {
			return 0
		}
		return model.paging == .spectrum128 ? 0b1010 : 0b0010
	}

// The opcodes the CPU has still to fetch before the recorded frame ends.
//
	private var recordedFetchesLeft = 0

/// Plays the next frame of an input recording: the frame ends before the
/// first instruction after the CPU has fetched `fetches` opcodes from now,
/// and the interrupt is raised then, for that instruction only. Call it at
/// the start of each frame.
///
/// - Parameters:
///   - fetches: The opcodes the CPU fetches in the frame.
///   - input: What the frame's port reads return, in order.
///
	public mutating func playRecordedFrame(fetches: Int, input: [UInt8]) {
		if !isPlayingBack {
			isPlayingBack = true
			if nextEvent == .frameEnd {
				nextEventCycle = Int.max
			}
		}
		recordedFetchesLeft = fetches
		bus.playRecordedInput(input)
	}

/// Stops playing an input recording: frames last the model's T-states
/// again, and ports read the hardware.
///
	public mutating func stopPlayback() {
		guard isPlayingBack else {
			return
		}
		isPlayingBack = false
		bus.playRecordedInput(nil)
		if nextEvent == .frameEnd {
			nextEventCycle = model.cyclesPerFrame
		}
	}

// Runs a recorded frame for up to `count` T-states, an instruction at a
// time, ending the frame once the recording's fetches are done.
//
// - Parameters:
//   - count: The most T-states to run. The last instruction may overrun.
//
// - Returns: What the run did.
//
	private mutating func runRecorded(for count: Int) -> RunResult {
		var elapsed = 0
		while elapsed < count {
			if recordedFetchesLeft <= 0 {
				// The rows the beam hasn't reached are drawn from the screen
				// as it is now.
				//
				while video.nextRow < ZXScreen.height {
					beginRow()
				}
				endFrame(length: cpu.cycles)
				return RunResult(cycles: elapsed, stoppedAtTapeTrap: false, endedFrame: true, endedTapeBlock: false)
			}
			let start = cpu.cycles
			recordedFetchesLeft &-= stepReportingRefreshes()
			elapsed &+= cpu.cycles &- start

			// A recorded frame's interrupt is taken at once or not at all, as
			// recordings expect: one that is held off by DI or EI is lost.
			//
			cpu.interruptLine = false
			handleDueEvents()
		}
		return RunResult(cycles: elapsed, stoppedAtTapeTrap: false, endedFrame: false, endedTapeBlock: false)
	}

// Runs for up to `count` T-states an instruction at a time, while `I` is
// in memory whose refreshes can snow the screen, so each refresh reaches
// the bus. The CPU doesn't report refreshes itself, which keeps its opcode
// fetch small for the rest of the time.
//
// - Parameters:
//   - count: The most T-states to run. The last instruction may overrun.
//
// - Returns: What the run did.
//
	private mutating func runSnowing(for count: Int) -> RunResult {
		var elapsed = 0
		while elapsed < count {
			if stopsAtTapeTraps && isAtTapeTrap {
				return RunResult(cycles: elapsed, stoppedAtTapeTrap: true, endedFrame: false, endedTapeBlock: false)
			}
			let start = cpu.cycles
			_ = stepReportingRefreshes()
			elapsed &+= cpu.cycles &- start
			let endedFrame = handleDueEvents()
			if endedFrame || isTapeBlockFinished {
				return RunResult(cycles: elapsed, stoppedAtTapeTrap: false, endedFrame: endedFrame, endedTapeBlock: isTapeBlockFinished)
			}
		}
		return RunResult(cycles: elapsed, stoppedAtTapeTrap: false, endedFrame: false, endedTapeBlock: false)
	}

// Runs one instruction, or accepts an interrupt, first telling the bus of
// the refresh each of its M1 cycles makes, if `I` is where refreshes can
// snow the screen, and returns how many M1 cycles it has.
//
// An instruction's M1 cycles are worked out from its bytes, as the CPU
// fetches them: one for each `DD` or `FD` prefix, then one for the opcode,
// and one more after `CB` or `ED`, except that after `DD` or `FD` the
// bytes after `CB` are read without one. Each starts after any contention,
// and its refresh, with `R` as it stands, 2 T-states in. Accepting an
// interrupt has none that count, as in input recordings.
//
// - Returns: The M1 cycles.
//
	private mutating func stepReportingRefreshes() -> Int {
		let accepts = cpu.isNonMaskableInterruptPending || (cpu.interruptLine && cpu.iff1 && !cpu.isAfterEI)
		guard !accepts else {
			cpu.step(&bus)
			return 0
		}

		let snows = snowPages & (1 &<< (cpu.i &>> 6)) != 0
		var fetches = 0
		var address = cpu.pc
		var cycle = cpu.cycles
		var r = cpu.r
		var isIndexed = false
		var opcodesLeft = 1
		while opcodesLeft > 0 {
			cycle &+= bus.opcodeFetchWaitStates(address, at: cycle)
			if snows {
				bus.refresh(UInt16(cpu.i) &<< 8 | UInt16(r), at: cycle &+ 2)
			}
			let opcode = bus.memory.read(address)
			fetches &+= 1
			r = (r & 0x80) | ((r &+ 1) & 0x7F)
			cycle &+= 4
			address &+= 1
			opcodesLeft &-= 1
			if fetches == 1 || isIndexed {
				switch opcode {
					case 0xDD, 0xFD:
						isIndexed = true
						opcodesLeft = 1
					case 0xCB:
						opcodesLeft = isIndexed ? 0 : 1
						isIndexed = false
					case 0xED:
						opcodesLeft = 1
						isIndexed = false
					default:
						isIndexed = false
				}
			}
		}
		cpu.step(&bus)
		return fetches
	}

/// Runs exactly one instruction (or accepts one interrupt), ignoring tape
/// traps, and returns the T-states it took.
///
/// - Returns: The T-states it took.
///
	@discardableResult
	public mutating func step() -> Int {
		let start = cpu.cycles
		_ = stepReportingRefreshes()
		let elapsed = cpu.cycles &- start
		handleDueEvents()
		return elapsed
	}

/// Lets `count` T-states pass without the CPU doing anything, for work the
/// host does in its place, such as a tape trap.
///
/// - Parameters:
///   - count: The T-states to pass.
///
	public mutating func idle(for count: Int) {
		cpu.cycles &+= count
		handleDueEvents()
	}

/// Whether the CPU is about to run one of the ROM's tape routines.
///
	public var isAtTapeTrap: Bool {
		ZXTapeTrap.isTrap(cpu.pc) && bus.memory.isBASICROMPaged
	}

// Steps the CPU up to `limit`, stopping early at a tape trap. Returns
// whether it stopped at one.
//
// - Parameters:
//   - limit: The frame T-state to stop at.
//
// - Returns: Whether it stopped at a trap.
//
	private mutating func runUntilTapeTrap(before limit: Int) -> Bool {
		while cpu.cycles < limit {
			if isAtTapeTrap {
				return true
			}
			cpu.step(&bus)
		}
		return false
	}

// Handles every event that is due, and returns whether the frame ended.
//
// - Returns: Whether the frame ended.
//
	@discardableResult
	private mutating func handleDueEvents() -> Bool {
		if cpu.cycles >= tapeEventCycle {
			playTape()
		}
		var endedFrame = false
		while cpu.cycles >= nextEventCycle {
			switch nextEvent {
				case .interruptEnd:
					cpu.interruptLine = false
					video.nextRow = 0
					scheduleNextRow()
				case .scanline:
					beginRow()
					scheduleNextRow()
				case .frameEnd:
					endFrame(length: model.cyclesPerFrame)
					endedFrame = true
			}
		}
		return endedFrame
	}

// Finishes the row the beam has just crossed, then captures the next row
// of the picture from screen memory as it is now, before the beam reaches
// it, and gives it to the beam.
//
	private mutating func beginRow() {
		finishRow()

		// FLASH swaps ink and paper every 16 frames.
		//
		let flashInverted = (frameCount >> 4) & 1 != 0
		let border = bus.borderColor
		let row = video.nextRow
		let start = video.cycle(ofRow: row)
		video.nextRow &+= 1
		bus.memory.pages.withBytes(ofPage: bus.memory.screenPage) { screen in
			bus.beam.open(row: row, screen: screen, border: border, flashInverted: flashInverted, startingAt: start)
		}
	}

// Draws the row the beam holds, if any, or hands it to the row handler.
//
	private mutating func finishRow() {
		guard bus.beam.isOpen else {
			return
		}
		bus.beam.close()
		if let rowHandler {
			rowHandler(bus.beam.row)
		}
		else {
			bus.beam.draw(into: &video)
		}
	}

// Makes the next row's scanline the next event, or the end of the frame once
// every row is drawn.
//
	private mutating func scheduleNextRow() {
		if video.nextRow < ZXScreen.height {
			nextEvent = .scanline
			nextEventCycle = video.captureCycle(ofRow: video.nextRow)
		}
		else {
			// A recorded frame ends when the recording says, not here.
			//
			nextEvent = .frameEnd
			nextEventCycle = isPlayingBack ? Int.max : model.cyclesPerFrame
		}
	}

// Finishes the frame's sound, moves every frame T-state back a frame, and
// starts the next frame.
//
// - Parameters:
//   - length: The frame's T-states: the model's, or a recorded frame's.
//
	private mutating func endFrame(length: Int) {
		finishRow()
		bus.sound.catchUp(to: length)
		frameCount &+= 1

		cpu.cycles -= length
		bus.sound.frameDidEnd(cycles: length)
		bus.disk?.frameDidEnd(cycles: length)
		if isTapePlaying {
			// A stopped tape's time isn't used, and starting the tape sets
			// it, so it's only moved while the tape plays: moved every
			// frame, it would pass Int's lowest value on a 32-bit processor
			// after about 10 minutes.
			//
			tapeCycle -= length
		}
		if tapeEventCycle != Int.max {
			tapeEventCycle -= length
		}
		startFrame()
	}

// Raises the frame interrupt, and schedules its end.
//
	private mutating func startFrame() {
		cpu.interruptLine = true
		nextEvent = .interruptEnd
		nextEventCycle = model.interruptLength
	}

/// Loads the tape's next block, or empties it for `nil`, and sets EAR to
/// the block's starting level. A playing tape carries on from where the
/// last block finished, so no time is lost between blocks.
///
/// - Parameters:
///   - signal: The block, or `nil`.
///
	public mutating func loadTapeBlock(_ signal: ZXTapeSignal?) {
		tape.load(signal)
		isTapeBlockFinished = false
		playTape()
	}

/// Starts the tape moving from now.
///
	public mutating func startTape() {
		guard !isTapePlaying else {
			return
		}
		isTapePlaying = true
		isTapeBlockFinished = false
		tapeCycle = cpu.cycles
		scheduleTape()
	}

/// Stops the tape where it is.
///
	public mutating func stopTape() {
		isTapePlaying = false
		isTapeBlockFinished = false
		tapeEventCycle = Int.max
	}

// Plays the tape up to now, sets EAR, and works out when it next needs
// playing.
//
	private mutating func playTape() {
		let elapsed = isTapePlaying ? cpu.cycles - tapeCycle : 0
		let result = tape.advance(cycles: elapsed)
		bus.earHigh = result.earHigh
		guard isTapePlaying else {
			return
		}
		tapeCycle += result.cyclesConsumed
		if result.blockCompleted {
			isTapeBlockFinished = true
			tapeEventCycle = Int.max
		}
		else {
			scheduleTape()
		}
	}

// Works out when the tape next needs playing: its next edge, or never.
//
	private mutating func scheduleTape() {
		if let cycles = tape.cyclesUntilNextTransition() {
			tapeEventCycle = tapeCycle + cycles
		}
		else {
			// Finished (due now), or nothing to play.
			//
			tapeEventCycle = tape.isBlockCompleted ? tapeCycle : Int.max
		}
	}

/// Puts back the tape from a snapshot.
///
/// - Parameters:
///   - player: The tape player.
///   - playing: Whether the tape is moving.
///   - cycle: The frame T-state it has played up to.
///   - blockFinished: Whether it has finished its block.
///
	public mutating func restoreTape(_ player: ZXTapePlayer, playing: Bool, cycle: Int, blockFinished: Bool) {
		tape = player
		isTapePlaying = playing
		tapeCycle = cycle
		isTapeBlockFinished = blockFinished
		if playing && !blockFinished {
			scheduleTape()
		}
		else {
			tapeEventCycle = Int.max
		}
	}

/// Moves the machine to `cycle` in the frame without running anything, for
/// a snapshot taken partway through a frame. The interrupt and the next row
/// of the picture are those due from then on; rows above keep what they
/// showed.
///
/// - Parameters:
///   - cycle: The frame T-state, below ``Model/cyclesPerFrame``.
///
	public mutating func move(toFrameCycle cycle: Int) {
		precondition((0..<model.cyclesPerFrame).contains(cycle), "A frame T-state is below the frame's length")
		let shift = cycle - cpu.cycles
		cpu.cycles = cycle
		bus.sound.nextSampleCycle += shift
		bus.sound.ayCycle += shift
		if isTapePlaying {
			tapeCycle += shift
			scheduleTape()
		}
		if cycle < model.interruptLength {
			bus.beam.close()
			startFrame()
			return
		}
		cpu.interruptLine = false
		video.nextRow = 0
		while video.nextRow < ZXScreen.height && video.captureCycle(ofRow: video.nextRow) <= cycle {
			video.nextRow += 1
		}
		scheduleNextRow()
		resumeRow()
	}

/// Captures the row the beam is crossing, if it is partway across one, from
/// the screen as it is now, for a machine put back partway through a frame:
/// the rest of the row then shows what happens from here. Call it once the
/// frame events and ``ZXVideo/nextRow`` are in place.
///
	public mutating func resumeRow() {
		bus.beam.close()
		guard nextEvent != .interruptEnd && (1...ZXScreen.height).contains(video.nextRow) else {
			return
		}
		let row = video.nextRow - 1
		guard cpu.cycles < video.cycle(ofRow: row) + ZXBeam.cyclesToCrossRow else {
			return
		}
		video.nextRow = row
		beginRow()
	}

/// Puts back the frame events from a snapshot.
///
/// - Parameters:
///   - event: The next frame event.
///   - cycle: The frame T-state it happens at.
///
	public mutating func restoreEvents(next event: Event, at cycle: Int) {
		nextEvent = event
		nextEventCycle = cycle
	}
}

/// The ROM routines the tape traps replace, in the 48K BASIC ROM (ROM 1 on
/// the 128K).
///
public enum ZXTapeTrap {
/// SA-BYTES: saves `DE` bytes from `IX` with flag byte `A`.
///
	public static let saveBytes: UInt16 = 0x04C2

/// LD-BYTES: loads `DE` bytes to `IX`, expecting flag byte `A`, or
/// verifies them if carry is clear.
///
	public static let loadBytes: UInt16 = 0x0556

/// LD-BYTES past its set-up, where some loaders jump in.
///
	public static let loadBytesAfterSetup: UInt16 = 0x0562

/// The two `CALL LD-BYTES` in the ROM's LOAD command, trapped before the
/// call is made.
///
	public static let loadBytesCallSites: (UInt16, UInt16) = (0x076E, 0x0802)

/// On the +2A and +3, where the editor ROM reaches LD-BYTES in the 48K
/// BASIC ROM through a routine the ROM copies to RAM: the address that
/// routine returns to, and where it keeps the address to go back to in the
/// editor ROM.
///
	public static let plus3ROMSwitchReturn: (address: UInt16, savedReturn: UInt16) = (0x5B2A, 0x5B5A)

/// The two places in the +2A and +3 editor ROM that call LD-BYTES for a
/// LOAD command, as the ROM switch routine saves them.
///
	public static let plus3LoadReturns: (UInt16, UInt16) = (0x0887, 0x34EE)

/// Whether `address` is one of the tape traps.
///
/// - Parameters:
///   - address: The address the CPU is about to run.
///
/// - Returns: Whether it is a trap.
///
	public static func isTrap(_ address: UInt16) -> Bool {
		switch address {
			case saveBytes, loadBytes, loadBytesAfterSetup, loadBytesCallSites.0, loadBytesCallSites.1:
				true
			default:
				false
		}
	}

/// Whether `address` is one of the LOAD command's calls to LD-BYTES.
///
/// - Parameters:
///   - address: The address the CPU is about to run.
///
/// - Returns: Whether it is a call site.
///
	public static func isLoadCallSite(_ address: UInt16) -> Bool {
		address == loadBytesCallSites.0 || address == loadBytesCallSites.1
	}

/// Whether `address` is where the +2A and +3 editor ROM goes back to after
/// calling LD-BYTES for a LOAD command.
///
/// - Parameters:
///   - address: The address saved by the ROM switch routine.
///
/// - Returns: Whether it is one of the LOAD command's calls.
///
	public static func isPlus3LoadReturn(_ address: UInt16) -> Bool {
		address == plus3LoadReturns.0 || address == plus3LoadReturns.1
	}

/// Whether `address` is an entry point of LD-BYTES.
///
/// - Parameters:
///   - address: The address the CPU is about to run.
///
/// - Returns: Whether it is an entry point.
///
	public static func isLoadEntry(_ address: UInt16) -> Bool {
		address == loadBytes || address == loadBytesAfterSetup
	}
}
