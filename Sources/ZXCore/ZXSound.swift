//
//  ZXSound.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import AY38910
import EmulatorKit

/// The beeper and, on the 128K and later, the AY chip, mixed into 44.1 kHz mono samples.
///
/// Samples are made lazily: nothing happens per instruction. Just before the
/// sound changes (the beeper bit flips, or an AY register is written), the
/// samples up to that moment are made with the old sound, so each change
/// lands on the right sample. The machine also catches up at the end of every
/// frame.
///
public struct ZXSound: Sendable {
/// The sample rate, in hertz.
///
	public static let sampleRate = 44_100

/// Bit 4 of the ULA port: the speaker.
///
	public private(set) var beeperHigh = false

/// The sound chip of the 128K and later, clocked at half the CPU clock, or
/// nil on the 16K and 48K.
///
	public var ay: AY38910? {
		get {
			hasAY ? chip : nil
		}
		set {
			if let newValue {
				chip = newValue
			}
			hasAY = newValue != nil
		}
	}

/// Whether the machine has the AY chip.
///
	public private(set) var hasAY: Bool

/// The AY chip, which only sounds when ``hasAY`` is set. Kept out of an
/// optional so the bus and the sample loop change it in place: changing it
/// through an optional copies all of it out and back, which on a
/// microcontroller costs more than the change itself.
///
	var chip = AY38910(clockDivider: 2)

/// Samples made and not yet taken by the host.
///
	public var samples: [Int16] = []

/// Spaces the samples evenly in CPU T-states.
///
	public var sampleClock: RateConverter

/// The frame T-state of the next sample.
///
	public var nextSampleCycle: Int

/// The frame T-state the AY has been run up to.
///
	public var ayCycle = 0

/// Initialize a new sound source, silent, with no samples.
///
/// - Parameters:
///   - model: The Spectrum the sound belongs to.
///
	public init(model: Model) {
		hasAY = model.hasAY
		var clock = RateConverter(sourceRate: model.cpuClockHz, targetRate: Self.sampleRate)
		nextSampleCycle = clock.nextInterval()
		sampleClock = clock
		samples.reserveCapacity(2 * Self.sampleRate / 50)
	}

/// Silences everything and forgets any samples not taken.
///
	public mutating func reset() {
		beeperHigh = false
		chip.reset()
		samples.removeAll(keepingCapacity: true)
	}

/// Sets the speaker from the ULA port, at frame T-state `cycle`.
///
/// - Parameters:
///   - high: Whether the speaker is high.
///   - cycle: The frame T-state.
///
	public mutating func setBeeper(_ high: Bool, at cycle: Int) {
		guard high != beeperHigh else {
			return
		}
		catchUp(to: cycle)
		beeperHigh = high
	}

/// Puts back the speaker level from a snapshot.
///
/// - Parameters:
///   - high: Whether the speaker is high.
///
	public mutating func restoreBeeper(_ high: Bool) {
		beeperHigh = high
	}

/// Writes the AY's selected register at frame T-state `cycle`.
///
/// - Parameters:
///   - value: The value to write.
///   - cycle: The frame T-state.
///
	public mutating func writeAYRegister(_ value: UInt8, at cycle: Int) {
		catchUp(to: cycle)
		if hasAY {
			chip.writeSelectedRegister(value)
		}
	}

/// Makes every sample due up to frame T-state `cycle`.
///
/// - Parameters:
///   - cycle: The frame T-state.
///
	public mutating func catchUp(to cycle: Int) {
		// The 16K and 48K have only the speaker: its level, without the AY.
		//
		if !hasAY {
			let sample = speakerSample
			while nextSampleCycle <= cycle {
				samples.append(sample)
				nextSampleCycle += sampleClock.nextInterval()
			}
			return
		}

		let speaker = Int(speakerSample)
		while nextSampleCycle <= cycle {
			let chipSample = chip.nextSample(advancingBy: nextSampleCycle - ayCycle)
			ayCycle = nextSampleCycle
			// The two together stay well inside 16 bits, so nothing needs
			// clamping.
			//
			let level = speaker + chipSample * Self.ayLevel / AY38910.maximumSample
			samples.append(Int16(truncatingIfNeeded: level))
			nextSampleCycle += sampleClock.nextInterval()
		}
	}

/// Moves the timeline back by a frame, when the machine starts a new one.
///
/// - Parameters:
///   - cycles: The frame's length in T-states.
///
	public mutating func frameDidEnd(cycles: Int) {
		nextSampleCycle -= cycles
		ayCycle -= cycles
	}

// How loud the speaker is in the mix, each way.
//
	private static let beeperLevel = 5_775

// How loud a full-scale AY sample is, each way. Three channels at their
// loudest reach about three quarters of it.
//
	private static let ayLevel = 6_300

// The speaker on its own, as a sample.
//
	private var speakerSample: Int16 {
		Int16(truncatingIfNeeded: beeperHigh ? Self.beeperLevel : -Self.beeperLevel)
	}
}
