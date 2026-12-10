//
//  Application.swift
//  ZXRun
//
//  Created by Matt Cox on 31/03/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import ArgumentParser
import EmulatorKit
import Foundation
import ZXSwift

/// Runs a Spectrum headless, for scripted, repeatable testing, or as an
/// interactive prompt.
///
@main
struct ZXRun: AsyncParsableCommand {
	private static let autoLoadFallbackFramesAfterCommand = 600

	static let configuration = CommandConfiguration(
		abstract: "Runs the ZX Spectrum emulator headlessly for deterministic CLI testing."
	)

/// The model: 16k, 48k, 128k, +2, +2a or +3.
///
	@Option(name: .shortAndLong, help: "Model: 16k, 48k, 128k, +2, +2a, or +3")
	var model: String = "48k"

/// A ROM file to use in place of the bundled one.
///
	@Option(name: .shortAndLong, help: "Optional path to an explicit ROM file", transform: URL.init(fileURLWithPath:))
	var rom: URL?

/// A TAP or TZX file to insert before running.
///
	@Option(name: .long, help: "Optional path to a TAP or TZX tape file to insert before execution", transform: URL.init(fileURLWithPath:))
	var tap: URL?

/// A `.dsk` disk image to put in the +3's drive A before running.
///
	@Option(name: .long, help: "Optional path to a .dsk disk image to put in the +3's drive A before execution", transform: URL.init(fileURLWithPath:))
	var disk: URL?

/// A `.dsk` disk image to put in the +3's drive B before running.
///
	@Option(name: .long, help: "Optional path to a .dsk disk image to put in the +3's drive B before execution", transform: URL.init(fileURLWithPath:))
	var diskB: URL?

/// Whether to pick the loader from the +3's start-up menu, which loads from
/// the disk in drive A.
///
	@ArgumentParser.Flag(name: .long, help: "Pick the loader from the +3's start-up menu once it is up, to load from the disk (requires --disk and frame-based execution)")
	var autoLoadDisk: Bool = false

/// Where to write the disk in drive A afterwards, as an extended `.dsk`
/// file.
///
	@Option(name: .long, help: "Optional output path for writing the disk in drive A as an extended .dsk file after execution", transform: URL.init(fileURLWithPath:))
	var saveDisk: URL?

/// The option TZX select blocks take, from 0. Defaults to the first.
///
	@Option(name: .long, help: "0-based option index for TZX Select (0x28) blocks")
	var tzxSelectIndex: Int?

/// Whether to type `LOAD ""` and ENTER once BASIC is ready.
///
	@ArgumentParser.Flag(name: .long, help: "Auto-type LOAD \"\" and ENTER during startup (requires --tap and frame-based execution)")
	var autoLoadTape: Bool = false

/// Whether to put the tape's blocks straight into memory, without loading.
///
	@ArgumentParser.Flag(name: .long, help: "Bypass keyboard entry and quick-load tape blocks directly into memory")
	var quickLoadTape: Bool = false

/// Whether to turn the tape traps off, so tapes play in real time.
///
	@ArgumentParser.Flag(name: .long, help: "Disable ROM fast tape load/save traps and use signal-level tape playback only")
	var disableFastTapeTraps: Bool = false

/// When the tape traps load and save: automatic, enabled or disabled.
///
	@Option(name: .long, help: "Fast tape trap policy: automatic, enabled, or disabled")
	var fastTapeTraps: String?

/// Where to jump after a quick-load, in hex (`0x`) or decimal.
///
	@Option(name: .long, help: "Optional address to jump to after --quick-load-tape (hex 0xNNNN or decimal)")
	var quickLoadJump: String?

/// Whether to jump to the tape's loader after a quick-load, worked out
/// from where its code blocks load.
///
	@ArgumentParser.Flag(name: .long, help: "After quick-load, set PC to an inferred tape loader entry address")
	var quickLoadStartLoader: Bool = false

/// T-states to run for.
///
	@Option(name: .shortAndLong, help: "Run for an explicit number of cycles")
	var cycles: Int?

/// 60 Hz host frames to run for.
///
	@Option(name: .shortAndLong, help: "Run for an explicit number of 60Hz frame budgets")
	var frames: Int?

/// Where to write the last frame, as a PPM image.
///
	@Option(name: .long, help: "Optional output path for dumping the latest frame as a binary PPM image", transform: URL.init(fileURLWithPath:))
	var dumpFrame: URL?

/// Where to write the sound, as a 16-bit mono WAV file.
///
	@Option(name: .long, help: "Optional output path for dumping generated mono audio as a 16-bit PCM WAV file", transform: URL.init(fileURLWithPath:))
	var dumpAudio: URL?

/// Where to write the tape afterwards, as a TAP file.
///
	@Option(name: .long, help: "Optional output path for writing the resulting tape deck as a TAP file", transform: URL.init(fileURLWithPath:))
	var saveTap: URL?

/// A snapshot to start from.
///
	@Option(name: .long, help: "Optional path to load a machine snapshot before execution: one of ours, or a .sna, .z80 or .szx file", transform: URL.init(fileURLWithPath:))
	var loadSnapshot: URL?

/// Where to write a snapshot afterwards.
///
	@Option(name: .long, help: "Optional output path for writing a machine snapshot after execution", transform: URL.init(fileURLWithPath:))
	var saveSnapshot: URL?

/// Leaves out the screen snow a real 48K, 128K or +2 shows.
///
	@Flag(name: .long, help: "Leave out the screen snow a real 48K, 128K or +2 shows when I is in contended memory")
	var noSnow = false

/// An input recording (`.rzx`) to play back.
///
	@Option(name: .long, help: "Optional path to an .rzx input recording to play back", transform: URL.init(fileURLWithPath:))
	var playback: URL?

/// A JSON input movie to replay: key and joystick events by frame.
///
	@Option(name: .long, help: "Optional path to a JSON input movie for deterministic frame-indexed replay", transform: URL.init(fileURLWithPath:))
	var inputMovie: URL?

/// Where to write a JSON input movie of an interactive session.
///
	@Option(name: .long, help: "Optional output path for recording an interactive JSON input movie", transform: URL.init(fileURLWithPath:))
	var recordInputMovie: URL?

/// Keys to hold for the whole run.
///
	@Option(name: .long, parsing: .upToNextOption, help: "ZX keys to hold for the whole run (e.g. --hold-key a --hold-key enter)")
	var holdKey: [String] = []

/// Joystick directions and fire to hold for the whole run.
///
	@Option(name: .long, parsing: .upToNextOption, help: "Joystick directions and fire to hold: up down left right fire")
	var joystick: [String] = []

/// The joystick --joystick holds: kempston, sinclair1, sinclair2 or cursor.
///
	@Option(name: .long, help: "Joystick --joystick holds: kempston, sinclair1, sinclair2, or cursor")
	var joystickType: String = "kempston"

/// Whether to print each instruction as it runs.
///
	@ArgumentParser.Flag(name: .shortAndLong, help: "Emit per-instruction trace output")
	var trace: Bool = false

/// Whether to print a hash of the machine's state at the end.
///
	@ArgumentParser.Flag(name: .long, help: "Print a deterministic hash of final machine state")
	var checkpointHash: Bool = false

/// The hash the machine's state should end with. The command fails if it
/// doesn't.
///
	@Option(name: .long, help: "Expected final checkpoint hash; command fails if actual hash differs")
	var expectHash: String?

/// The hashes frames should have, as `<frame>:<hash>`. The command fails
/// if one doesn't.
///
	@Option(name: .long, parsing: .upToNextOption, help: "Expected video hash at host frame: <frame>:<hash>. Can be repeated.")
	var expectFrameHash: [String] = []

/// Times to run, checking each run ends the same.
///
	@Option(name: [.customLong("repeat"), .long], help: "Run the same scenario multiple times and assert deterministic output")
	var repeatCount: Int = 1

/// Whether to start an interactive prompt.
///
	@ArgumentParser.Flag(name: .long, help: "Start an interactive emulator REPL")
	var interactive: Bool = false

/// Checks the options make sense together.
///
/// - Throws: `ValidationError` if they don't.
///
	mutating func validate() throws {
		guard Model(argument: model) != nil else {
			throw ValidationError("Unsupported model: \(model). Use 16k, 48k, 128k, +2, +2a, or +3.")
		}

		if let rom {
			guard FileManager.default.fileExists(atPath: rom.path(percentEncoded: false)) else {
				throw ValidationError("ROM file does not exist: \(rom.path(percentEncoded: false))")
			}
		}

		if let tap {
			guard FileManager.default.fileExists(atPath: tap.path(percentEncoded: false)) else {
				throw ValidationError("Tape file does not exist: \(tap.path(percentEncoded: false))")
			}
		}

		if let loadSnapshot {
			guard FileManager.default.fileExists(atPath: loadSnapshot.path(percentEncoded: false)) else {
				throw ValidationError("Snapshot file does not exist: \(loadSnapshot.path(percentEncoded: false))")
			}
		}

		if let playback {
			guard FileManager.default.fileExists(atPath: playback.path(percentEncoded: false)) else {
				throw ValidationError("Recording file does not exist: \(playback.path(percentEncoded: false))")
			}
		}

		if let inputMovie {
			guard FileManager.default.fileExists(atPath: inputMovie.path(percentEncoded: false)) else {
				throw ValidationError("Input movie file does not exist: \(inputMovie.path(percentEncoded: false))")
			}
		}

		if let tzxSelectIndex, tzxSelectIndex < 0 {
			throw ValidationError("--tzx-select-index must be zero or greater")
		}

		if autoLoadTape && tap == nil {
			throw ValidationError("--auto-load-tape requires --tap")
		}

		if quickLoadTape && tap == nil {
			throw ValidationError("--quick-load-tape requires --tap")
		}

		if let fastTapeTraps {
			_ = try parseFastTapeTrapPolicy(fastTapeTraps)
			if disableFastTapeTraps {
				throw ValidationError("--disable-fast-tape-traps cannot be combined with --fast-tape-traps")
			}
		}

		if autoLoadTape && cycles != nil {
			throw ValidationError("--auto-load-tape requires --frames mode (do not pass --cycles)")
		}

		if autoLoadDisk && disk == nil {
			throw ValidationError("--auto-load-disk requires --disk")
		}

		if autoLoadDisk && autoLoadTape {
			throw ValidationError("--auto-load-disk cannot be combined with --auto-load-tape")
		}

		if autoLoadDisk && cycles != nil {
			throw ValidationError("--auto-load-disk requires --frames mode (do not pass --cycles)")
		}

		if inputMovie != nil && cycles != nil {
			throw ValidationError("--input-movie requires --frames mode (do not pass --cycles)")
		}

		if !expectFrameHash.isEmpty && cycles != nil {
			throw ValidationError("--expect-frame-hash requires --frames mode (do not pass --cycles)")
		}

		if trace && cycles != nil && dumpAudio != nil {
			throw ValidationError("--dump-audio is not supported with --trace in --cycles mode")
		}

		if repeatCount <= 0 {
			throw ValidationError("--repeat must be greater than zero")
		}

		if repeatCount > 1 && trace {
			throw ValidationError("--repeat is not supported with --trace")
		}

		if repeatCount > 1 && (dumpFrame != nil || dumpAudio != nil || saveTap != nil || saveDisk != nil || saveSnapshot != nil) {
			throw ValidationError("--repeat cannot be combined with --dump-frame, --dump-audio, --save-tap, --save-disk, or --save-snapshot")
		}

		if repeatCount > 1 && recordInputMovie != nil {
			throw ValidationError("--repeat cannot be combined with --record-input-movie")
		}

		if let cycles, cycles <= 0 {
			throw ValidationError("--cycles must be greater than zero")
		}

		if let frames, frames <= 0 {
			throw ValidationError("--frames must be greater than zero")
		}

		if cycles != nil && frames != nil {
			throw ValidationError("Specify either --cycles or --frames, not both")
		}

		if interactive {
			if repeatCount > 1 {
				throw ValidationError("--interactive does not support --repeat")
			}
			if cycles != nil || frames != nil {
				throw ValidationError("--interactive cannot be combined with --cycles or --frames")
			}
			if dumpFrame != nil || dumpAudio != nil || saveTap != nil || saveDisk != nil || saveSnapshot != nil {
				throw ValidationError("--interactive cannot be combined with --dump-frame, --dump-audio, --save-tap, --save-disk, or --save-snapshot")
			}
			if checkpointHash || expectHash != nil {
				throw ValidationError("--interactive cannot be combined with --checkpoint-hash or --expect-hash")
			}
			if inputMovie != nil {
				throw ValidationError("--interactive cannot be combined with --input-movie")
			}
			if !expectFrameHash.isEmpty {
				throw ValidationError("--interactive cannot be combined with --expect-frame-hash")
			}
		}
		else if recordInputMovie != nil {
			throw ValidationError("--record-input-movie currently requires --interactive")
		}

		_ = try parseExpectedFrameHashMap()

		for key in holdKey {
			guard ZXKey(argument: key) != nil else {
				throw ValidationError("Unknown key '\(key)'.")
			}
		}

		for direction in joystick {
			guard parseJoystickToken(direction) != nil else {
				throw ValidationError("Unknown joystick token '\(direction)'. Use up/down/left/right/fire.")
			}
		}

		guard parseJoystickType(joystickType) != nil else {
			throw ValidationError("Unknown joystick type '\(joystickType)'. Use kempston, sinclair1, sinclair2, or cursor.")
		}

		if let quickLoadJump {
			_ = try parseAddress(quickLoadJump, label: "--quick-load-jump")
		}
	}

/// Runs the machine as the options say.
///
/// - Throws: An error if a file can't be read or written, or a run doesn't
/// match what was expected.
///
	mutating func run() async throws {
		guard let selectedModel = Model(argument: model) else {
			throw ValidationError("Unsupported model: \(model)")
		}

		let provider: any ROMProvider
		if let rom {
			let data = try Data(contentsOf: rom)
			provider = StaticROMProvider(roms: [selectedModel: data])
		}
		else {
			provider = BundleROMProvider()
		}

		if interactive {
			try runInteractive(
				selectedModel: selectedModel,
				romProvider: provider,
				loadSnapshotPath: loadSnapshot
			)
			return
		}

		let shouldComputeHash = checkpointHash || expectHash != nil || repeatCount > 1
		let expectedFrameHashMap = try parseExpectedFrameHashMap()
		var baseline: RunSummary?
		for attempt in 1...repeatCount {
			let summary = try runOnce(
				selectedModel: selectedModel,
				romProvider: provider,
				computeHash: shouldComputeHash,
				expectedFrameHashes: expectedFrameHashMap,
				shouldDumpArtifacts: attempt == 1,
				loadSnapshotPath: loadSnapshot,
				saveSnapshotPath: saveSnapshot
			)

			if let baseline {
				if summary.totalCycles != baseline.totalCycles
					|| summary.programCounter != baseline.programCounter
					|| summary.checkpointHash != baseline.checkpointHash
					|| summary.observedFrameHashes != baseline.observedFrameHashes
				{
					throw ValidationError(
						"""
						Non-deterministic run detected at iteration \(attempt).
						expected cycles=\(baseline.totalCycles) pc=\(String(format: "%04X", baseline.programCounter)) hash=\(baseline.checkpointHash ?? "<none>")
						expected frameHashes=\(formatFrameHashObservations(baseline.observedFrameHashes))
						actual   cycles=\(summary.totalCycles) pc=\(String(format: "%04X", summary.programCounter)) hash=\(summary.checkpointHash ?? "<none>")
						actual   frameHashes=\(formatFrameHashObservations(summary.observedFrameHashes))
						"""
					)
				}
			}
			else {
				baseline = summary
			}
		}

		guard let final = baseline else {
			throw ValidationError("No run results were produced.")
		}

		if let expectedHash = expectHash?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
			guard final.checkpointHash?.uppercased() == expectedHash else {
				throw ValidationError(
					"Checkpoint hash mismatch. expected=\(expectedHash) actual=\(final.checkpointHash ?? "<none>")"
				)
			}
		}

