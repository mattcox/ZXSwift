//
//  Scenario.swift
//  ZXScenarios
//
//  Created by Matt Cox on 06/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorTesting
import ZXSwift

/// A scripted, fully deterministic run of a Spectrum.
///
/// Scenarios are shared by `ZXBench` (to measure speed) and the golden
/// regression tests (to prove behaviour hasn't changed). They only use the
/// ROMs bundled with ZXSwift, so they need no external files.
///
public struct Scenario: Sendable {
/// The name the benchmark and goldens know it by, such as "boot-48k".
///
	public let name: String

/// The Spectrum it runs on.
///
	public let model: Model

/// The keys it presses, and when.
///
	public let keys: ZXKeyScript

/// Host frames (60 Hz) to keep running after the key script finishes.
///
	public let trailingFrames: Int

/// Initialize a new scenario.
///
/// - Parameters:
///   - name: The name the benchmark and goldens know it by.
///   - model: The Spectrum it runs on.
///   - keys: The keys it presses, and when.
///   - trailingFrames: Host frames to keep running after the keys.
///
	public init(name: String, model: Model, keys: ZXKeyScript = ZXKeyScript(), trailingFrames: Int) {
		self.name = name
		self.model = model
		self.keys = keys
		self.trailingFrames = trailingFrames
	}

/// The total number of host frames the scenario runs for.
///
	public var frameCount: Int {
		keys.frameCount + trailingFrames
	}
}

extension Scenario {
/// Host frames to wait for the ROM to finish booting before typing.
///
	static let bootFrames = 150

/// Boot a 48K Spectrum to the copyright message.
///
	public static let boot48K = Scenario(
		name: "boot-48k",
		model: .spectrum48K,
		trailingFrames: 300
	)

/// Boot a 128K Spectrum to the start-up menu.
///
	public static let boot128K = Scenario(
		name: "boot-128k",
		model: .spectrum128k,
		trailingFrames: 300
	)

/// A busy 48K BASIC program, exercising the ROM's floating point
/// calculator, PRINT and the screen:
///
///     10 FOR I=1 TO 1E9: PRINT AT 0,0;I^0.5: NEXT I
///     RUN
///
/// In 48K BASIC keywords come from single key presses in K mode (F is FOR,
/// P is PRINT, N is NEXT, R is RUN) and symbols need Symbol Shift.
///
/// - Parameters:
///   - runFrames: Host frames to let the program run.
///
/// - Returns: The scenario.
///
	public static func basic48K(runFrames: Int = 600) -> Scenario {
		var keys = ZXKeyScript()
		keys.wait(frames: bootFrames)
		keys.press(.num1)
		keys.press(.num0)
		keys.press(.f)                      // FOR
		keys.press(.i)
		keys.press(.symbolShift, .l)        // =
		keys.press(.num1)
		keys.press(.symbolShift, .f)        // TO
		keys.press(.num1)
		keys.press(.e)
		keys.press(.num9)
		keys.press(.symbolShift, .z)        // :
		keys.press(.p)                      // PRINT
		keys.press(.symbolShift, .i)        // AT
		keys.press(.num0)
		keys.press(.symbolShift, .n)        // ,
		keys.press(.num0)
		keys.press(.symbolShift, .o)        // ;
		keys.press(.i)
		keys.press(.symbolShift, .h)        // ^
		keys.press(.num0)
		keys.press(.symbolShift, .m)        // .
		keys.press(.num5)
		keys.press(.symbolShift, .z)        // :
		keys.press(.n)                      // NEXT
		keys.press(.i)
		keys.press(.enter)
		keys.wait(frames: 60)               // let the ROM store and list the line
		keys.press(.r)                      // RUN
		keys.press(.enter)
		return Scenario(name: "basic-48k", model: .spectrum48K, keys: keys, trailingFrames: runFrames)
	}

/// The same kind of workload in 128 BASIC, adding PLAY so the AY sound
/// chip and 128K paging are exercised too:
///
///     10 FOR i=1 TO 1e9: PRINT AT 0,0;i^0.5: PLAY "ceg": NEXT i
///     RUN
///
/// The 128K editor takes keywords spelled out, so this is typed as text
/// after picking "128 BASIC" from the start-up menu.
///
/// - Parameters:
///   - runFrames: Host frames to let the program run.
///
/// - Returns: The scenario.
///
	public static func basic128K(runFrames: Int = 600) -> Scenario {
		var keys = ZXKeyScript()
		keys.wait(frames: bootFrames)
		keys.press(.capsShift, .num6)       // cursor down to "128 BASIC"
		keys.press(.enter)
		keys.wait(frames: 30)
		keys.type("10 for i=1 to 1e9: print at 0,0;i^0.5: play \"ceg\": next i\n")
		keys.wait(frames: 60)               // let the editor store and list the line
		keys.type("run\n")
		return Scenario(name: "basic-128k", model: .spectrum128k, keys: keys, trailingFrames: runFrames)
	}

/// Every machine scenario, in the order the benchmark reports them.
///
	public static var all: [Scenario] {
		[.boot48K, .boot128K, .basic48K(), .basic128K()]
	}
}
