//
//  ScenarioRunner.swift
//  ZXScenarios
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import ZXSwift

/// What a scenario left behind, reduced to hashes that can be compared
/// between runs and between emulator versions.
public struct ScenarioFingerprint: Sendable, Equatable, CustomStringConvertible {
	/// Total CPU cycles executed.
	public let totalCycles: UInt64

	/// Hash of the CPU state, border colour and the visible 64 KiB of memory.
	public let state: UInt64

	/// Hash of the last video frame.
	public let video: UInt64

	/// Hash of every audio sample produced.
	public let audio: UInt64

	public init(totalCycles: UInt64, state: UInt64, video: UInt64, audio: UInt64) {
		self.totalCycles = totalCycles
		self.state = state
		self.video = video
		self.audio = audio
	}

	public var description: String {
		"cycles=\(totalCycles) state=\(hex(state)) video=\(hex(video)) audio=\(hex(audio))"
	}
}

/// The result of running a scenario.
public struct ScenarioResult: Sendable {
	public let scenario: Scenario
	public let fingerprint: ScenarioFingerprint

	/// The last video frame, for dumping or eyeballing.
	public let lastFrame: FrameBuffer<UInt32>?
}

/// Runs scenarios on the current `ZXSpectrum` implementation.
public enum ScenarioRunner {
	public static func run(_ scenario: Scenario) throws -> ScenarioResult {
		let machine = try ZXSpectrum(model: scenario.model)
		let keysByFrame = scenario.keys.keysByFrame()

		var heldKeys: [ZXKey] = []
		var lastFrame: FrameBuffer<UInt32>?
		var audioHash = FNV1a64()
		var totalCycles: UInt64 = 0

		for frame in 0..<scenario.frameCount {
			let wantedKeys = frame < keysByFrame.count ? keysByFrame[frame] : []
			for key in heldKeys where !wantedKeys.contains(key) {
				machine.keyUp(key)
			}
			for key in wantedKeys where !heldKeys.contains(key) {
				machine.keyDown(key)
			}
			heldKeys = wantedKeys

			let result = try machine.stepHostFrame60Hz()
			totalCycles += UInt64(result.cyclesExecuted)

			if let produced = machine.consumeFrameIfReady() {
				lastFrame = produced
			}
			if let audio = machine.consumeAudioIfReady() {
				for sample in audio.samples {
					audioHash.add(UInt16(bitPattern: sample))
				}
			}
		}

		var videoHash = FNV1a64()
		for pixel in lastFrame?.pixels ?? [] {
			videoHash.add(pixel)
		}

		return ScenarioResult(
			scenario: scenario,
			fingerprint: ScenarioFingerprint(
				totalCycles: totalCycles,
				state: stateHash(of: machine),
				video: videoHash.value,
				audio: audioHash.value
			),
			lastFrame: lastFrame
		)
	}

	/// Hashes everything observable about the machine through its public API.
	private static func stateHash(of machine: ZXSpectrum) -> UInt64 {
		var hash = FNV1a64()
		let registers = machine.processor.registers
		hash.add(registers.PC.value)
		hash.add(registers.SP.value)
		hash.add(registers.AF.value)
		hash.add(registers.BC.value)
		hash.add(registers.DE.value)
		hash.add(registers.HL.value)
		hash.add(registers.IX.value)
		hash.add(registers.IY.value)
		hash.add(registers.I.value)
		hash.add(registers.R.value)
		hash.add(machine.processor.interruptMode.rawValue)
		hash.add(machine.processor.maskableInterruptsEnabled)
		hash.add(machine.processor.maskableInterruptsShadowEnabled)
		hash.add(machine.processor.isHalted)
		hash.add(machine.borderColor)
		hash.add(machine.totalCycles)
		for address in UInt16.min...UInt16.max {
			hash.add(machine.memory.read(address))
		}
		return hash.value
	}
}

/// 64-bit FNV-1a: tiny, stable across platforms and Swift versions.
struct FNV1a64 {
	private(set) var value: UInt64 = 0xCBF2_9CE4_8422_2325

	mutating func add(_ byte: UInt8) {
		value ^= UInt64(byte)
		value &*= 0x0000_0100_0000_01B3
	}

	mutating func add(_ flag: Bool) {
		add(flag ? UInt8(1) : UInt8(0))
	}

	mutating func add<T: FixedWidthInteger>(_ integer: T) {
		for shift in stride(from: 0, to: T.bitWidth, by: 8) {
			add(UInt8(truncatingIfNeeded: integer >> shift))
		}
	}
}

func hex(_ value: UInt64) -> String {
	let digits = String(value, radix: 16, uppercase: true)
	return String(repeating: "0", count: 16 - digits.count) + digits
}