		if checkpointHash, let hash = final.checkpointHash {
			print("CheckpointHash:\(hash)")
		}

		if repeatCount > 1 {
			print("Determinism:PASS (\(repeatCount) runs)")
		}
		print(String(format: "Model:%@  cycles:%d  PC:%04X", selectedModel.displayName, final.totalCycles, final.programCounter))
	}

// Runs the interactive prompt: reads commands to step, type, load and
// save until told to quit.
//
// - Parameters:
//   - selectedModel: The model to run.
//   - romProvider: Where the ROM comes from.
//   - loadSnapshotPath: A snapshot to start from, if any.
//
// - Throws: An error if the machine can't be made, or a file can't be read or
// written.
//
	private func runInteractive(
		selectedModel: Model,
		romProvider: any ROMProvider,
		loadSnapshotPath: URL?
	) throws {
		let machine = try prepareMachine(
			selectedModel: selectedModel,
			romProvider: romProvider,
			loadSnapshotPath: loadSnapshotPath
		)
		try applyQuickLoadIfRequested(machine: machine)
		var hostFrameCounter = 0
		let initialTapeBlocks = machine.remainingTapeBlocks
		var autoLoadFallbackApplied = false
		var autoLoadSequencer = AutoLoadKeyboardSequencer()
		var loaderStartReached = false
		var inputMovieRecorder = recordInputMovie.map { InputMovieRecorder(outputURL: $0) }

		func enqueueInteractiveInput(_ event: ZXInputEvent) {
			machine.enqueueInput(event)
			inputMovieRecorder?.record(event, atFrame: hostFrameCounter + 1)
		}

		func writeInputMovieRecordingIfRequested() throws {
			guard let inputMovieRecorder else {
				return
			}
			try inputMovieRecorder.write()
			print("Recorded input movie to \(inputMovieRecorder.outputURL.path(percentEncoded: false)).")
		}

		print("ZXRun interactive mode")
		print("Model: \(selectedModel.displayName)")
		if let recordInputMovie {
			print("Recording input movie: \(recordInputMovie.path(percentEncoded: false))")
		}
		print("Type `help` for commands, `quit` to exit.")
		printStatus(machine: machine)

		while true {
			FileHandle.standardOutput.write(Data("> ".utf8))
			guard let line = readLine() else {
				try writeInputMovieRecordingIfRequested()
				print("\nExiting interactive mode.")
				return
			}

			let tokens = tokenizeCommand(line)
			guard let command = tokens.first?.lowercased() else {
				continue
			}

			do {
				switch command {
					case "help", "?":
						print(interactiveHelp)

					case "status":
						printStatus(machine: machine)

					case "peek":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: peek <address> [count]")
						}
						let address = try parseAddress(tokens[1], label: "address")
						let count = try parsePositiveInt(optionalToken: tokens.dropFirst(2).first, defaultValue: 1, label: "count")
						let bytes = (0..<count).map { offset -> String in
							let byte = machine.memory.read(address &+ UInt16(offset))
							return String(format: "%02X", byte)
						}.joined(separator: " ")
						print(String(format: "%04X: %@", address, bytes))

					case "inport", "portin":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: inport <address>")
						}
						let address = try parseAddress(tokens[1], label: "port address")
						let value = machine.ports.read(address)
						print(String(format: "%04X => %02X", address, value))

					case "stepf", "frames", "runf":
						let count = try parsePositiveInt(optionalToken: tokens.dropFirst().first, defaultValue: 1, label: "frame count")
						var cycleSum = 0
						for _ in 0..<count {
							let result = try stepInteractiveHostFrame(
								machine,
								frameCounter: &hostFrameCounter,
								initialTapeBlocks: initialTapeBlocks,
								autoLoadFallbackApplied: &autoLoadFallbackApplied,
								autoLoadSequencer: &autoLoadSequencer,
								loaderStartReached: &loaderStartReached
							)
							cycleSum += result.cyclesExecuted
							if loaderStartReached {
								break
							}
						}
						print("Ran \(count) host frame(s), +\(cycleSum) cycles (total \(machine.totalCycles)).")
						if loaderStartReached {
							print("Auto-load: reached inferred loader entry; frame stepping stopped early.")
						}

					case "stepc", "cycles", "runc":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: stepc <cycles>")
						}
						let budget = try parsePositiveInt(tokens[1], label: "cycle budget")
						let result = try machine.step(cycleBudget: budget)
						print("Ran cycle budget \(budget), executed \(result.cyclesExecuted), total \(machine.totalCycles).")

					case "setpc":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: setpc <address>")
						}
						let address = try parseAddress(tokens[1], label: "program counter")
						setProgramCounter(address, machine: machine)
						print(String(format: "Set PC to %04X.", address))

					case "quickload":
						let report = try quickLoadTapeIntoMachine(machine)
						print(
							"Quick-loaded \(report.loadedDataBlocks) data block(s), " +
							"\(report.loadedCodeBlocks) code block(s), \(report.loadedProgramBlocks) program block(s)."
						)
						if let line = report.lastAutostartLine {
							print("Last program autostart line: \(line)")
						}
						if !report.loadedCodeStartAddresses.isEmpty {
							let starts = report.loadedCodeStartAddresses.map { String(format: "%04X", $0) }.joined(separator: ",")
							print("Code start addresses: \(starts)")
						}

					case "keydown", "kd":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: keydown <key>")
						}
						guard let key = ZXKey(argument: tokens[1]) else {
							throw ValidationError("Unknown key '\(tokens[1])'.")
						}
						enqueueInteractiveInput(.keyDown(key))
						print("Queued key down: \(tokens[1]).")

					case "keyup", "ku":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: keyup <key>")
						}
						guard let key = ZXKey(argument: tokens[1]) else {
							throw ValidationError("Unknown key '\(tokens[1])'.")
						}
						enqueueInteractiveInput(.keyUp(key))
						print("Queued key up: \(tokens[1]).")

					case "keytap", "kt":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: keytap <key> [host-frames-held]")
						}
						guard let key = ZXKey(argument: tokens[1]) else {
							throw ValidationError("Unknown key '\(tokens[1])'.")
						}
						let heldFrames = try parsePositiveInt(optionalToken: tokens.dropFirst(2).first, defaultValue: 1, label: "held frame count")
						enqueueInteractiveInput(.keyDown(key))
						for _ in 0..<heldFrames {
							_ = try stepInteractiveHostFrame(
								machine,
								frameCounter: &hostFrameCounter,
								initialTapeBlocks: initialTapeBlocks,
								autoLoadFallbackApplied: &autoLoadFallbackApplied,
								autoLoadSequencer: &autoLoadSequencer,
								loaderStartReached: &loaderStartReached
							)
							if loaderStartReached {
								break
							}
						}
						enqueueInteractiveInput(.keyUp(key))
						_ = try stepInteractiveHostFrame(
							machine,
							frameCounter: &hostFrameCounter,
							initialTapeBlocks: initialTapeBlocks,
							autoLoadFallbackApplied: &autoLoadFallbackApplied,
							autoLoadSequencer: &autoLoadSequencer,
							loaderStartReached: &loaderStartReached
						)
						print("Tapped key \(tokens[1]) for \(heldFrames) host frame(s).")

					case "clearkeys", "keys-clear":
						enqueueInteractiveInput(.clearAllKeys)
						print("Queued clear-all-keys.")

					case "joystick", "joy":
						// An optional joystick type first, then what it holds.
						//
						var arguments = Array(tokens.dropFirst())
						let type = arguments.first.flatMap(parseJoystickType) ?? .kempston
						if let first = arguments.first, parseJoystickType(first) != nil {
							arguments.removeFirst()
						}
						let state: ZXJoystickState
						if arguments.isEmpty || arguments[0].lowercased() == "none" {
							state = []
						}
						else {
							var parsed = ZXJoystickState()
							for token in arguments {
								guard let bit = parseJoystickToken(token) else {
									throw ValidationError("Unknown joystick token '\(token)'. Use up/down/left/right/fire.")
								}
								parsed.insert(bit)
							}
							state = parsed
						}
						enqueueInteractiveInput(.setJoystick(type, state))
						print("Set the \(type.displayName) joystick to 0x\(String(format: "%02X", state.rawValue)).")

					case "saveframe", "frame-save":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: saveframe <path>")
						}
						let outputURL = URL(fileURLWithPath: tokens[1])
						var frame = machine.consumeFrameIfReady()
						if frame == nil {
							for _ in 0..<3 where frame == nil {
								_ = try stepInteractiveHostFrame(
									machine,
									frameCounter: &hostFrameCounter,
									initialTapeBlocks: initialTapeBlocks,
									autoLoadFallbackApplied: &autoLoadFallbackApplied,
									autoLoadSequencer: &autoLoadSequencer,
									loaderStartReached: &loaderStartReached
								)
								frame = machine.consumeFrameIfReady()
							}
						}
						guard let frame else {
							throw ValidationError("No frame available to save.")
						}
						try writeFrame(frame, to: outputURL)
						print("Saved frame to \(outputURL.path(percentEncoded: false)).")

					case "loaddisk", "disk-load":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: loaddisk <path> [a|b]")
						}
						let inputURL = URL(fileURLWithPath: tokens[1])
						let drive = tokens.count >= 3 && tokens[2].lowercased() == "b" ? 1 : 0
						try machine.insertDisk(data: Data(contentsOf: inputURL), drive: drive)
						print("Loaded disk: \(inputURL.path(percentEncoded: false)) into drive \(drive == 0 ? "A" : "B").")

					case "loadtap", "tap-load":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: loadtap <path>")
						}
						let inputURL = URL(fileURLWithPath: tokens[1])
						let tapeData = try Data(contentsOf: inputURL)
						try machine.insertTape(data: tapeData)
						print("Loaded tape: \(inputURL.path(percentEncoded: false)) (\(machine.remainingTapeBlocks) block(s)).")

					case "savetap", "tap-save":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: savetap <path>")
						}
						let outputURL = URL(fileURLWithPath: tokens[1])
						guard let tapeData = machine.makeTapeData(), !tapeData.isEmpty else {
							throw ValidationError("No tape data available to write.")
						}
						try tapeData.write(to: outputURL, options: .atomic)
						print("Saved tape image to \(outputURL.path(percentEncoded: false)).")

					case "savesnapshot", "snap-save":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: savesnapshot <path>")
						}
						let outputURL = URL(fileURLWithPath: tokens[1])
						try writeSnapshot(machine.makeSnapshot(), to: outputURL)
						print("Saved snapshot to \(outputURL.path(percentEncoded: false)).")

					case "loadsnapshot", "snap-load":
						guard tokens.count >= 2 else {
							throw ValidationError("Usage: loadsnapshot <path>")
						}
						let inputURL = URL(fileURLWithPath: tokens[1])
						try loadSnapshot(from: inputURL, into: machine)
						print("Loaded snapshot from \(inputURL.path(percentEncoded: false)).")

					case "hash":
						print("CheckpointHash:\(checkpointHashString(for: machine))")

					case "quit", "exit":
						try writeInputMovieRecordingIfRequested()
						print("Exiting interactive mode.")
						return

					default:
						print("Unknown command '\(command)'. Type `help`.")
				}
			}
			catch {
				print("Error: \(error)")
			}
		}
	}

