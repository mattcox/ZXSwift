//
//  GoldenScenarioTests.swift
//  ZXSwiftTests
//
//  Created by Matt Cox on 06/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorTesting
import Testing
import ZXScenarios
import ZXSwift

/// Pins the exact behaviour of whole-machine runs while the emulator is
/// optimised.
///
/// Each scenario boots a machine, optionally types and runs a BASIC program,
/// and reduces the result to hashes of the CPU/memory state, the last video
/// frame and all audio produced. Any change in behaviour, however small,
/// changes a hash.
///
/// If a change is *meant* to alter behaviour (for example, more accurate
/// contention timing), check the new behaviour is right first, then update
/// the expected fingerprints from the failure message.
///
@Suite("Golden scenarios")
struct GoldenScenarioTests {
/// A scenario and the fingerprint it must produce.
///
	struct Golden: Sendable, CustomTestStringConvertible {
/// The scenario to run.
///
		let scenario: Scenario

/// The fingerprint it must produce.
///
		let expected: ScenarioFingerprint

		var testDescription: String {
			scenario.name
		}
	}

/// Re-baselined 2026-12-07 for Phase 5: the machine runs on the new
/// Z80Core, with every memory and I/O access contended at the T-state it
/// happens (Fuse-exact) and INT held for 32/36 T-states instead of
/// latched. The boot screens are unchanged (same video hashes); both BASIC
/// programs were checked running (frames dumped with `ZXBench
/// --dump-frames`).
///
/// basic-128k's audio re-baselined 2026-12-07 for Phase 6: the AY and
/// the mix use whole numbers. Every sample is within 1 of the old one.
/// Drawing the picture a row at a time left all four video hashes as
/// they were.
///
/// Kept short so the suite stays quick in debug builds; `ZXBench` runs
/// the longer versions.
///
	static let goldens: [Golden] = [
		Golden(
			scenario: .boot48K,
			expected: ScenarioFingerprint(
				totalCycles: 17_500_011,
				state: 0x24B6_1D11_5239_863B,
				video: 0x9449_4C1B_3BAA_3BE5,
				audio: 0xB00F_B877_BDF5_A75D
			)
		),
		Golden(
			scenario: .boot128K,
			expected: ScenarioFingerprint(
				totalCycles: 17_734_507,
				state: 0xA98A_3C55_A3D6_1DFD,
				video: 0xFF1C_63B4_3A38_BA99,
				audio: 0xB00F_B877_BDF5_A75D
			)
		),
		Golden(
			scenario: .basic48K(runFrames: 120),
			expected: ScenarioFingerprint(
				totalCycles: 32_316_671,
				state: 0x1CFB_8AA6_3B50_9289,
				video: 0x5FBF_B449_8427_67A5,
				audio: 0xEF63_F0C5_AD6A_3656
			)
		),
		Golden(
			scenario: .basic128K(runFrames: 120),
			expected: ScenarioFingerprint(
				totalCycles: 51_548_290,
				state: 0x16A4_D197_9EE2_CEBA,
				video: 0xAE00_7F5E_126E_C0E5,
				audio: 0xF1D6_D4B2_BBC1_0155
			)
		),
	]

	@Test("Scenario matches its golden fingerprint", arguments: goldens)
	func scenarioMatchesGolden(_ golden: Golden) throws {
		let result = try ScenarioRunner.run(golden.scenario)
		#expect(
			result.fingerprint == golden.expected,
			"""
			\(golden.scenario.name) changed behaviour.
			  expected: \(golden.expected)
			  actual:   \(result.fingerprint)
			"""
		)
	}
}
