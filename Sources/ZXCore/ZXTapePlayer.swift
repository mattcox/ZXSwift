//
//  ZXTapePlayer.swift
//  ZXCore
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// The pulse lengths of a data block, in T-states.
public struct ZXTapeDataTimings: Equatable, Sendable {
	public let pilotPulseCycles: Int
	public let pilotPulseCount: Int
	public let syncFirstPulseCycles: Int
	public let syncSecondPulseCycles: Int
	public let zeroBitPulseCycles: Int
	public let oneBitPulseCycles: Int

	/// How many bits of the last byte are sent, 1 to 8, most significant
	/// first.
	public let usedBitsInLastByte: Int

	/// The ROM's own timings: 2,168 T-state pilot pulses, then syncs of 667 and
	/// 735, then two pulses a bit, of 855 for a 0 and 1,710 for a 1.
	public static func standard(pilotPulseCount: Int) -> Self {
		Self(
			pilotPulseCycles: 2_168,
			pilotPulseCount: pilotPulseCount,
			syncFirstPulseCycles: 667,
			syncSecondPulseCycles: 735,
			zeroBitPulseCycles: 855,
			oneBitPulseCycles: 1_710,
			usedBitsInLastByte: 8
		)
	}

	public init(
		pilotPulseCycles: Int,
		pilotPulseCount: Int,
		syncFirstPulseCycles: Int,
		syncSecondPulseCycles: Int,
		zeroBitPulseCycles: Int,
		oneBitPulseCycles: Int,
		usedBitsInLastByte: Int
	) {
		self.pilotPulseCycles = max(0, pilotPulseCycles)
		self.pilotPulseCount = max(0, pilotPulseCount)
		self.syncFirstPulseCycles = max(0, syncFirstPulseCycles)
		self.syncSecondPulseCycles = max(0, syncSecondPulseCycles)
		self.zeroBitPulseCycles = max(0, zeroBitPulseCycles)
		self.oneBitPulseCycles = max(0, oneBitPulseCycles)
		self.usedBitsInLastByte = min(max(usedBitsInLastByte, 1), 8)
	}
}

/// What a step of an event sequence does to the EAR level as it starts.
///
/// Raw values are numbers, not strings: string raw values cost ZXCore about
/// 35 KB of object code in Embedded Swift.
public enum ZXTapeSignalAction: UInt8, Equatable, Sendable {
	case keep
	case toggle
	case forceLow
	case forceHigh
}

/// One step of an event sequence: an action on the level, then a wait.
public struct ZXTapeSignalEvent: Equatable, Sendable {
	public let action: ZXTapeSignalAction
	public let cycles: Int

	public init(action: ZXTapeSignalAction, cycles: Int) {
		self.action = action
		self.cycles = max(1, cycles)
	}
}

/// One tape block as the signal on the EAR line: what the block sends, then
/// a pause.
///
/// The file formats (TAP, TZX) are parsed into this elsewhere. It holds
/// plain arrays, so it works in Embedded Swift.
public struct ZXTapeSignal: Equatable, Sendable {
	public enum Body: Equatable, Sendable {
		/// Nothing before the pause.
		case silence

		/// Pilot tone, two sync pulses, then the bytes, two pulses a bit.
		case data(bytes: [UInt8], timings: ZXTapeDataTimings)

		/// `pulseCount` pulses of `pulseCycles` each.
		case tone(pulseCycles: Int, pulseCount: Int)

		/// Pulses of these lengths.
		case pulses([Int])

		/// Level changes and waits, from TZX generalised data blocks.
		case events([ZXTapeSignalEvent])

		/// The level sampled every `sampleCycles`, one bit a sample, most
		/// significant first.
		case directRecording(samples: [UInt8], usedBitsInLastByte: Int, sampleCycles: Int)
	}

	public var body: Body

	/// The silence after the block, with the line held low. None if 0.
	public var pauseCycles: Int

	/// The level the line starts the block at, or `nil` to carry on from the
	/// last block's.
	public var initialEarHigh: Bool?

	public init(body: Body, pauseCycles: Int, initialEarHigh: Bool? = nil) {
		self.body = body
		self.pauseCycles = max(0, pauseCycles)
		self.initialEarHigh = initialEarHigh
	}