// What a scripted run ended with, to compare between repeats.
//
	private struct RunSummary {
/// T-states run.
///
		let totalCycles: Int

/// Where the CPU ended up.
///
		let programCounter: UInt16

/// The hash of the machine's state, if asked for.
///
		let checkpointHash: String?

/// The hashes of the frames checked, by frame.
///
		let observedFrameHashes: [Int: String]
	}

// An input movie as stored in JSON.
//
	private struct InputMovieFile: Codable {
/// The format version. 1, or missing in old files.
///
		let version: Int?

/// The events, in order.
///
		let events: [Event]

/// One input event.
///
		struct Event: Codable {
/// The host frame it happens on, from 1.
///
			let frame: Int

/// What happens: keydown, keyup, chord, clear, or setJoystick (or
/// setKempston, from older movies).
///
			let action: String

/// The key, for keydown and keyup.
///
			let key: String?

/// The keys, for a chord.
///
			let keys: [String]?

/// The directions and fire held, for setJoystick.
///
			let joystick: [String]?

/// The joystick, for setJoystick: kempston, sinclair1, sinclair2 or
/// cursor. Kempston if absent.
///
			let joystickType: String?

/// Initialize a new event.
///
/// - Parameters:
///   - frame: The host frame it happens on, from 1.
///   - action: What happens.
///   - key: The key, for keydown and keyup.
///   - keys: The keys, for a chord.
///   - joystick: The directions and fire held, for setJoystick.
///   - joystickType: The joystick, for setJoystick.
///
			init(
				frame: Int,
				action: String,
				key: String? = nil,
				keys: [String]? = nil,
				joystick: [String]? = nil,
				joystickType: String? = nil
			) {
				self.frame = frame
				self.action = action
				self.key = key
				self.keys = keys
				self.joystick = joystick
				self.joystickType = joystickType
			}
		}
	}

// An input movie ready to replay: the events for each frame.
//
	private struct InputMovieReplay {
/// A movie with no events.
///
		static let empty = InputMovieReplay(eventsByFrame: [:])

		private let eventsByFrame: [Int: [ZXInputEvent]]

/// Initialize a new replay.
///
/// - Parameters:
///   - eventsByFrame: The events for each host frame.
///
		init(eventsByFrame: [Int: [ZXInputEvent]]) {
			self.eventsByFrame = eventsByFrame
		}

/// Queues a frame's events on the machine.
///
/// - Parameters:
///   - frame: The host frame, from 1.
///   - machine: The machine.
///
		func apply(frame: Int, to machine: ZXSpectrum) {
			guard let events = eventsByFrame[frame] else {
				return
			}
			for event in events {
				machine.enqueueInput(event)
			}
		}
	}

// Records an interactive session's input as an input movie.
//
	private struct InputMovieRecorder {
/// Where the movie goes.
///
		let outputURL: URL
		private(set) var events: [InputMovieFile.Event] = []

/// Records one event.
///
/// - Parameters:
///   - inputEvent: The event.
///   - frame: The host frame it happened on. Before 1 counts as 1.
///
		mutating func record(_ inputEvent: ZXInputEvent, atFrame frame: Int) {
			let clampedFrame = max(1, frame)
			switch inputEvent {
				case .keyDown(let key):
					events.append(.init(
						frame: clampedFrame,
						action: "keyDown",
						key: Self.canonicalInputMovieKeyName(key)
					))

				case .keyUp(let key):
					events.append(.init(
						frame: clampedFrame,
						action: "keyUp",
						key: Self.canonicalInputMovieKeyName(key)
					))

				case .clearAllKeys:
					events.append(.init(
						frame: clampedFrame,
						action: "clearAllKeys"
					))

				case .setJoystick(let joystick, let state):
					events.append(.init(
						frame: clampedFrame,
						action: "setJoystick",
						joystick: Self.canonicalJoystickTokens(from: state),
						joystickType: joystick.rawValue
					))
			}
		}

/// Writes the movie as JSON.
///
/// - Throws: An error if the file can't be written.
///
		func write() throws {
			let movie = InputMovieFile(version: 1, events: events)
			let encoder = JSONEncoder()
			encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
			let data = try encoder.encode(movie)
			try data.write(to: outputURL, options: .atomic)
		}

// The movie's names for what a joystick state holds.
//
// - Parameters:
//   - state: The joystick state.
//
// - Returns: Its names: up, down, left, right, fire.
//
		private static func canonicalJoystickTokens(from state: ZXJoystickState) -> [String] {
			var tokens: [String] = []
			if state.contains(.up) {
				tokens.append("up")
			}
			if state.contains(.down) {
				tokens.append("down")
			}
			if state.contains(.left) {
				tokens.append("left")
			}
			if state.contains(.right) {
				tokens.append("right")
			}
			if state.contains(.fire) {
				tokens.append("fire")
			}
			return tokens
		}

// The movie's name for a key.
//
// - Parameters:
//   - key: The key.
//
// - Returns: Its name.
//
		private static func canonicalInputMovieKeyName(_ key: ZXKey) -> String {
			switch key {
				case .capsShift:
					return "caps-shift"
				case .symbolShift:
					return "symbol-shift"
				case .enter:
					return "enter"
				case .space:
					return "space"
				case .num0:
					return "0"
				case .num1:
					return "1"
				case .num2:
					return "2"
				case .num3:
					return "3"
				case .num4:
					return "4"
				case .num5:
					return "5"
				case .num6:
					return "6"
				case .num7:
					return "7"
				case .num8:
					return "8"
				case .num9:
					return "9"
				case .a:
					return "a"
				case .b:
					return "b"
				case .c:
					return "c"
				case .d:
					return "d"
				case .e:
					return "e"
				case .f:
					return "f"
				case .g:
					return "g"
				case .h:
					return "h"
				case .i:
					return "i"
				case .j:
					return "j"
				case .k:
					return "k"
				case .l:
					return "l"
				case .m:
					return "m"
				case .n:
					return "n"
				case .o:
					return "o"
				case .p:
					return "p"
				case .q:
					return "q"
				case .r:
					return "r"
				case .s:
					return "s"
				case .t:
					return "t"
				case .u:
					return "u"
				case .v:
					return "v"
				case .w:
					return "w"
				case .x:
					return "x"
				case .y:
					return "y"
				case .z:
					return "z"
			}
		}
	}

