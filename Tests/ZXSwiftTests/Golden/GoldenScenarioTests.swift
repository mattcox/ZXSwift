//
//  GoldenScenarioTests.swift
//  ZXSwiftTests
//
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
@Suite("Golden scenarios")
struct GoldenScenarioTests {
	struct Golden: Sendable, CustomTestStringConvertible {
		let scenario: Scenario
		let expected: ScenarioFingerprint

		var testDescription: String {
			scenario.name
		}
	}

	/// Re-baselined 2026-12-06 after fixing Z80 timing (LD (nn),HL,
	/// LD HL,(nn), RET) and the INC half-carry flag, all confirmed by Fuse.
	///
	/// Kept short so the suite stays quick in debug builds; `ZXBench` runs
	/// the longer versions.
	static let goldens: [Golden] = [
		Golden(
			scenario: .boot48K,
			expected: ScenarioFingerprint(
				totalCycles: 17_500_009,
				state: 0x72B4_E351_0CE1_CE8B,
				video: 0x9449_4C1B_3BAA_3BE5,
				audio: 0xB00F_B877_BDF5_A75D
			)
		),
		Golden(
			scenario: .boot128K,
			expected: ScenarioFingerprint(
				totalCycles: 17_734_505,
				state: 0x02FC_2DD0_642B_8BEE,
				video: 0xFF1C_63B4_3A38_BA99,
				audio: 0xB00F_B877_BDF5_A75D
			)
		),
		Golden(
			scenario: .basic48K(runFrames: 120),
			expected: ScenarioFingerprint(
				totalCycles: 32_316_670,
				state: 0x52E2_4901_CD6F_FC7F,
				video: 0xD1DA_1263_6FEB_47A5,
				audio: 0xB7F1_0443_C211_0B1D
			)
		),
		Golden(
			scenario: .basic128K(runFrames: 120),
			expected: ScenarioFingerprint(
				totalCycles: 51_548_280,
				state: 0xD481_37B9_71B8_A6A3,
				video: 0xAE00_7F5E_126E_C0E5,
				audio: 0x1F1D_BDCB_977B_FC7C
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