	/// A standard-speed block as the ROM saves it: `bytes` is the flag byte,
	/// the data and the checksum. Headers (flag below 128) get the long pilot
	/// tone.
	public static func standard(bytes: [UInt8], pauseCycles: Int) -> Self {
		let isHeader = (bytes.first ?? 0) < 0x80
		let timings = ZXTapeDataTimings.standard(pilotPulseCount: isHeader ? 8_063 : 3_223)
		return Self(body: bytes.isEmpty ? .silence : .data(bytes: bytes, timings: timings), pauseCycles: pauseCycles)
	}
}

/// Plays one ``ZXTapeSignal`` at a time onto the EAR line.
///
/// The player only knows time as T-states passed to ``advance(cycles:)``;
/// ``ZXMachine`` runs it as an event in its loop, so the level changes
/// after the instruction that reaches each edge. When a block finishes, the
/// host loads the next one.
public struct ZXTapePlayer: Equatable, Sendable {
	public enum Phase: Equatable, Sendable {
		case idle
		case dataPilot(remainingPulses: Int)
		case dataSyncFirst
		case dataSyncSecond
		case dataBit(byteIndex: Int, bitIndexInByte: Int, pulseInBit: Int)
		case directSample(sampleIndex: Int, totalSamples: Int)
		case tone(remainingPulses: Int)
		case pulseSequence(index: Int)
		case signalEvent(index: Int)
		case pause(remainingCycles: Int)
		case completed
	}

	public struct AdvanceResult: Equatable, Sendable {
		/// The level of the line afterwards.
		public let earHigh: Bool

		/// The T-states used: all of them, unless the block finished first.
		public let cyclesConsumed: Int

		/// Whether the block has finished, pause included.
		public let blockCompleted: Bool
	}

	/// The block being played, or `nil` for none.
	public private(set) var signal: ZXTapeSignal?

	public private(set) var phase: Phase = .idle

	/// T-states left in the current pulse or wait.
	public private(set) var cyclesUntilTransition = 0

	public private(set) var earHigh = false

	/// Whether the current phase's starting level has been applied.
	public private(set) var phaseOutputPrepared = false

	public init() {
	}

	/// Puts back a player saved field by field.
	public init(
		signal: ZXTapeSignal?,
		phase: Phase,
		cyclesUntilTransition: Int,
		earHigh: Bool,
		phaseOutputPrepared: Bool
	) {
		self.signal = signal
		self.phase = phase
		self.cyclesUntilTransition = max(0, cyclesUntilTransition)
		self.earHigh = earHigh
		self.phaseOutputPrepared = phaseOutputPrepared
	}

	/// Starts `signal` from its beginning, or empties the player for `nil`.
	public mutating func load(_ signal: ZXTapeSignal?) {
		self.signal = signal
		if let initialEarHigh = signal?.initialEarHigh {
			earHigh = initialEarHigh
		}
		phase = initialPhase()
		cyclesUntilTransition = 0
		phaseOutputPrepared = false
		primeNextTransitionIfNeeded()
	}

	/// Plays `cycles` T-states of the block, stopping early if it finishes.
	public mutating func advance(cycles: Int) -> AdvanceResult {
		var remainingCycles = max(0, cycles)
		var consumedCycles = 0

		while true {
			if case .completed = phase {
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: true)
			}

			if case .idle = phase {
				consumedCycles += remainingCycles
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: false)
			}

			prepareCurrentPhase()

			if remainingCycles <= 0 {
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: false)
			}

			guard cyclesUntilTransition > 0 else {
				phase = .completed
				phaseOutputPrepared = false
				continue
			}

			if remainingCycles < cyclesUntilTransition {
				cyclesUntilTransition -= remainingCycles
				consumedCycles += remainingCycles
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: false)
			}

			remainingCycles -= cyclesUntilTransition
			consumedCycles += cyclesUntilTransition
			cyclesUntilTransition = 0

			if phase.togglesEar {
				earHigh.toggle()
			}
			advancePhaseAfterTransition()
		}
	}

	/// The T-states until the line next changes or the block finishes, or
	/// `nil` if nothing is playing or the block has already finished.
	public mutating func cyclesUntilNextTransition() -> Int? {
		switch phase {
			case .idle, .completed:
				return nil
			default:
				break
		}
		prepareCurrentPhase()
		return cyclesUntilTransition > 0 ? cyclesUntilTransition : nil
	}

	/// Whether the block has finished.
	public var isBlockCompleted: Bool {
		phase == .completed
	}
}

