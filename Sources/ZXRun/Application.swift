//
//  Application.swift
//  ZXRun
//
//  Created by Codex on 2026-03-30.
//

import ArgumentParser
import EmulatorKit
import Foundation
import ZXSwift
import Z80

@main
struct ZXRun: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Runs the ZX Spectrum emulator headlessly for deterministic CLI testing."
	)

	@Option(name: .shortAndLong, help: "Model: 16k, 48k, or 128k")
	var model: String = "48k"

	@Option(name: .shortAndLong, help: "Optional path to an explicit ROM file", transform: URL.init(fileURLWithPath:))
	var rom: URL?

	@Option(name: .long, help: "Optional path to a TAP tape file to insert before execution", transform: URL.init(fileURLWithPath:))
	var tap: URL?

	@ArgumentParser.Flag(name: .long, help: "Auto-type LOAD \"\" and ENTER during startup (requires --tap and frame-based execution)")
	var autoLoadTape: Bool = false

	@Option(name: .shortAndLong, help: "Run for an explicit number of cycles")
	var cycles: Int?

	@Option(name: .shortAndLong, help: "Run for an explicit number of 60Hz frame budgets")
	var frames: Int?

	@Option(name: .long, help: "Optional output path for dumping the latest frame as a binary PPM image", transform: URL.init(fileURLWithPath:))
	var dumpFrame: URL?

	@Option(name: .long, help: "Optional output path for dumping generated mono audio as a 16-bit PCM WAV file", transform: URL.init(fileURLWithPath:))
	var dumpAudio: URL?

	@Option(name: .long, help: "Optional output path for writing the resulting tape deck as a TAP file", transform: URL.init(fileURLWithPath:))
	var saveTap: URL?

	@Option(name: .long, help: "Optional path to load a machine snapshot before execution", transform: URL.init(fileURLWithPath:))
	var loadSnapshot: URL?

	@Option(name: .long, help: "Optional output path for writing a machine snapshot after execution", transform: URL.init(fileURLWithPath:))
	var saveSnapshot: URL?

	@Option(name: .long, parsing: .upToNextOption, help: "ZX keys to hold for the whole run (e.g. --hold-key a --hold-key enter)")
	var holdKey: [String] = []

	@Option(name: .long, parsing: .upToNextOption, help: "Kempston joystick state bits to hold: up down left right fire")
	var joystick: [String] = []

	@ArgumentParser.Flag(name: .shortAndLong, help: "Emit per-instruction trace output")
	var trace: Bool = false

	@ArgumentParser.Flag(name: .long, help: "Print a deterministic hash of final machine state")
	var checkpointHash: Bool = false

	@Option(name: .long, help: "Expected final checkpoint hash; command fails if actual hash differs")
	var expectHash: String?

	@Option(name: [.customLong("repeat"), .long], help: "Run the same scenario multiple times and assert deterministic output")
	var repeatCount: Int = 1

	mutating func validate() throws {
		guard Model(argument: model) != nil else {
			throw ValidationError("Unsupported model: \(model). Use 16k, 48k, or 128k.")
		}

		if let rom {
			guard FileManager.default.fileExists(atPath: rom.path()) else {
				throw ValidationError("ROM file does not exist: \(rom.path())")
			}
		}

		if let tap {
			guard FileManager.default.fileExists(atPath: tap.path()) else {
				throw ValidationError("Tape file does not exist: \(tap.path())")
			}
		}

		if let loadSnapshot {
			guard FileManager.default.fileExists(atPath: loadSnapshot.path()) else {
				throw ValidationError("Snapshot file does not exist: \(loadSnapshot.path())")
			}
		}

		if autoLoadTape && tap == nil {
			throw ValidationError("--auto-load-tape requires --tap")
		}

		if autoLoadTape && cycles != nil {
			throw ValidationError("--auto-load-tape requires --frames mode (do not pass --cycles)")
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

		if repeatCount > 1 && (dumpFrame != nil || dumpAudio != nil || saveTap != nil || saveSnapshot != nil) {
			throw ValidationError("--repeat cannot be combined with --dump-frame, --dump-audio, --save-tap, or --save-snapshot")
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
	}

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

		let shouldComputeHash = checkpointHash || expectHash != nil || repeatCount > 1
		var baseline: RunSummary?
		for attempt in 1...repeatCount {
			let summary = try runOnce(
				selectedModel: selectedModel,
				romProvider: provider,
				computeHash: shouldComputeHash,
				shouldDumpArtifacts: attempt == 1,
				loadSnapshotPath: loadSnapshot,
				saveSnapshotPath: saveSnapshot
			)

			if let baseline {
				if summary.totalCycles != baseline.totalCycles || summary.programCounter != baseline.programCounter || summary.checkpointHash != baseline.checkpointHash {
					throw ValidationError(
						"""
						Non-deterministic run detected at iteration \(attempt).
						expected cycles=\(baseline.totalCycles) pc=\(String(format: "%04X", baseline.programCounter)) hash=\(baseline.checkpointHash ?? "<none>")
						actual   cycles=\(summary.totalCycles) pc=\(String(format: "%04X", summary.programCounter)) hash=\(summary.checkpointHash ?? "<none>")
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

	private struct RunSummary {
		let totalCycles: Int
		let programCounter: UInt16
		let checkpointHash: String?
	}

	private func runOnce(
		selectedModel: Model,
		romProvider: any ROMProvider,
		computeHash: Bool,
		shouldDumpArtifacts: Bool,
		loadSnapshotPath: URL?,
		saveSnapshotPath: URL?
	) throws -> RunSummary {
		let machine = try ZXSpectrum(model: selectedModel, romProvider: romProvider)
		if let loadSnapshotPath {
			let snapshot = try readSnapshot(from: loadSnapshotPath)
			try machine.restore(snapshot: snapshot)
		}
		if let tap {
			let tapeData = try Data(contentsOf: tap)
			try machine.insertTape(data: tapeData)
		}
		for key in holdKey.compactMap({ ZXKey(argument: $0) }) {
			machine.keyDown(key)
		}
		machine.setKempstonState(parseJoystickState(joystick))

		var totalCycles = 0
		var latestFrame: FrameBuffer<UInt32>?
		var capturedAudio: [Int16] = []
		var capturedAudioSampleRate = selectedModel.audioSampleRate
		if let cycles {
			if trace {
				while totalCycles < cycles {
					let pcBefore = machine.processor.registers.PC.value
					let consumed = try machine.processor.step(using: machine)
					totalCycles += consumed
					let pcAfter = machine.processor.registers.PC.value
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
				if autoLoadTape {
					applyAutoloadTapeKeyboard(atFrame: frame, machine: machine)
				}

				let result = try machine.step(cycleBudget: selectedModel.hostFrameCycleBudget60Hz)
				totalCycles += result.cyclesExecuted
				if shouldDumpArtifacts, let produced = machine.consumeFrameIfReady() {
					latestFrame = produced
				}
				if shouldDumpArtifacts, dumpAudio != nil, let audio = machine.consumeAudioIfReady() {
					capturedAudioSampleRate = audio.sampleRate
					capturedAudio.append(contentsOf: audio.samples)
				}
				if trace {
					print("frame \(frame): +\(result.cyclesExecuted) cycles (total \(totalCycles))")
				}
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

		if shouldDumpArtifacts, let saveSnapshotPath {
			let snapshot = machine.makeSnapshot()
			try writeSnapshot(snapshot, to: saveSnapshotPath)
		}

		let hash = computeHash ? checkpointHashString(for: machine) : nil
		return RunSummary(
			totalCycles: totalCycles,
			programCounter: machine.processor.registers.PC.value,
			checkpointHash: hash
		)
	}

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

	private func appendLittleEndian(_ value: UInt16, to data: inout Data) {
		data.append(UInt8(truncatingIfNeeded: value))
		data.append(UInt8(truncatingIfNeeded: value >> 8))
	}

	private func appendLittleEndian(_ value: UInt32, to data: inout Data) {
		data.append(UInt8(truncatingIfNeeded: value))
		data.append(UInt8(truncatingIfNeeded: value >> 8))
		data.append(UInt8(truncatingIfNeeded: value >> 16))
		data.append(UInt8(truncatingIfNeeded: value >> 24))
	}

	private func readSnapshot(from url: URL) throws -> ZXSpectrum.Snapshot {
		let data = try Data(contentsOf: url)
		let decoder = PropertyListDecoder()
		do {
			return try decoder.decode(ZXSpectrum.Snapshot.self, from: data)
		}
		catch {
			throw ValidationError("Failed to decode snapshot at \(url.path()): \(error)")
		}
	}

	private func writeSnapshot(_ snapshot: ZXSpectrum.Snapshot, to url: URL) throws {
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary
		let data: Data
		do {
			data = try encoder.encode(snapshot)
		}
		catch {
			throw ValidationError("Failed to encode snapshot for \(url.path()): \(error)")
		}
		try data.write(to: url, options: .atomic)
	}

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

		let registers = machine.processor.registers
		add(registers.PC.value)
		add(registers.SP.value)
		add(registers.AF.value)
		add(registers.BC.value)
		add(registers.DE.value)
		add(registers.HL.value)
		add(registers.IX.value)
		add(registers.IY.value)
		add(registers.I.value)
		add(registers.R.value)
		add(registers.F.rawValue)

		add(machine.processor.interruptMode.rawValue)
		add(machine.processor.maskableInterruptsEnabled ? UInt8(1) : UInt8(0))
		add(machine.processor.maskableInterruptsShadowEnabled ? UInt8(1) : UInt8(0))
		add(UInt8(clamping: machine.processor.deferredInterruptEnableSteps))
		add(machine.processor.isHalted ? UInt8(1) : UInt8(0))
		add(machine.processor.pendingMaskableInterrupt ? UInt8(1) : UInt8(0))
		add(machine.borderColor)
		add(UInt16(clamping: machine.remainingTapeBlocks))
		add(machine.totalCycles)

		for address in UInt16.min...UInt16.max {
			add(machine.memory.read(address))
		}

		return hasher.hexString
	}

	private func parseJoystickState(_ tokens: [String]) -> ZXKempstonJoystickState {
		tokens.reduce(into: ZXKempstonJoystickState()) { state, token in
			if let bit = parseJoystickToken(token) {
				state.insert(bit)
			}
		}
	}

	private func parseJoystickToken(_ token: String) -> ZXKempstonJoystickState? {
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

	private func applyAutoloadTapeKeyboard(atFrame frame: Int, machine: ZXSpectrum) {
		switch frame {
			case 1:
				machine.keyDown(.j)
			case 2:
				machine.keyUp(.j)
			case 3, 5:
				machine.keyDown(.symbolShift)
				machine.keyDown(.p)
			case 4, 6:
				machine.keyUp(.p)
				machine.keyUp(.symbolShift)
			case 7:
				machine.keyDown(.enter)
			case 8:
				machine.keyUp(.enter)
			default:
				return
		}
	}
}

private struct FNV1a64 {
	private var hash: UInt64 = 0xCBF29CE484222325

	mutating func update(byte: UInt8) {
		hash ^= UInt64(byte)
		hash &*= 0x00000100000001B3
	}

	var hexString: String {
		String(format: "%016llX", hash)
	}
}