// Runs the machine once as the options say, writing any files asked for,
// and returns what it ended with.
//
// - Parameters:
//   - selectedModel: The model to run.
//   - romProvider: Where the ROM comes from.
//   - computeHash: Whether to hash the machine's state at the end.
//   - expectedFrameHashes: The hashes frames should have, by frame.
//   - shouldDumpArtifacts: Whether to write the frame, sound and tape files asked for.
//   - loadSnapshotPath: A snapshot to start from, if any.
//   - saveSnapshotPath: Where to write a snapshot at the end, if anywhere.
//
// - Returns: What the run ended with.
//
// - Throws: An error if a file can't be read or written, or a frame's hash
// doesn't match.
//
	private func runOnce(
		selectedModel: Model,
		romProvider: any ROMProvider,
		computeHash: Bool,
		expectedFrameHashes: [Int: String],
		shouldDumpArtifacts: Bool,
		loadSnapshotPath: URL?,
		saveSnapshotPath: URL?
	) throws -> RunSummary {
		let machine = try prepareMachine(
			selectedModel: selectedModel,
			romProvider: romProvider,
			loadSnapshotPath: loadSnapshotPath
		)
		try applyQuickLoadIfRequested(machine: machine)

		var totalCycles = 0
		var latestFrame: FrameBuffer<UInt32>?
		var capturedAudio: [Int16] = []
		var capturedAudioSampleRate = selectedModel.audioSampleRate
		let initialTapeBlocks = machine.remainingTapeBlocks
		var autoLoadFallbackApplied = false
		var autoLoadSequencer = AutoLoadKeyboardSequencer()
		var loaderStartReached = false
		let shouldObserveFrameHashes = !expectedFrameHashes.isEmpty
		var latestVideoFrameHash: String?
		var observedFrameHashes: [Int: String] = [:]
		var lastExecutedHostFrame = 0
		let replayMovie = try loadInputMovieReplay()
		if let cycles {
			if trace {
				while totalCycles < cycles {
					let pcBefore = machine.cpu.pc
					let consumed = machine.stepInstruction()
					totalCycles += consumed
					let pcAfter = machine.cpu.pc
					print(String(format: "PC:%04X -> %04X  cycles:+%d  total:%d", pcBefore, pcAfter, consumed, totalCycles))
				}
			}
			else if dumpFrame != nil {
				var remaining = cycles
				while remaining > 0 {
					let budget = min(remaining, selectedModel.hostFrameCycleBudget60Hz)
					let result = try machine.step(cycleBudget: budget)
					totalCycles += result.cyclesExecuted
					remaining -= budget
					if shouldDumpArtifacts, let frame = machine.consumeFrameIfReady() {
						latestFrame = frame
					}
					if shouldDumpArtifacts, dumpAudio != nil, let audio = machine.consumeAudioIfReady() {
						capturedAudioSampleRate = audio.sampleRate
						capturedAudio.append(contentsOf: audio.samples)
					}
				}
			}
			else {
				let result = try machine.step(cycleBudget: cycles)
				totalCycles += result.cyclesExecuted
				if shouldDumpArtifacts, dumpAudio != nil, let audio = machine.consumeAudioIfReady() {
					capturedAudioSampleRate = audio.sampleRate
					capturedAudio.append(contentsOf: audio.samples)
				}
			}
		}
		else {
			let frameCount = frames ?? 1
			for frame in 1...frameCount {
				lastExecutedHostFrame = frame
				replayMovie.apply(frame: frame, to: machine)
				if autoLoadTape || autoLoadDisk {
					autoLoadSequencer.applyIfReady(frame: frame, machine: machine)
				}

				let result = try machine.stepHostFrame60Hz()
				totalCycles += result.cyclesExecuted
				if (shouldDumpArtifacts || shouldObserveFrameHashes), let produced = machine.consumeFrameIfReady() {
					if shouldDumpArtifacts {
						latestFrame = produced
					}
					if shouldObserveFrameHashes {
						latestVideoFrameHash = frameHashString(for: produced)
					}
				}
				if shouldDumpArtifacts, dumpAudio != nil, let audio = machine.consumeAudioIfReady() {
					capturedAudioSampleRate = audio.sampleRate
					capturedAudio.append(contentsOf: audio.samples)
				}
				if trace {
					print("frame \(frame): +\(result.cyclesExecuted) cycles (total \(totalCycles))")
				}
				if let expectedFrameHash = expectedFrameHashes[frame] {
					guard let actualFrameHash = latestVideoFrameHash else {
						throw ValidationError(
							"Frame hash check failed at frame \(frame): no video frame has been produced yet."
						)
					}
					observedFrameHashes[frame] = actualFrameHash
					guard actualFrameHash == expectedFrameHash else {
						throw ValidationError(
							"Frame hash mismatch at frame \(frame). expected=\(expectedFrameHash) actual=\(actualFrameHash)"
						)
					}
				}

				loaderStartReached = try applyAutoLoadQuickFallbackIfNeeded(
					machine: machine,
					currentFrame: frame,
					initialTapeBlocks: initialTapeBlocks,
					autoLoadFallbackApplied: &autoLoadFallbackApplied,
					autoLoadCompletionFrame: autoLoadSequencer.completionFrame
				)
				if loaderStartReached {
					print("Auto-load: reached inferred loader entry; frame run stopped early.")
					break
				}
			}
		}

		if shouldObserveFrameHashes {
			let missingFrames = expectedFrameHashes.keys.sorted().filter { observedFrameHashes[$0] == nil }
			if !missingFrames.isEmpty {
				let formatted = missingFrames.map(String.init).joined(separator: ",")
				throw ValidationError(
					"Missing frame hash checkpoints for frame(s): \(formatted). Last executed host frame: \(lastExecutedHostFrame)."
				)
			}
		}

		if shouldDumpArtifacts, let dumpFrame {
			if latestFrame == nil {
				latestFrame = machine.consumeFrameIfReady()
			}

			guard let frame = latestFrame else {
				throw ValidationError("No frame available to dump. Run with --frames or a larger --cycles budget.")
			}
			try writeFrame(frame, to: dumpFrame)
		}

		if shouldDumpArtifacts, let dumpAudio {
			if let audio = machine.consumeAudioIfReady() {
				capturedAudioSampleRate = audio.sampleRate
				capturedAudio.append(contentsOf: audio.samples)
			}

			guard !capturedAudio.isEmpty else {
				throw ValidationError("No audio samples available to dump.")
			}
			try writeAudioWav(samples: capturedAudio, sampleRate: capturedAudioSampleRate, to: dumpAudio)
		}

		if shouldDumpArtifacts, let saveTap {
			guard let tapeData = machine.makeTapeData(), !tapeData.isEmpty else {
				throw ValidationError("No tape data available to write.")
			}
			try tapeData.write(to: saveTap, options: .atomic)
		}

		if shouldDumpArtifacts, let saveDisk {
			guard let diskImage = machine.disk(inDrive: 0) else {
				throw ValidationError("No disk in drive A to write.")
			}
			try diskImage.encodedData.write(to: saveDisk, options: .atomic)
		}

		if shouldDumpArtifacts, let saveSnapshotPath {
			let snapshot = machine.makeSnapshot()
			try writeSnapshot(snapshot, to: saveSnapshotPath)
		}

		if shouldDumpArtifacts, playback != nil {
			print("Playback: \(machine.playedFrameCount) frames played\(machine.playbackError.map { ", stopped: \($0)" } ?? "")")
		}

		let hash = computeHash ? checkpointHashString(for: machine) : nil
		return RunSummary(
			totalCycles: totalCycles,
			programCounter: machine.cpu.pc,
			checkpointHash: hash,
			observedFrameHashes: observedFrameHashes
		)
	}

// Makes the machine, then loads the snapshot, inserts the tape and holds
// the keys the options give.
//
// - Parameters:
//   - selectedModel: The model to run.
//   - romProvider: Where the ROM comes from.
//   - loadSnapshotPath: A snapshot to start from, if any.
//
// - Returns: The machine, ready to run.
//
// - Throws: An error if the machine can't be made, or the snapshot or tape can't
// be loaded.
//
	private func prepareMachine(
		selectedModel: Model,
		romProvider: any ROMProvider,
		loadSnapshotPath: URL?
	) throws -> ZXSpectrum {
		let machine = try ZXSpectrum(
			model: selectedModel,
			romProvider: romProvider,
			tzxSelectChoicePolicy: tzxSelectChoicePolicy
		)
		machine.fastTapeTrapPolicy = try resolvedFastTapeTrapPolicy()
		machine.showsScreenSnow = !noSnow
		if let loadSnapshotPath {
			try loadSnapshot(from: loadSnapshotPath, into: machine)
		}
		if let tap {
			let tapeData = try Data(contentsOf: tap)
			try machine.insertTape(data: tapeData)
		}
		for (drive, url) in [disk, diskB].enumerated() {
			if let url {
				try machine.insertDisk(data: Data(contentsOf: url), drive: drive)
			}
		}
		for key in holdKey.compactMap({ ZXKey(argument: $0) }) {
			machine.keyDown(key)
		}
		machine.setJoystickState(parseJoystickState(joystick), on: parseJoystickType(joystickType) ?? .kempston)
		if let playback {
			let recording = try ZXInputRecording(data: Data(contentsOf: playback))
			if let recordedModel = recording.model, recordedModel != machine.model {
				throw ValidationError(
					"\(playback.lastPathComponent) was recorded on a \(recordedModel.displayName): pass --model \(recordedModel.displayName.lowercased())"
				)
			}
			try machine.play(recording)
		}
		return machine
	}

	private var tzxSelectChoicePolicy: ZXTapeImage.TZXSelectChoicePolicy {
		guard let tzxSelectIndex else {
			return .firstOption
		}
		return .optionIndex(tzxSelectIndex)
	}

// Writes a frame as a binary PPM image, which Preview and most image tools
// open.
//
// - Parameters:
//   - frame: The frame.
//   - url: Where to write it.
//
// - Throws: An error if the file can't be written.
//
	private func writeFrame(_ frame: FrameBuffer<UInt32>, to url: URL) throws {
		var data = Data()
		data.append("P6\n\(frame.width) \(frame.height)\n255\n".data(using: .ascii)!)

		for pixel in frame.pixels {
			let red = UInt8((pixel >> 16) & 0xFF)
			let green = UInt8((pixel >> 8) & 0xFF)
			let blue = UInt8(pixel & 0xFF)
			data.append(contentsOf: [red, green, blue])
		}

		try data.write(to: url, options: .atomic)
	}