// MARK: - Phases

extension ZXTapePlayer {
	private mutating func prepareCurrentPhase() {
		if !phaseOutputPrepared {
			applyOutputLevelForCurrentPhase()
			phaseOutputPrepared = true
		}
		primeNextTransitionIfNeeded()
	}

	private mutating func primeNextTransitionIfNeeded() {
		var iterationGuard = 0
		while cyclesUntilTransition <= 0 {
			iterationGuard += 1
			if iterationGuard > 64 {
				phase = .completed
				phaseOutputPrepared = false
				return
			}

			let nextDuration = duration(of: phase)
			if nextDuration > 0 {
				cyclesUntilTransition = nextDuration
				return
			}

			switch phase {
				case .idle, .completed:
					return
				default:
					advancePhaseAfterTransition()
			}
		}
	}

	private func duration(of phase: Phase) -> Int {
		guard let signal else {
			return 0
		}

		switch (phase, signal.body) {
			case (.dataPilot, .data(_, let timings)):
				return timings.pilotPulseCycles
			case (.dataSyncFirst, .data(_, let timings)):
				return timings.syncFirstPulseCycles
			case (.dataSyncSecond, .data(_, let timings)):
				return timings.syncSecondPulseCycles
			case (.dataBit(let byteIndex, let bitIndexInByte, _), .data(let bytes, let timings)):
				guard bytes.indices.contains(byteIndex), (0..<8).contains(bitIndexInByte) else {
					return 0
				}
				let bitSet = bytes[byteIndex] & (0x80 >> bitIndexInByte) != 0
				return bitSet ? timings.oneBitPulseCycles : timings.zeroBitPulseCycles
			case (.directSample, .directRecording(_, _, let sampleCycles)):
				return sampleCycles
			case (.tone, .tone(let pulseCycles, _)):
				return pulseCycles
			case (.pulseSequence(let index), .pulses(let pulses)):
				return pulses.indices.contains(index) ? pulses[index] : 0
			case (.signalEvent(let index), .events(let events)):
				return events.indices.contains(index) ? events[index].cycles : 0
			case (.pause(let remainingCycles), _):
				return max(remainingCycles, 0)
			default:
				return 0
		}
	}

