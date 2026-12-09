//
//  ZXTapeBlock.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// What kind of signal a tape block plays.
///
public enum ZXTapeSignalKind: UInt8, Equatable, Sendable {
/// Pilot tone, sync pulses, then bytes.
///
	case data

/// A run of equal pulses.
///
	case tone

/// Pulses of given lengths.
///
	case pulseSequence

/// Level changes and waits, from a TZX generalised data block.
///
	case eventSequence

/// Silence.
///
	case pause

/// The level sampled at a fixed rate.
///
	case directRecording
}

/// One block of a tape: what it plays, and for a data block, the bytes the
/// ROM's loader would read from it.
///
/// A data block's bytes are held once, in ``signalBytes``: the flag byte,
/// the payload, then the checksum. ``flag``, ``payload`` and ``checksum``
/// are views of them.
///
public struct ZXTapeBlock: Equatable, Sendable {
	private static let headerPilotPulseCount = 8_063
	private static let dataPilotPulseCount = 3_223
	private static let standardPilotPulseCycles = 2_168
	private static let standardSyncFirstPulseCycles = 667
	private static let standardSyncSecondPulseCycles = 735
	private static let standardZeroBitPulseCycles = 855
	private static let standardOneBitPulseCycles = 1_710
	private static let cyclesPerMillisecond = 3_500

/// The pause after a TAP block: one second.
///
	public static let defaultPauseAfterBlockCycles = 3_500_000

/// What kind of signal the block plays.
///
	public let signalKind: ZXTapeSignalKind

/// A data block's bytes as they go out on the tape, or a direct
/// recording's samples. Empty for other kinds.
///
	public let signalBytes: [UInt8]

/// A data block's pulse lengths, or `nil` for other kinds.
///
	public let dataTimings: ZXTapeDataTimings?

/// The length of each of a tone's pulses.
///
	public let tonePulseCycles: Int

/// The number of a tone's pulses.
///
	public let tonePulseCount: Int

/// A pulse sequence's pulse lengths.
///
	public let pulseSequence: [Int]

/// An event sequence's steps.
///
	public let signalEvents: [ZXTapeSignalEvent]

/// The T-states each of a direct recording's samples lasts.
///
	public let directSampleCycles: Int

/// How many bits of a direct recording's last byte are samples, 1 to 8.
///
	public let directUsedBitsInLastByte: Int

/// The level the block starts at, or `nil` to carry on from the last
/// block's.
///
	public let initialEarHigh: Bool?

/// The silence after the block, in T-states.
///
	public let pauseAfterBlockCycles: Int

/// Whether the ROM loader traps may load the block straight into memory:
/// true for blocks at the ROM's standard timings.
///
	public let supportsFastLoadTrap: Bool

/// A standard-speed data block, as in a TAP file.
///
/// - Parameters:
///   - flag: The flag byte: 0 for a header, 255 for data.
///   - payload: The bytes between the flag and the checksum.
///   - checksum: The checksum byte, which needn't be correct.
///   - pauseAfterBlockCycles: The silence after the block.
///
	public init(
		flag: UInt8,
		payload: [UInt8],
		checksum: UInt8,
		pauseAfterBlockCycles: Int = defaultPauseAfterBlockCycles
	) {
		self.init(
			signalKind: .data,
			signalBytes: [flag] + payload + [checksum],
			dataTimings: Self.standardDataTimings(forFlag: flag),
			pauseAfterBlockCycles: pauseAfterBlockCycles,
			supportsFastLoadTrap: true
		)
	}

/// A standard-speed data block with a correct checksum.
///
/// - Parameters:
///   - flag: The flag byte: 0 for a header, 255 for data.
///   - payload: The bytes between the flag and the checksum.
///   - pauseAfterBlockCycles: The silence after the block.
///
	public init(flag: UInt8, payload: [UInt8], pauseAfterBlockCycles: Int = defaultPauseAfterBlockCycles) {
		self.init(
			flag: flag,
			payload: payload,
			checksum: Self.checksum(flag: flag, payload: payload[...]),
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

/// Every field, for decoding a saved block. Out-of-range values are
/// clamped.
///
/// - Parameters:
///   - signalKind: What kind of signal the block plays.
///   - signalBytes: A data block's bytes or a direct recording's samples.
///   - dataTimings: A data block's pulse lengths.
///   - tonePulseCycles: The length of each of a tone's pulses.
///   - tonePulseCount: The number of a tone's pulses.
///   - pulseSequence: A pulse sequence's pulse lengths.
///   - signalEvents: An event sequence's steps.
///   - directSampleCycles: The T-states each of a direct recording's samples lasts.
///   - directUsedBitsInLastByte: How many bits of a direct recording's last byte are samples.
///   - initialEarHigh: The level the block starts at, or `nil` to carry on.
///   - pauseAfterBlockCycles: The silence after the block.
///   - supportsFastLoadTrap: Whether the tape traps may load the block.
///
	package init(
		signalKind: ZXTapeSignalKind,
		signalBytes: [UInt8] = [],
		dataTimings: ZXTapeDataTimings? = nil,
		tonePulseCycles: Int = 0,
		tonePulseCount: Int = 0,
		pulseSequence: [Int] = [],
		signalEvents: [ZXTapeSignalEvent] = [],
		directSampleCycles: Int = 0,
		directUsedBitsInLastByte: Int = 8,
		initialEarHigh: Bool? = nil,
		pauseAfterBlockCycles: Int,
		supportsFastLoadTrap: Bool = false
	) {
		self.signalKind = signalKind
		self.signalBytes = signalBytes
		self.dataTimings = dataTimings
		self.tonePulseCycles = max(0, tonePulseCycles)
		self.tonePulseCount = max(0, tonePulseCount)
		self.pulseSequence = pulseSequence
		self.signalEvents = signalEvents
		self.directSampleCycles = max(0, directSampleCycles)
		self.directUsedBitsInLastByte = min(max(directUsedBitsInLastByte, 1), 8)
		self.initialEarHigh = initialEarHigh
		self.pauseAfterBlockCycles = max(0, pauseAfterBlockCycles)
		self.supportsFastLoadTrap = supportsFastLoadTrap
	}

/// A data block at non-standard timings, from a TZX turbo or pure data
/// block. The traps never load it.
///
/// - Parameters:
///   - signalBytes: The bytes, flag and checksum included.
///   - timings: The pulse lengths.
///   - pauseAfterBlockCycles: The silence after the block.
///
/// - Returns: The block.
///
	static func turboDataBlock(
		signalBytes: [UInt8],
		timings: ZXTapeDataTimings,
		pauseAfterBlockCycles: Int
	) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .data,
			signalBytes: signalBytes,
			dataTimings: timings,
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

/// A tone with no pause after it.
///
/// - Parameters:
///   - pulseCycles: The length of each pulse. Less than 1 counts as 1.
///   - pulseCount: The number of pulses.
///
/// - Returns: The block.
///
	static func pureToneBlock(pulseCycles: Int, pulseCount: Int) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .tone,
			tonePulseCycles: max(1, pulseCycles),
			tonePulseCount: pulseCount,
			pauseAfterBlockCycles: 0
		)
	}

/// A sequence of pulses.
///
/// - Parameters:
///   - pulseCycles: The pulse lengths. Less than 1 counts as 1.
///   - pauseAfterBlockCycles: The silence after the block.
///
/// - Returns: The block.
///
	static func pulseSequenceBlock(pulseCycles: [Int], pauseAfterBlockCycles: Int = 0) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .pulseSequence,
			pulseSequence: pulseCycles.map { max(1, $0) },
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

/// A sequence of level changes and waits.
///
/// - Parameters:
///   - events: The steps. Those with no wait are dropped.
///   - pauseAfterBlockCycles: The silence after the block.
///
/// - Returns: The block.
///
	package static func eventSequenceBlock(events: [ZXTapeSignalEvent], pauseAfterBlockCycles: Int = 0) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .eventSequence,
			signalEvents: events.filter { $0.cycles > 0 },
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

/// A direct recording.
///
/// - Parameters:
///   - samples: The samples, one bit each, most significant first.
///   - sampleCycles: The T-states each sample lasts. Less than 1 counts as 1.
///   - usedBitsInLastByte: How many bits of the last byte are samples.
///   - pauseAfterBlockCycles: The silence after the block.
///
/// - Returns: The block.
///
	static func directRecordingBlock(
		samples: [UInt8],
		sampleCycles: Int,
		usedBitsInLastByte: Int,
		pauseAfterBlockCycles: Int
	) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .directRecording,
			signalBytes: samples,
			directSampleCycles: max(1, sampleCycles),
			directUsedBitsInLastByte: usedBitsInLastByte,
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

/// Silence.
///
/// - Parameters:
///   - cycles: How long, in T-states.
///
/// - Returns: The block.
///
	static func pauseBlock(cycles: Int) -> ZXTapeBlock {
		ZXTapeBlock(signalKind: .pause, pauseAfterBlockCycles: cycles)
	}

// Whether the block carries a flag byte, payload and checksum.
//
	private var hasLoaderFields: Bool {
		signalKind == .data && signalBytes.count >= 2
	}

/// The flag byte: 0 for a header, 255 for data. 0 if the block isn't data.
///
	public var flag: UInt8 {
		hasLoaderFields ? signalBytes[0] : 0
	}

/// The bytes between the flag and the checksum. Empty if the block isn't
/// data.
///
	public var payload: ArraySlice<UInt8> {
		hasLoaderFields ? signalBytes[1..<(signalBytes.count - 1)] : []
	}

/// The checksum byte. 0 if the block isn't data.
///
	public var checksum: UInt8 {
		hasLoaderFields ? signalBytes[signalBytes.count - 1] : 0
	}

/// Whether a standard data block's checksum matches its flag and payload.
///
	public var isChecksumValid: Bool {
		supportsFastLoadTrap && Self.checksum(flag: flag, payload: payload) == checksum
	}

/// Whether the tape traps can load the block straight into memory.
///
	public var isFastLoadTrapCompatible: Bool {
		supportsFastLoadTrap && signalKind == .data && !signalBytes.isEmpty
	}

/// The bytes a TAP file stores for the block (flag, payload, checksum), or
/// `nil` if a TAP file can't hold it.
///
	public var tapPayloadBytes: [UInt8]? {
		isFastLoadTrapCompatible ? signalBytes : nil
	}

/// The same block, starting at another level.
///
/// - Parameters:
///   - level: The level to start at, or `nil` to carry on from the last
///   block's.
///
/// - Returns: The block.
///
	func withInitialEarHigh(_ level: Bool?) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: signalKind,
			signalBytes: signalBytes,
			dataTimings: dataTimings,
			tonePulseCycles: tonePulseCycles,
			tonePulseCount: tonePulseCount,
			pulseSequence: pulseSequence,
			signalEvents: signalEvents,
			directSampleCycles: directSampleCycles,
			directUsedBitsInLastByte: directUsedBitsInLastByte,
			initialEarHigh: level,
			pauseAfterBlockCycles: pauseAfterBlockCycles,
			supportsFastLoadTrap: supportsFastLoadTrap
		)
	}