// Writes samples as a 16-bit mono WAV file.
//
// - Parameters:
//   - samples: The samples.
//   - sampleRate: The samples per second.
//   - url: Where to write it.
//
// - Throws: An error if the file can't be written.
//
	private func writeAudioWav(samples: [Int16], sampleRate: Int, to url: URL) throws {
		let channelCount: UInt16 = 1
		let bitsPerSample: UInt16 = 16
		let blockAlign = UInt16((Int(channelCount) * Int(bitsPerSample)) / 8)
		let byteRate = UInt32(sampleRate) * UInt32(blockAlign)
		let pcmDataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
		let riffChunkSize = UInt32(36) + pcmDataSize

		var data = Data()
		data.reserveCapacity(Int(riffChunkSize) + 8)
		data.append("RIFF".data(using: .ascii)!)
		appendLittleEndian(riffChunkSize, to: &data)
		data.append("WAVE".data(using: .ascii)!)
		data.append("fmt ".data(using: .ascii)!)
		appendLittleEndian(UInt32(16), to: &data)
		appendLittleEndian(UInt16(1), to: &data)
		appendLittleEndian(channelCount, to: &data)
		appendLittleEndian(UInt32(sampleRate), to: &data)
		appendLittleEndian(byteRate, to: &data)
		appendLittleEndian(blockAlign, to: &data)
		appendLittleEndian(bitsPerSample, to: &data)
		data.append("data".data(using: .ascii)!)
		appendLittleEndian(pcmDataSize, to: &data)
		for sample in samples {
			appendLittleEndian(UInt16(bitPattern: sample), to: &data)
		}

		try data.write(to: url, options: .atomic)
	}

// Appends a little-endian 16-bit value.
//
// - Parameters:
//   - value: The value.
//   - data: The data to add to.
//
	private func appendLittleEndian(_ value: UInt16, to data: inout Data) {
		data.append(UInt8(truncatingIfNeeded: value))
		data.append(UInt8(truncatingIfNeeded: value >> 8))
	}

// Appends a little-endian 32-bit value.
//
// - Parameters:
//   - value: The value.
//   - data: The data to add to.
//
	private func appendLittleEndian(_ value: UInt32, to data: inout Data) {
		data.append(UInt8(truncatingIfNeeded: value))
		data.append(UInt8(truncatingIfNeeded: value >> 8))
		data.append(UInt8(truncatingIfNeeded: value >> 16))
		data.append(UInt8(truncatingIfNeeded: value >> 24))
	}

// Loads a snapshot into the machine: a `.sna`, `.z80` or `.szx` file from
// another emulator, or one of this emulator's own.
//
// - Parameters:
//   - url: The snapshot file.
//   - machine: The machine.
//
// - Throws: An error if the file can't be read, or is from another model.
//
	private func loadSnapshot(from url: URL, into machine: ZXSpectrum) throws {
		switch url.pathExtension.lowercased() {
			case "sna", "z80", "szx":
				let snapshotFile = try ZXSnapshotFile(data: Data(contentsOf: url))
				guard snapshotFile.model == machine.model else {
					throw ValidationError(
						"\(url.lastPathComponent) is a \(snapshotFile.model.displayName) snapshot: pass --model \(snapshotFile.model.displayName.lowercased())"
					)
				}
				try machine.load(snapshotFile)
			default:
				try machine.restore(snapshot: readSnapshot(from: url))
		}
	}

// Reads a snapshot saved as a property list.
//
// - Parameters:
//   - url: The file.
//
// - Returns: The snapshot.
//
// - Throws: An error if the file can't be read, or `ValidationError` if it can't be decoded.
//
	private func readSnapshot(from url: URL) throws -> ZXSpectrum.Snapshot {
		let data = try Data(contentsOf: url)
		let decoder = PropertyListDecoder()
		do {
			return try decoder.decode(ZXSpectrum.Snapshot.self, from: data)
		}
		catch {
			throw ValidationError("Failed to decode snapshot at \(url.path(percentEncoded: false)): \(error)")
		}
	}

// Writes a snapshot as a binary property list.
//
// - Parameters:
//   - snapshot: The snapshot.
//   - url: Where to write it.
//
// - Throws: `ValidationError` if it can't be encoded, or an error if the file
// can't be written.
//
	private func writeSnapshot(_ snapshot: ZXSpectrum.Snapshot, to url: URL) throws {
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary
		let data: Data
		do {
			data = try encoder.encode(snapshot)
		}
		catch {
			throw ValidationError("Failed to encode snapshot for \(url.path(percentEncoded: false)): \(error)")
		}
		try data.write(to: url, options: .atomic)
	}

// A hash of the machine's registers, memory and ports, to check runs end
// the same.
//
// - Parameters:
//   - machine: The machine.
//
// - Returns: The hash as hex.
//
	private func checkpointHashString(for machine: ZXSpectrum) -> String {
		var hasher = FNV1a64()

		func add(_ value: UInt8) {
			hasher.update(byte: value)
		}

		func add(_ value: UInt16) {
			hasher.update(byte: UInt8(truncatingIfNeeded: value))
			hasher.update(byte: UInt8(truncatingIfNeeded: value >> 8))
		}

		func add(_ value: UInt64) {
			for shift in stride(from: 0, through: 56, by: 8) {
				hasher.update(byte: UInt8(truncatingIfNeeded: value >> UInt64(shift)))
			}
		}

		for scalar in machine.model.displayName.unicodeScalars {
			add(UInt8(truncatingIfNeeded: scalar.value))
		}

		let cpu = machine.cpu
		add(cpu.pc)
		add(cpu.sp)
		add(cpu.af)
		add(cpu.bc)
		add(cpu.de)
		add(cpu.hl)
		add(cpu.ix)
		add(cpu.iy)
		add(cpu.i)
		add(cpu.r)
		add(cpu.f)

		add(cpu.interruptMode)
		add(cpu.iff1 ? UInt8(1) : UInt8(0))
		add(cpu.iff2 ? UInt8(1) : UInt8(0))
		add(cpu.isAfterEI ? UInt8(1) : UInt8(0))
		add(cpu.isHalted ? UInt8(1) : UInt8(0))
		add(cpu.interruptLine ? UInt8(1) : UInt8(0))
		add(machine.borderColor)
		add(UInt16(clamping: machine.remainingTapeBlocks))
		add(machine.totalCycles)

		for address in UInt16.min...UInt16.max {
			add(machine.memory.read(address))
		}

		return hasher.hexString
	}

// The tape trap policy the options ask for.
//
// - Returns: The policy.
//
// - Throws: `ValidationError` if `--fast-tape-traps` names no policy.
//
	private func resolvedFastTapeTrapPolicy() throws -> ZXFastTapeTrapPolicy {
		if disableFastTapeTraps {
			return .disabled
		}
		if let fastTapeTraps {
			return try parseFastTapeTrapPolicy(fastTapeTraps)
		}
		// Default CLI behavior prefers fidelity on mixed tapes while still
		// allowing fast traps on fully ROM-compatible tape images.
		//
		return .automatic
	}

// Parses a tape trap policy's name.
//
// - Parameters:
//   - argument: The name: automatic, enabled or disabled.
//
// - Returns: The policy.
//
// - Throws: `ValidationError` if the name isn't one.
//
	private func parseFastTapeTrapPolicy(_ argument: String) throws -> ZXFastTapeTrapPolicy {
		switch argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "auto", "automatic":
				return .automatic
			case "enabled", "on", "true":
				return .enabled
			case "disabled", "off", "false":
				return .disabled
			default:
				throw ValidationError(
					"Unknown --fast-tape-traps value '\(argument)'. Use automatic, enabled, or disabled."
				)
		}
	}

// Parses the expected frame hashes, by frame.
//
// - Returns: The hashes, by frame.
//
// - Throws: `ValidationError` if one is malformed.
//
	private func parseExpectedFrameHashMap() throws -> [Int: String] {
		var parsed: [Int: String] = [:]
		for token in expectFrameHash {
			guard let separator = token.firstIndex(of: ":") else {
				throw ValidationError(
					"Invalid --expect-frame-hash value '\(token)'. Use <frame>:<hash>."
				)
			}
			let frameRaw = String(token[..<separator])
			let hashRaw = String(token[token.index(after: separator)...])
				.trimmingCharacters(in: .whitespacesAndNewlines)
				.uppercased()

			guard let frame = Int(frameRaw), frame > 0 else {
				throw ValidationError(
					"Invalid frame in --expect-frame-hash '\(token)'. Frame must be a positive integer."
				)
			}
			guard !hashRaw.isEmpty else {
				throw ValidationError(
					"Invalid hash in --expect-frame-hash '\(token)'. Hash must be non-empty."
				)
			}
			let validHex = hashRaw.unicodeScalars.allSatisfy {
				CharacterSet(charactersIn: "0123456789ABCDEF").contains($0)
			}
			guard validHex else {
				throw ValidationError(
					"Invalid hash in --expect-frame-hash '\(token)'. Hash must be hexadecimal."
				)
			}
			guard parsed[frame] == nil else {
				throw ValidationError(
					"Duplicate --expect-frame-hash frame \(frame)."
				)
			}
			parsed[frame] = hashRaw
		}
		return parsed
	}

// Frame hashes as `<frame>:<hash>` pairs, in frame order, for messages.
//
// - Parameters:
//   - observations: The hashes, by frame.
//
// - Returns: The text, or `<none>`.
//
	private func formatFrameHashObservations(_ observations: [Int: String]) -> String {
		guard !observations.isEmpty else {
			return "<none>"
		}
		return observations
			.sorted { $0.key < $1.key }
			.map { "\($0.key):\($0.value)" }
			.joined(separator: ",")
	}

// A hash of a frame's size and pixels.
//
// - Parameters:
//   - frame: The frame.
//
// - Returns: The hash as hex.
//
	private func frameHashString(for frame: FrameBuffer<UInt32>) -> String {
		var hasher = FNV1a64()
		hasher.update(byte: UInt8(truncatingIfNeeded: frame.width))
		hasher.update(byte: UInt8(truncatingIfNeeded: frame.width >> 8))
		hasher.update(byte: UInt8(truncatingIfNeeded: frame.height))
		hasher.update(byte: UInt8(truncatingIfNeeded: frame.height >> 8))
		for pixel in frame.pixels {
			hasher.update(byte: UInt8(truncatingIfNeeded: pixel))
			hasher.update(byte: UInt8(truncatingIfNeeded: pixel >> 8))
			hasher.update(byte: UInt8(truncatingIfNeeded: pixel >> 16))
			hasher.update(byte: UInt8(truncatingIfNeeded: pixel >> 24))
		}
		return hasher.hexString
	}