	private func initialPhase() -> Phase {
		guard let signal else {
			return .idle
		}

		switch signal.body {
			case .silence:
				break
			case .data(let bytes, let timings):
				guard !bytes.isEmpty else {
					break
				}
				if timings.pilotPulseCount > 0 {
					return .dataPilot(remainingPulses: timings.pilotPulseCount)
				}
				if timings.syncFirstPulseCycles > 0 {
					return .dataSyncFirst
				}
				if timings.syncSecondPulseCycles > 0 {
					return .dataSyncSecond
				}
				return .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)
			case .directRecording(let samples, let usedBitsInLastByte, let sampleCycles):
				let sampleCount = samples.isEmpty ? 0 : (samples.count - 1) * 8 + usedBitsInLastByte
				if sampleCount > 0 && sampleCycles > 0 {
					return .directSample(sampleIndex: 0, totalSamples: sampleCount)
				}
			case .tone(_, let pulseCount):
				if pulseCount > 0 {
					return .tone(remainingPulses: pulseCount)
				}
			case .pulses(let pulses):
				if !pulses.isEmpty {
					return .pulseSequence(index: 0)
				}
			case .events(let events):
				if !events.isEmpty {
					return .signalEvent(index: 0)
				}
		}
		return phaseAfterBody()
	}

	private mutating func advancePhaseAfterTransition() {
		phaseOutputPrepared = false
		guard let signal else {
			phase = .idle
			return
		}

		switch (phase, signal.body) {
			case (.dataPilot(let remainingPulses), .data(_, let timings)):
				if remainingPulses > 1 {
					phase = .dataPilot(remainingPulses: remainingPulses - 1)
				}
				else if timings.syncFirstPulseCycles > 0 {
					phase = .dataSyncFirst
				}
				else if timings.syncSecondPulseCycles > 0 {
					phase = .dataSyncSecond
				}
				else {
					phase = .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)
				}

			case (.dataSyncFirst, .data(_, let timings)):
				if timings.syncSecondPulseCycles > 0 {
					phase = .dataSyncSecond
				}
				else {
					phase = .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)
				}

			case (.dataSyncSecond, _):
				phase = .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)

			case (.dataBit(let byteIndex, let bitIndexInByte, let pulseInBit), .data(let bytes, let timings)):
				// Each bit is two pulses of the same length.
				if pulseInBit == 0 {
					phase = .dataBit(byteIndex: byteIndex, bitIndexInByte: bitIndexInByte, pulseInBit: 1)
					return
				}
				let bitsInByte = byteIndex == bytes.count - 1 ? timings.usedBitsInLastByte : 8
				if bitIndexInByte + 1 < bitsInByte {
					phase = .dataBit(byteIndex: byteIndex, bitIndexInByte: bitIndexInByte + 1, pulseInBit: 0)
				}
				else if byteIndex + 1 < bytes.count {
					phase = .dataBit(byteIndex: byteIndex + 1, bitIndexInByte: 0, pulseInBit: 0)
				}
				else {
					phase = phaseAfterBody()
				}

			case (.directSample(let sampleIndex, let totalSamples), _):
				if sampleIndex + 1 < totalSamples {
					phase = .directSample(sampleIndex: sampleIndex + 1, totalSamples: totalSamples)
				}
				else {
					phase = phaseAfterBody()
				}

			case (.tone(let remainingPulses), _):
				phase = remainingPulses > 1 ? .tone(remainingPulses: remainingPulses - 1) : phaseAfterBody()

			case (.pulseSequence(let index), .pulses(let pulses)):
				phase = index + 1 < pulses.count ? .pulseSequence(index: index + 1) : phaseAfterBody()

			case (.signalEvent(let index), .events(let events)):
				phase = index + 1 < events.count ? .signalEvent(index: index + 1) : phaseAfterBody()

			case (.pause, _):
				phase = .completed

			case (.idle, _), (.completed, _):
				break

			default:
				// A phase that doesn't match the block's kind: the block is over.
				phase = phaseAfterBody()
		}
	}

	private func phaseAfterBody() -> Phase {
		guard let signal, signal.pauseCycles > 0 else {
			return .completed
		}
		return .pause(remainingCycles: signal.pauseCycles)
	}

	private mutating func applyOutputLevelForCurrentPhase() {
		guard let signal else {
			return
		}
		switch (phase, signal.body) {
			case (.directSample(let sampleIndex, let totalSamples), .directRecording(let samples, _, _)):
				guard sampleIndex >= 0 && sampleIndex < totalSamples else {
					return
				}
				earHigh = samples[sampleIndex / 8] & (0x80 >> (sampleIndex % 8)) != 0
			case (.signalEvent(let index), .events(let events)):
				guard events.indices.contains(index) else {
					return
				}
				switch events[index].action {
					case .keep:
						break
					case .toggle:
						earHigh.toggle()
					case .forceLow:
						earHigh = false
					case .forceHigh:
						earHigh = true
				}
			case (.pause, _):
				// A pause holds the line low for its whole length.
				earHigh = false
			default:
				return
		}
	}
}

extension ZXTapePlayer.Phase {
	/// Whether the line flips at the end of this phase. Direct recordings,
	/// event sequences and pauses set the level at the start instead.
	var togglesEar: Bool {
		switch self {
			case .dataPilot, .dataSyncFirst, .dataSyncSecond, .dataBit, .tone, .pulseSequence:
				true
			case .idle, .pause, .completed, .directSample, .signalEvent:
				false
		}
	}
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift, so only desktop builds can save
// the tape in snapshots.
extension ZXTapeDataTimings: Codable {
}

extension ZXTapeSignalAction: Codable {
}

extension ZXTapeSignalEvent: Codable {
}

extension ZXTapeSignal.Body: Codable {
}

extension ZXTapeSignal: Codable {
}

extension ZXTapePlayer.Phase: Codable {
}

extension ZXTapePlayer: Codable {
}
#endif
