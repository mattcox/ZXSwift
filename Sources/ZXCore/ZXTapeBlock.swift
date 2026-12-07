//
//  ZXTapeBlock.swift
//  ZXCore
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// What kind of signal a tape block plays.
public enum ZXTapeSignalKind: UInt8, Equatable, Sendable {
	case data
	case tone
	case pulseSequence
	case eventSequence
	case pause
	case directRecording
}

/// One block of a tape: what it plays, and for a data block, the bytes the
/// ROM's loader would read from it.
///
/// A data block's bytes are held once, in ``signalBytes``: the flag byte,
/// the payload, then the checksum. ``flag``, ``payload`` and ``checksum``
/// are views of them.
public struct ZXTapeBlock: Equatable, Sendable {
	private static let headerPilotPulseCount = 8_063
	private static let dataPilotPulseCount = 3_223
	private static let standardPilotPulseCycles = 2_168
	private static let standardSyncFirstPulseCycles = 667
	private static let standardSyncSecondPulseCycles = 735
	private static let standardZeroBitPulseCycles = 855
	private static let standardOneBitPulseCycles = 1_710
	private static let cyclesPerMillisecond = 3_500

	public static let defaultPauseAfterBlockCycles = 3_500_000

	public let signalKind: ZXTapeSignalKind

	/// A data block's bytes as they go out on the tape, or a direct
	/// recording's samples. Empty for other kinds.
	public let signalBytes: [UInt8]
	public let dataTimings: ZXTapeDataTimings?
	public let tonePulseCycles: Int
	public let tonePulseCount: Int
	public let pulseSequence: [Int]
	public let signalEvents: [ZXTapeSignalEvent]
	public let directSampleCycles: Int
	public let directUsedBitsInLastByte: Int
	public let initialEarHigh: Bool?
	public let pauseAfterBlockCycles: Int

	/// Whether the ROM loader traps may load the block straight into memory:
	/// true for blocks at the ROM's standard timings.
	public let supportsFastLoadTrap: Bool

	/// A standard-speed data block, as in a TAP file.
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

	static func pureToneBlock(pulseCycles: Int, pulseCount: Int) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .tone,
			tonePulseCycles: max(1, pulseCycles),
			tonePulseCount: pulseCount,
			pauseAfterBlockCycles: 0
		)
	}

	static func pulseSequenceBlock(pulseCycles: [Int], pauseAfterBlockCycles: Int = 0) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .pulseSequence,
			pulseSequence: pulseCycles.map { max(1, $0) },
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

	package static func eventSequenceBlock(events: [ZXTapeSignalEvent], pauseAfterBlockCycles: Int = 0) -> ZXTapeBlock {
		ZXTapeBlock(
			signalKind: .eventSequence,
			signalEvents: events.filter { $0.cycles > 0 },
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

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

	static func pauseBlock(cycles: Int) -> ZXTapeBlock {
		ZXTapeBlock(signalKind: .pause, pauseAfterBlockCycles: cycles)
	}

	// MARK: The loader's view

	/// Whether the block carries a flag byte, payload and checksum.
	private var hasLoaderFields: Bool {
		signalKind == .data && signalBytes.count >= 2
	}

	/// The flag byte: 0 for a header, 255 for data. 0 if the block isn't data.
	public var flag: UInt8 {
		hasLoaderFields ? signalBytes[0] : 0
	}

	/// The bytes between the flag and the checksum. Empty if the block isn't
	/// data.
	public var payload: ArraySlice<UInt8> {
		hasLoaderFields ? signalBytes[1..<(signalBytes.count - 1)] : []
	}

	/// The checksum byte. 0 if the block isn't data.
	public var checksum: UInt8 {
		hasLoaderFields ? signalBytes[signalBytes.count - 1] : 0
	}

	public var isChecksumValid: Bool {
		supportsFastLoadTrap && Self.checksum(flag: flag, payload: payload) == checksum
	}

	public var isFastLoadTrapCompatible: Bool {
		supportsFastLoadTrap && signalKind == .data && !signalBytes.isEmpty
	}

	/// The bytes a TAP file stores for the block (flag, payload, checksum), or
	/// `nil` if a TAP file can't hold it.
	public var tapPayloadBytes: [UInt8]? {
		isFastLoadTrapCompatible ? signalBytes : nil
	}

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

	// MARK: The signal

	/// The block as the signal the machine's tape player sends.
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

	package var directSampleCount: Int {
		guard signalKind == .directRecording, !signalBytes.isEmpty else {
			return 0
		}
		return ((signalBytes.count - 1) * 8) + directUsedBitsInLastByte
	}

	static func pauseCycles(milliseconds: Int) -> Int {
		max(0, milliseconds) * cyclesPerMillisecond
	}

	/// The checksum the ROM's saver writes: the XOR of the flag and payload.
	package static func checksum(flag: UInt8, payload: ArraySlice<UInt8>) -> UInt8 {
		var value = flag
		for byte in payload {
			value ^= byte
		}
		return value
	}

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