// Reads the input movie the options give, or an empty one.
//
// - Returns: The replay.
//
// - Throws: An error if the file can't be read, or ValidationError` if it is malformed.
//
	private func loadInputMovieReplay() throws -> InputMovieReplay {
		guard let inputMovie else {
			return .empty
		}

		let data = try Data(contentsOf: inputMovie)
		let decoder = JSONDecoder()
		let movie: InputMovieFile
		do {
			movie = try decoder.decode(InputMovieFile.self, from: data)
		}
		catch {
			throw ValidationError("Failed to decode input movie at \(inputMovie.path(percentEncoded: false)): \(error)")
		}

		return try buildInputMovieReplay(movie, sourcePath: inputMovie.path(percentEncoded: false))
	}

// Checks a movie's events and groups them by frame.
//
// - Parameters:
//   - movie: The movie.
//   - sourcePath: The movie's path, for errors.
//
// - Returns: The replay.
//
// - Throws: `ValidationError` if an event is invalid.
//
	private func buildInputMovieReplay(_ movie: InputMovieFile, sourcePath: String) throws -> InputMovieReplay {
		var eventsByFrame: [Int: [ZXInputEvent]] = [:]

		for (index, event) in movie.events.enumerated() {
			guard event.frame > 0 else {
				throw ValidationError(
					"Input movie event \(index) in \(sourcePath) has invalid frame \(event.frame). Frames are 1-based."
				)
			}
			let mappedEvents = try mapInputMovieEvent(event, index: index, sourcePath: sourcePath)
			eventsByFrame[event.frame, default: []].append(contentsOf: mappedEvents)
		}

		return InputMovieReplay(eventsByFrame: eventsByFrame)
	}

// Turns a movie event into the machine's input events.
//
// - Parameters:
//   - event: The event.
//   - index: The event's position in the movie, for errors.
//   - sourcePath: The movie's path, for errors.
//
// - Returns: The input events.
//
// - Throws: `ValidationError` if the event is invalid.
//
	private func mapInputMovieEvent(
		_ event: InputMovieFile.Event,
		index: Int,
		sourcePath: String
	) throws -> [ZXInputEvent] {
		let action = event.action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

		switch action {
			case "keydown":
				return [.keyDown(try inputMovieKey(from: event.key, index: index, sourcePath: sourcePath))]

			case "keyup":
				return [.keyUp(try inputMovieKey(from: event.key, index: index, sourcePath: sourcePath))]

			case "keysdown":
				return try inputMovieKeys(from: event.keys, index: index, sourcePath: sourcePath).map { .keyDown($0) }

			case "keysup":
				return try inputMovieKeys(from: event.keys, index: index, sourcePath: sourcePath).map { .keyUp($0) }

			case "clearkeys", "clearallkeys":
				return [.clearAllKeys]

			case "setjoystick", "setkempston":
				let rawJoystickTokens = event.joystick ?? []
				let state = try parseInputMovieJoystick(rawJoystickTokens, index: index, sourcePath: sourcePath)
				guard let type = event.joystickType.map(parseJoystickType) ?? .kempston else {
					throw ValidationError(
						"Input movie event \(index) in \(sourcePath) has unknown joystick type '\(event.joystickType ?? "")'. Use kempston, sinclair1, sinclair2, or cursor."
					)
				}
				return [.setJoystick(type, state)]

			default:
				throw ValidationError(
					"Input movie event \(index) in \(sourcePath) has unsupported action '\(event.action)'."
				)
		}
	}

// Parses a movie event's key.
//
// - Parameters:
//   - rawValue: The key's name.
//   - index: The event's position in the movie, for errors.
//   - sourcePath: The movie's path, for errors.
//
// - Returns: The key.
//
// - Throws: `ValidationError` if it is missing or unknown.
//
	private func inputMovieKey(from rawValue: String?, index: Int, sourcePath: String) throws -> ZXKey {
		guard let rawValue else {
			throw ValidationError(
				"Input movie event \(index) in \(sourcePath) is missing required 'key' value."
			)
		}
		guard let key = ZXKey(argument: rawValue) else {
			throw ValidationError(
				"Input movie event \(index) in \(sourcePath) has unknown key '\(rawValue)'."
			)
		}
		return key
	}

// Parses a movie event's chord of keys.
//
// - Parameters:
//   - rawValues: The keys' names.
//   - index: The event's position in the movie, for errors.
//   - sourcePath: The movie's path, for errors.
//
// - Returns: The keys.
//
// - Throws: `ValidationError` if there are none, or one is unknown.
//
	private func inputMovieKeys(from rawValues: [String]?, index: Int, sourcePath: String) throws -> [ZXKey] {
		guard let rawValues, !rawValues.isEmpty else {
			throw ValidationError(
				"Input movie event \(index) in \(sourcePath) is missing required non-empty 'keys' array."
			)
		}
		var keys: [ZXKey] = []
		keys.reserveCapacity(rawValues.count)
		for rawValue in rawValues {
			guard let key = ZXKey(argument: rawValue) else {
				throw ValidationError(
					"Input movie event \(index) in \(sourcePath) has unknown key '\(rawValue)'."
				)
			}
			keys.append(key)
		}
		return keys
	}

// Parses a movie event's joystick state.
//
// - Parameters:
//   - rawTokens: The names.
//   - index: The event's position in the movie, for errors.
//   - sourcePath: The movie's path, for errors.
//
// - Returns: The joystick state.
//
// - Throws: `ValidationError` if a name is unknown.
//
	private func parseInputMovieJoystick(
		_ rawTokens: [String],
		index: Int,
		sourcePath: String
	) throws -> ZXJoystickState {
		var state = ZXJoystickState()
		for token in rawTokens {
			guard let bit = parseJoystickToken(token) else {
				throw ValidationError(
					"Input movie event \(index) in \(sourcePath) has unknown joystick token '\(token)'. Use up/down/left/right/fire."
				)
			}
			state.insert(bit)
		}
		return state
	}

// Parses joystick names, ignoring any it doesn't know.
//
// - Parameters:
//   - tokens: The names.
//
// - Returns: The joystick state.
//
	private func parseJoystickState(_ tokens: [String]) -> ZXJoystickState {
		tokens.reduce(into: ZXJoystickState()) { state, token in
			if let bit = parseJoystickToken(token) {
				state.insert(bit)
			}
		}
	}

// Parses a joystick's name: kempston, sinclair1, sinclair2 or cursor.
//
// - Parameters:
//   - name: The name.
//
// - Returns: The joystick, or `nil`.
//
	private func parseJoystickType(_ name: String) -> ZXJoystick? {
		switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "kempston":
				return .kempston
			case "sinclair1", "sinclair":
				return .sinclair1
			case "sinclair2":
				return .sinclair2
			case "cursor":
				return .cursor
			default:
				return nil
		}
	}

// Parses one joystick name: up, down, left, right or fire.
//
// - Parameters:
//   - token: The name.
//
// - Returns: The direction or fire, or `nil`.
//
	private func parseJoystickToken(_ token: String) -> ZXJoystickState? {
		switch token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "up":
				return .up
			case "down":
				return .down
			case "left":
				return .left
			case "right":
				return .right
			case "fire":
				return .fire
			default:
				return nil
		}
	}

// Runs one host frame of an interactive session, typing the auto-load
// command and falling back to a quick-load if it is asked for.
//
// - Parameters:
//   - machine: The machine.
//   - frameCounter: The host frame count, advanced by one.
//   - initialTapeBlocks: The blocks the tape started with.
//   - autoLoadFallbackApplied: Whether the quick-load fallback has run.
//   - autoLoadSequencer: Types the auto-load command.
//   - loaderStartReached: Set once the fallback jumps to the loader.
//
// - Returns: What the step did.
//
// - Throws: An error if the machine or the fallback fails.
//
	private func stepInteractiveHostFrame(
		_ machine: ZXSpectrum,
		frameCounter: inout Int,
		initialTapeBlocks: Int,
		autoLoadFallbackApplied: inout Bool,
		autoLoadSequencer: inout AutoLoadKeyboardSequencer,
		loaderStartReached: inout Bool
	) throws -> MachineStepResult {
		frameCounter += 1
		if autoLoadTape || autoLoadDisk {
			autoLoadSequencer.applyIfReady(frame: frameCounter, machine: machine)
		}
		let result = try machine.stepHostFrame60Hz()
		loaderStartReached = try applyAutoLoadQuickFallbackIfNeeded(
			machine: machine,
			currentFrame: frameCounter,
			initialTapeBlocks: initialTapeBlocks,
			autoLoadFallbackApplied: &autoLoadFallbackApplied,
			autoLoadCompletionFrame: autoLoadSequencer.completionFrame
		)
		return result
	}

// Parses a whole number above 0, naming `label` if it isn't one.
//
// - Parameters:
//   - token: The text.
//   - label: What the number is, for errors.
//
// - Returns: The number.
//
// - Throws: `ValidationError` if it isn't a whole number above 0.
//
	private func parsePositiveInt(_ token: String, label: String) throws -> Int {
		guard let value = Int(token), value > 0 else {
			throw ValidationError("\(label) must be a positive integer.")
		}
		return value
	}

// The same, with a default for a missing number.
//
// - Parameters:
//   - optionalToken: The text, if any.
//   - defaultValue: The number to use without it.
//   - label: What the number is, for errors.
//
// - Returns: The number.
//
// - Throws: `ValidationError` if it isn't a whole number above 0.
//
	private func parsePositiveInt(optionalToken: String?, defaultValue: Int, label: String) throws -> Int {
		guard let token = optionalToken else {
			return defaultValue
		}
		return try parsePositiveInt(token, label: label)
	}

// Prints the CPU's registers and interrupt state.
//
// - Parameters:
//   - machine: The machine.
//
	private func printStatus(machine: ZXSpectrum) {
		let r = machine.cpu
		let iMode = r.interruptMode
		let iff1 = r.iff1 ? "1" : "0"
		let iff2 = r.iff2 ? "1" : "0"
		let halted = r.isHalted ? "yes" : "no"
		print(
			String(
				format: "PC:%04X SP:%04X AF:%04X BC:%04X DE:%04X HL:%04X IX:%04X IY:%04X",
				r.pc, r.sp, r.af, r.bc, r.de, r.hl, r.ix, r.iy
			)
		)
		print("cycles:\(machine.totalCycles)  border:\(machine.borderColor)  tapeBlocks:\(machine.remainingTapeBlocks)  tapePlaying:\(machine.isTapePlaying)")
		print("IM:\(iMode) IFF1:\(iff1) IFF2:\(iff2) halted:\(halted)")
		let tape = machine.tapeDiagnostics
		print(
			String(
				format: "tapeDiag: loadHits:%llu loadConsumed:%llu loadOK:%llu saveHits:%llu lastPC:%@ lastBytes:%u",
				tape.fastLoadTrapHits,
				tape.fastLoadTrapConsumedBlocks,
				tape.fastLoadTrapSuccessfulBlocks,
				tape.fastSaveTrapHits,
				tape.lastTrapProgramCounter.map { String(format: "%04X", $0) } ?? "----",
				tape.lastTransferredBytes
			)
		)
	}

