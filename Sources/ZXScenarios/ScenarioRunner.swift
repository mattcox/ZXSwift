//
//  ScenarioRunner.swift
//  ZXScenarios
//
//  Created by Matt Cox on 06/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit
import EmulatorTesting
import ZXSwift

/// What a scenario left behind, reduced to hashes that can be compared
/// between runs and between emulator versions.
///
public struct ScenarioResult: Sendable {
/// The scenario that ran.
///
	public let scenario: Scenario

/// Hashes of what it left behind.
///
	public let fingerprint: ScenarioFingerprint

/// The last video frame, for dumping or eyeballing.
///
	public let lastFrame: FrameBuffer<UInt32>?
}

/// Runs scenarios on the current `ZXSpectrum` implementation.
///
public enum ScenarioRunner {
/// Runs a scenario from power-on.
///
/// - Parameters:
///   - scenario: The scenario.
///
/// - Returns: What it left behind.
///
/// - Throws: An error if the machine can't be created.
///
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

// Hashes everything observable about the machine through its public API.
//
// - Parameters:
//   - machine: The machine.
//
// - Returns: The hash.
//
	private static func stateHash(of machine: ZXSpectrum) -> UInt64 {
		var hash = FNV1a64()
		let cpu = machine.cpu
		hash.add(cpu.pc)
		hash.add(cpu.sp)
		hash.add(cpu.af)
		hash.add(cpu.bc)
		hash.add(cpu.de)
		hash.add(cpu.hl)
		hash.add(cpu.ix)
		hash.add(cpu.iy)
		hash.add(cpu.i)
		hash.add(cpu.r)
		hash.add(cpu.interruptMode)
		hash.add(cpu.iff1)
		hash.add(cpu.iff2)
		hash.add(cpu.isHalted)
		hash.add(machine.borderColor)
		hash.add(machine.totalCycles)
		for address in UInt16.min...UInt16.max {
			hash.add(machine.memory.read(address))
		}
		return hash.value
	}
}