/// The block as the signal the machine's tape player sends.
///
	public var signal: ZXTapeSignal {
		let body: ZXTapeSignal.Body
		switch signalKind {
			case .data:
				if let dataTimings, !signalBytes.isEmpty {
					body = .data(bytes: signalBytes, timings: dataTimings)
				}
				else {
					body = .silence
				}
			case .tone:
				body = .tone(pulseCycles: tonePulseCycles, pulseCount: tonePulseCount)
			case .pulseSequence:
				body = .pulses(pulseSequence)
			case .eventSequence:
				body = .events(signalEvents)
			case .pause:
				body = .silence
			case .directRecording:
				body = .directRecording(
					samples: signalBytes,
					usedBitsInLastByte: directUsedBitsInLastByte,
					sampleCycles: directSampleCycles
				)
		}
		return ZXTapeSignal(body: body, pauseCycles: pauseAfterBlockCycles, initialEarHigh: initialEarHigh)
	}

/// The number of samples in a direct recording. 0 for other kinds.
///
	package var directSampleCount: Int {
		guard signalKind == .directRecording, !signalBytes.isEmpty else {
			return 0
		}
		return ((signalBytes.count - 1) * 8) + directUsedBitsInLastByte
	}

/// Converts a TZX pause into T-states at 3.5 MHz.
///
/// - Parameters:
///   - milliseconds: The pause. Negative counts as 0.
///
/// - Returns: The pause in T-states.
///
	static func pauseCycles(milliseconds: Int) -> Int {
		max(0, milliseconds) * cyclesPerMillisecond
	}

/// The checksum the ROM's saver writes: the XOR of the flag and payload.
///
/// - Parameters:
///   - flag: The flag byte.
///   - payload: The payload.
///
/// - Returns: The checksum.
///
	package static func checksum(flag: UInt8, payload: ArraySlice<UInt8>) -> UInt8 {
		var value = flag
		for byte in payload {
			value ^= byte
		}
		return value
	}

/// The ROM's timings for a block: headers (flag 0) get the long pilot tone.
///
/// - Parameters:
///   - flag: The block's flag byte.
///
/// - Returns: The timings.
///
	package static func standardDataTimings(forFlag flag: UInt8) -> ZXTapeDataTimings {
		ZXTapeDataTimings(
			pilotPulseCycles: standardPilotPulseCycles,
			pilotPulseCount: flag == 0x00 ? headerPilotPulseCount : dataPilotPulseCount,
			syncFirstPulseCycles: standardSyncFirstPulseCycles,
			syncSecondPulseCycles: standardSyncSecondPulseCycles,
			zeroBitPulseCycles: standardZeroBitPulseCycles,
			oneBitPulseCycles: standardOneBitPulseCycles,
			usedBitsInLastByte: 8
		)
	}
}