// Splits a prompt command into words. Quotes group words, and a backslash
// escapes the next character.
//
// - Parameters:
//   - line: The command.
//
// - Returns: The words.
//
	private func tokenizeCommand(_ line: String) -> [String] {
		var tokens: [String] = []
		var current = ""
		var inQuotes = false
		var escaping = false

		for character in line {
			if escaping {
				current.append(character)
				escaping = false
				continue
			}

			if character == "\\" {
				escaping = true
				continue
			}

			if character == "\"" {
				inQuotes.toggle()
				continue
			}

			if character.isWhitespace && !inQuotes {
				if !current.isEmpty {
					tokens.append(current)
					current.removeAll(keepingCapacity: true)
				}
				continue
			}

			current.append(character)
		}

		if !current.isEmpty {
			tokens.append(current)
		}

		return tokens
	}

	private var interactiveHelp: String {
		"""
		Commands:
		  help                              Show this help
		  status                            Show machine status
		  peek <address> [count]            Read memory bytes
		  inport <address>                  Read an IO port byte
		  stepf [count]                     Step host 60Hz frames (default 1)
		  stepc <cycles>                    Step an explicit cycle budget
		  setpc <address>                   Set CPU PC (hex 0xNNNN or decimal)
		  quickload                         Quick-load all parsed tape blocks into memory
		  keydown <key>                     Queue key press
		  keyup <key>                       Queue key release
		  keytap <key> [frames]             Hold key for N host frames then release
		  clearkeys                         Queue release of all keys
		  joystick [kempston|sinclair1|sinclair2|cursor] none|<up down left right fire ...>
		                                    Set a joystick's state (Kempston if no type)
		  saveframe <path>                  Save latest frame as PPM
		  loaddisk <path> [a|b]             Insert .dsk image into a +3 drive
		  loadtap <path>                    Insert TAP/TZX image
		  savetap <path>                    Save tape deck TAP image
		  loadsnapshot <path>               Restore machine snapshot
		  savesnapshot <path>               Save machine snapshot
		  hash                              Print checkpoint hash
		  quit                              Exit interactive mode
		"""
	}

// A standard tape header block's fields.
//
	private struct TAPHeader {
/// 0 for a program, 1 and 2 for arrays, 3 for code.
///
		let type: UInt8

/// The length of the data block that follows.
///
		let dataLength: UInt16

/// A program's autostart line, or code's start address.
///
		let parameter1: UInt16

/// A program's length without its variables.
///
		let parameter2: UInt16
	}

// What a quick-load put in memory.
//
	private struct QuickLoadReport {
/// The data blocks loaded.
///
		let loadedDataBlocks: Int

/// The code blocks among them.
///
		let loadedCodeBlocks: Int

/// The BASIC programs among them.
///
		let loadedProgramBlocks: Int

/// The last program's autostart line, if it has one.
///
		let lastAutostartLine: UInt16?

/// Where each code block loaded.
///
		let loadedCodeStartAddresses: [UInt16]
	}

// The addresses of the system variables a quick-load sets.
//
	private enum SpectrumSystemVariable {
/// VARS: where the BASIC variables start.
///
		static let vars: UInt16 = 0x5C4B

/// PROG: where the BASIC program starts.
///
		static let prog: UInt16 = 0x5C53

/// E_LINE: where the edit line starts.
///
		static let eLine: UInt16 = 0x5C59

/// WORKSP: where workspace starts.
///
		static let worksp: UInt16 = 0x5C61

/// STKBOT: the bottom of the calculator stack.
///
		static let stkbot: UInt16 = 0x5C63

/// STKEND: the end of the calculator stack.
///
		static let stkend: UInt16 = 0x5C65

/// NEWPPC: the line to jump to.
///
		static let newppc: UInt16 = 0x5C42

/// NSPPC: the statement in that line to jump to.
///
		static let nsppc: UInt16 = 0x5C44

/// PPC: the line running.
///
		static let ppc: UInt16 = 0x5C45
	}

// Quick-loads the tape and jumps, if the options ask for it.
//
// - Parameters:
//   - machine: The machine.
//
// - Throws: `ValidationError` if there is no tape, or the jump address is invalid.
//
	private func applyQuickLoadIfRequested(machine: ZXSpectrum) throws {
		guard quickLoadTape else {
			return
		}

		let report = try quickLoadTapeIntoMachine(machine)
		print(
			"Quick-load: loaded \(report.loadedDataBlocks) data block(s), " +
			"\(report.loadedCodeBlocks) code block(s), \(report.loadedProgramBlocks) program block(s)."
		)
		if let line = report.lastAutostartLine {
			print("Quick-load: last autostart line \(line).")
		}
		_ = try applyQuickLoadStartAddressIfRequested(report: report, machine: machine, contextLabel: "Quick-load")
	}

// Jumps after a quick-load, to the address the options give or the
// inferred loader. Returns whether it jumped.
//
// - Parameters:
//   - report: What the quick-load put in memory.
//   - machine: The machine.
//   - contextLabel: What to call this in messages.
//   - forceInferredLoaderStartWhenNoExplicitJump: Whether to jump to the inferred loader even if
//   `--quick-load-start-loader` isn't given.
//
// - Returns: Whether it jumped.
//
// - Throws: `ValidationError` if `--quick-load-jump` isn't an address.
//
	private func applyQuickLoadStartAddressIfRequested(
		report: QuickLoadReport,
		machine: ZXSpectrum,
		contextLabel: String,
		forceInferredLoaderStartWhenNoExplicitJump: Bool = false
	) throws -> Bool {
		if let quickLoadJump {
			let address = try parseAddress(quickLoadJump, label: "--quick-load-jump")
			setProgramCounter(address, machine: machine)
			print(String(format: "\(contextLabel): set PC to %04X (--quick-load-jump).", address))
			return true
		}

		guard quickLoadStartLoader || forceInferredLoaderStartWhenNoExplicitJump else {
			return false
		}

		guard let inferred = inferLoaderEntryAddress(from: report) else {
			print("\(contextLabel): no code block start address available for loader entry.")
			return false
		}

		setProgramCounter(inferred, machine: machine)
		print(String(format: "\(contextLabel): set PC to inferred loader entry %04X.", inferred))
		return true
	}

// Guesses where a tape's loader starts: its lowest code block in RAM
// below `C000`, or else its lowest code block.
//
// - Parameters:
//   - report: What the quick-load put in memory.
//
// - Returns: The address, or `nil` if no code was loaded.
//
	private func inferLoaderEntryAddress(from report: QuickLoadReport) -> UInt16? {
		let ramStarts = report.loadedCodeStartAddresses.filter { $0 >= 0x4000 && $0 < 0xC000 }
		if let lowestRAM = ramStarts.sorted().first {
			return lowestRAM
		}
		return report.loadedCodeStartAddresses.sorted().first
	}

// Puts each header's data block where it would load, and sets the system
// variables for a BASIC program, without running the loader.
//
// - Parameters:
//   - machine: The machine.
//
// - Returns: What it put in memory.
//
// - Throws: `ValidationError` if there is no tape.
//
	private func quickLoadTapeIntoMachine(_ machine: ZXSpectrum) throws -> QuickLoadReport {
		guard let tape = machine.makeTapeImage() else {
			throw ValidationError("No tape image is inserted for quick-load.")
		}

		var index = 0
		var loadedDataBlocks = 0
		var loadedCodeBlocks = 0
		var loadedProgramBlocks = 0
		var lastAutostartLine: UInt16?
		var codeStarts: [UInt16] = []

		while index < tape.blocks.count {
			let headerBlock = tape.blocks[index]
			index += 1
			guard headerBlock.supportsFastLoadTrap else {
				continue
			}

			guard let header = parseTapeHeader(headerBlock) else {
				continue
			}
			guard index < tape.blocks.count else {
				break
			}
			let dataBlock = tape.blocks[index]
			guard dataBlock.supportsFastLoadTrap && dataBlock.flag == 0xFF else {
				continue
			}
			index += 1

			let byteCount = min(Int(header.dataLength), dataBlock.payload.count)
			let payload = dataBlock.payload.prefix(byteCount)
			guard !payload.isEmpty else {
				continue
			}

			switch header.type {
				case 0:
					let startAddress = sanitizeProgramStartAddress(readUInt16(from: machine, at: SpectrumSystemVariable.prog))
					write(bytes: payload, to: startAddress, machine: machine)
					let varsOffset = min(Int(header.parameter2), payload.count)
					let varsAddress = startAddress &+ UInt16(clamping: varsOffset)
					let endAddress = startAddress &+ UInt16(clamping: payload.count)
					writeUInt16(startAddress, to: SpectrumSystemVariable.prog, machine: machine)
					writeUInt16(varsAddress, to: SpectrumSystemVariable.vars, machine: machine)
					writeUInt16(endAddress, to: SpectrumSystemVariable.eLine, machine: machine)
					writeUInt16(endAddress, to: SpectrumSystemVariable.worksp, machine: machine)
					writeUInt16(endAddress, to: SpectrumSystemVariable.stkbot, machine: machine)
					writeUInt16(endAddress, to: SpectrumSystemVariable.stkend, machine: machine)
					if header.parameter1 < 0x8000 {
						lastAutostartLine = header.parameter1
					}
					loadedProgramBlocks += 1

				case 3:
					write(bytes: payload, to: header.parameter1, machine: machine)
					codeStarts.append(header.parameter1)
					loadedCodeBlocks += 1

				default:
					// Array blocks are currently loaded as raw data at PROG.
					//
					let startAddress = sanitizeProgramStartAddress(readUInt16(from: machine, at: SpectrumSystemVariable.prog))
					write(bytes: payload, to: startAddress, machine: machine)
			}

			loadedDataBlocks += 1
		}

		if let line = lastAutostartLine {
			// Encourage BASIC to continue at the program's autostart line.
			//
			writeUInt16(line, to: SpectrumSystemVariable.newppc, machine: machine)
			machine.memory.write(SpectrumSystemVariable.nsppc, 0x00)
			writeUInt16(line, to: SpectrumSystemVariable.ppc, machine: machine)
		}

		return QuickLoadReport(
			loadedDataBlocks: loadedDataBlocks,
			loadedCodeBlocks: loadedCodeBlocks,
			loadedProgramBlocks: loadedProgramBlocks,
			lastAutostartLine: lastAutostartLine,
			loadedCodeStartAddresses: codeStarts
		)
	}

// Reads a standard header block, or `nil` if the block isn't one.
//
// - Parameters:
//   - block: The block.
//
// - Returns: The header, or `nil`.
//
	private func parseTapeHeader(_ block: ZXTapeBlock) -> TAPHeader? {
		guard block.flag == 0x00 else {
			return nil
		}
		guard block.payload.count == 17 else {
			return nil
		}

		let bytes = [UInt8](block.payload)
		let type = bytes[0]
		let dataLength = UInt16(bytes[11]) | (UInt16(bytes[12]) << 8)
		let parameter1 = UInt16(bytes[13]) | (UInt16(bytes[14]) << 8)
		let parameter2 = UInt16(bytes[15]) | (UInt16(bytes[16]) << 8)
		return TAPHeader(type: type, dataLength: dataLength, parameter1: parameter1, parameter2: parameter2)
	}

