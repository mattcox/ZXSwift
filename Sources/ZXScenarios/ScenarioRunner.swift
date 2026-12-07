//
//  ScenarioRunner.swift
//  ZXScenarios
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import EmulatorTesting
import ZXSwift

/// What a scenario left behind, reduced to hashes that can be compared
/// between runs and between emulator versions.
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

		var heldKeys = HeldKeys<ZXKey>()
		var lastFrame: FrameBuffer<UInt32>?
		var audioHash = FNV1a64()
		var totalCycles: UInt64 = 0

		for frame in 0..<scenario.frameCount {
			let wantedKeys = frame < keysByFrame.count ? keysByFrame[frame] : []
			heldKeys.update(to: wantedKeys, release: machine.keyUp, press: machine.keyDown)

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
		videoHash.add(contentsOf: lastFrame?.pixels ?? [])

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