// A BASIC program's start, or the usual `5CCB` if it is implausible.
//
// - Parameters:
//   - value: The start from the header.
//
// - Returns: The start to use.
//
	private func sanitizeProgramStartAddress(_ value: UInt16) -> UInt16 {
		if value < 0x5C00 || value > 0xFF00 {
			return 0x5CCB
		}
		return value
	}

// Writes bytes into memory, wrapping at the top.
//
// - Parameters:
//   - bytes: The bytes.
//   - startAddress: Where the first goes.
//   - machine: The machine.
//
	private func write(bytes: ArraySlice<UInt8>, to startAddress: UInt16, machine: ZXSpectrum) {
		var address = startAddress
		for byte in bytes {
			machine.memory.write(address, byte)
			address &+= 1
		}
	}

// Reads a little-endian word from memory.
//
// - Parameters:
//   - machine: The machine.
//   - address: The address of the low byte.
//
// - Returns: The word.
//
	private func readUInt16(from machine: ZXSpectrum, at address: UInt16) -> UInt16 {
		let low = UInt16(machine.memory.read(address))
		let high = UInt16(machine.memory.read(address &+ 1))
		return low | (high << 8)
	}

// Writes a little-endian word to memory.
//
// - Parameters:
//   - value: The word.
//   - address: The address of the low byte.
//   - machine: The machine.
//
	private func writeUInt16(_ value: UInt16, to address: UInt16, machine: ZXSpectrum) {
		machine.memory.write(address, UInt8(truncatingIfNeeded: value))
		machine.memory.write(address &+ 1, UInt8(truncatingIfNeeded: value >> 8))
	}

// Parses an address in hex (`0x`) or decimal, naming `label` if it isn't
// one.
//
// - Parameters:
//   - token: The text.
//   - label: What the address is, for errors.
//
// - Returns: The address.
//
// - Throws: `ValidationError` if it isn't a 16-bit address.
//
	private func parseAddress(_ token: String, label: String) throws -> UInt16 {
		let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
			let hex = String(trimmed.dropFirst(2))
			guard let value = UInt16(hex, radix: 16) else {
				throw ValidationError("\(label) must be a valid 16-bit address.")
			}
			return value
		}

		guard let decimal = Int(trimmed), decimal >= 0, decimal <= 0xFFFF else {
			throw ValidationError("\(label) must be a valid 16-bit address.")
		}
		return UInt16(decimal)
	}

// Jumps the CPU to an address.
//
// - Parameters:
//   - address: The address.
//   - machine: The machine.
//
	private func setProgramCounter(_ address: UInt16, machine: ZXSpectrum) {
		machine.cpu.pc = address
	}

// Quick-loads the tape if the auto-loaded `LOAD ""` hasn't taken a block
// after a while, which a loader the emulator can't play causes. Returns
// whether it jumped to the loader.
//
// - Parameters:
//   - machine: The machine.
//   - currentFrame: The host frame.
//   - initialTapeBlocks: The blocks the tape started with.
//   - autoLoadFallbackApplied: Whether the fallback has been considered, set once it is.
//   - autoLoadCompletionFrame: The frame the command finished typing, if it has.
//
// - Returns: Whether it jumped to the loader.
//
// - Throws: `ValidationError` if the quick-load fails.
//
	private func applyAutoLoadQuickFallbackIfNeeded(
		machine: ZXSpectrum,
		currentFrame: Int,
		initialTapeBlocks: Int,
		autoLoadFallbackApplied: inout Bool,
		autoLoadCompletionFrame: Int?
	) throws -> Bool {
		guard autoLoadTape else {
			return false
		}
		guard !quickLoadTape else {
			return false
		}
		guard !autoLoadFallbackApplied else {
			return false
		}
		guard let autoLoadCompletionFrame else {
			return false
		}
		guard initialTapeBlocks > 0 else {
			autoLoadFallbackApplied = true
			return false
		}
		guard currentFrame >= autoLoadCompletionFrame + Self.autoLoadFallbackFramesAfterCommand else {
			return false
		}

		autoLoadFallbackApplied = true
		guard machine.remainingTapeBlocks == initialTapeBlocks else {
			return false
		}

		let report = try quickLoadTapeIntoMachine(machine)
		let loaderStartReached = try applyQuickLoadStartAddressIfRequested(
			report: report,
			machine: machine,
			contextLabel: "Auto-load fallback",
			forceInferredLoaderStartWhenNoExplicitJump: true
		)
		machine.ejectTape()
		machine.clearAllKeys()
		print(
			"Auto-load fallback: quick-loaded \(report.loadedDataBlocks) data block(s), " +
			"\(report.loadedCodeBlocks) code block(s), \(report.loadedProgramBlocks) program block(s)."
		)
		return loaderStartReached
	}

// Types `LOAD ""` and ENTER once BASIC is ready, holding each key long
// enough for the ROM to see it.
//
	private struct AutoLoadKeyboardSequencer {
// A key, or keys, being held.
//
		private enum PendingTap {
/// One key.
///
			case key(ZXKey)

/// Keys held together, such as SYMBOL SHIFT and P for a quote.
///
			case chord([ZXKey])
		}

// What to type next.
//
		private enum Stage {
/// LOAD: the J key.
///
			case loadToken

/// A space.
///
			case space

/// The opening quote.
///
			case firstQuote

/// The closing quote.
///
			case secondQuote

/// ENTER.
///
			case submit
		}

// The frame by which the 128K's start-up menu is on screen.
//
		private static let menuReadyFrame = 150
		private static let keyTapHoldFrames = 12
		private static let keyTapReleaseFrames = 24
		private static let chordTapHoldFrames = 24
		private static let chordTapReleaseFrames = 48
		private static let submitHoldFrames = 24

		private var startFrame: Int?

/// The frame ENTER was released on, once the command is typed.
///
		private(set) var completionFrame: Int?
		private var nextActionFrame: Int = 0
		private var pendingTap: PendingTap?
		private var releaseFrame: Int?
		private var currentStage: Stage = .loadToken

/// Presses or releases the next key, if it is time to.
///
/// - Parameters:
///   - frame: The host frame.
///   - machine: The machine.
///
		mutating func applyIfReady(frame: Int, machine: ZXSpectrum) {
			guard completionFrame == nil else {
				return
			}

			if startFrame == nil {
				let readiness = machine.startupKeyboardInputReadiness
				guard readiness.isReady else {
					return
				}
				// The 128K and later look ready well before their start-up
				// menu is up, and a key pressed before then is lost.
				//
				if machine.model.paging != .none && frame < Self.menuReadyFrame {
					return
				}
				startFrame = frame
				print(String(format: "Auto-load: keyboard ready at frame %d (PC:%04X).", frame, readiness.programCounter))
			}

			guard startFrame != nil else {
				return
			}

			if let releaseFrame {
				guard frame >= releaseFrame else {
					return
				}
				let releaseDelayFrames: Int
				switch pendingTap {
					case .chord:
						releaseDelayFrames = Self.chordTapReleaseFrames
					default:
						releaseDelayFrames = Self.keyTapReleaseFrames
				}
				let releasedTap = pendingTap
				releasePendingTap(on: machine)
				self.releaseFrame = nil
				if currentStage == .submit, case .key(.enter)? = releasedTap {
					completionFrame = frame
					if machine.model.paging != .none {
						print("Auto-load: picked the loader from the start-up menu.")
					}
					else {
						print("Auto-load: entered LOAD \"\" and ENTER.")
					}
					return
				}
				nextActionFrame = frame + releaseDelayFrames
				return
			}

			guard frame >= nextActionFrame else {
				return
			}

			let linePrefix = currentEditLinePrefix(machine)

			// The 128K and later boot to a start-up menu with the loader
			// picked, so ENTER alone loads the tape.
			//
			if machine.model.paging != .none {
				currentStage = .submit
			}

			switch currentStage {
				case .loadToken:
					if linePrefix.starts(with: [0x80, 0xEF]) {
						currentStage = .space
						return
					}
					startTap(.key(.j), on: machine, at: frame, holdFrames: Self.keyTapHoldFrames)
				case .space:
					if linePrefix.starts(with: [0x80, 0xEF, 0x20]) {
						currentStage = .firstQuote
						return
					}
					startTap(.key(.space), on: machine, at: frame, holdFrames: Self.keyTapHoldFrames)
				case .firstQuote:
					if linePrefix.starts(with: [0x80, 0xEF, 0x20, 0x22]) {
						currentStage = .secondQuote
						return
					}
					startTap(.chord([.symbolShift, .p]), on: machine, at: frame, holdFrames: Self.chordTapHoldFrames)
				case .secondQuote:
					if linePrefix.starts(with: [0x80, 0xEF, 0x20, 0x22, 0x22]) {
						currentStage = .submit
						return
					}
					startTap(.chord([.symbolShift, .p]), on: machine, at: frame, holdFrames: Self.chordTapHoldFrames)
				case .submit:
					startTap(.key(.enter), on: machine, at: frame, holdFrames: Self.submitHoldFrames)
			}
		}

// The start of the edit line, to see what has been typed.
//
// - Parameters:
//   - machine: The machine.
//
// - Returns: The first 8 bytes.
//
		private func currentEditLinePrefix(_ machine: ZXSpectrum) -> [UInt8] {
			let base: UInt16 = 0x5CCB
			return (0..<8).map { machine.memory.read(base &+ UInt16($0)) }
		}

// Presses a key or chord, to be released after `holdFrames`.
//
// - Parameters:
//   - tap: The key or chord.
//   - machine: The machine.
//   - frame: The host frame.
//   - holdFrames: How long to hold it.
//
		private mutating func startTap(_ tap: PendingTap, on machine: ZXSpectrum, at frame: Int, holdFrames: Int) {
			machine.clearAllKeys()
			switch tap {
				case .key(let key):
					machine.keyDown(key)
				case .chord(let keys):
					for key in keys {
						machine.keyDown(key)
					}
			}
			pendingTap = tap
			releaseFrame = frame + holdFrames
		}

// Releases the key or chord being held.
//
// - Parameters:
//   - machine: The machine.
//
		private mutating func releasePendingTap(on machine: ZXSpectrum) {
			guard let pendingTap else {
				return
			}
			switch pendingTap {
				case .key(let key):
					machine.keyUp(key)
				case .chord(let keys):
					for key in keys.reversed() {
						machine.keyUp(key)
					}
			}
			self.pendingTap = nil
		}
	}
}

// A 64-bit FNV-1a hash, for checkpoint and frame hashes.
//
private struct FNV1a64 {
	private var hash: UInt64 = 0xCBF29CE484222325

/// Adds a byte to the hash.
///
/// - Parameters:
///   - byte: The byte.
///
	mutating func update(byte: UInt8) {
		hash ^= UInt64(byte)
		hash &*= 0x00000100000001B3
	}

/// The hash as 16 hex digits.
///
	var hexString: String {
		String(format: "%016llX", hash)
	}
}
