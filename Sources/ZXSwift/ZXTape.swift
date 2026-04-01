//
//  ZXTape.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import Foundation

public struct ZXTapeImage: Equatable, Sendable, Codable {
	private static let tzxSignature: [UInt8] = [0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A] // "ZXTape!\x1A"
	private static let tzxHeaderLength = 10

	public let blocks: [ZXTapeBlock]

	public init(blocks: [ZXTapeBlock]) {
		self.blocks = blocks
	}

	public init(data: Data) throws {
		if Self.isTZXData(data) {
			self.blocks = try Self.parseTZXBlocks(from: data)
			return
		}

		self.blocks = try Self.parseTAPBlocks(from: data)
	}

	public func encodedTAPData() -> Data {
		var output = Data()
		for block in blocks {
			guard let payload = block.tapPayloadBytes else {
				continue
			}
			let length = UInt16(payload.count)
			output.append(UInt8(length & 0xFF))
			output.append(UInt8((length >> 8) & 0xFF))
			output.append(payload)
		}
		return output
	}

	private static func isTZXData(_ data: Data) -> Bool {
		guard data.count >= tzxHeaderLength else {
			return false
		}
		return data.prefix(tzxSignature.count).elementsEqual(tzxSignature)
	}

	private static func parseTAPBlocks(from data: Data) throws -> [ZXTapeBlock] {
		var parsedBlocks: [ZXTapeBlock] = []
		parsedBlocks.reserveCapacity(32)

		var offset = 0
		while offset < data.count {
			guard (offset + 2) <= data.count else {
				throw ZXError.invalidTapeImage(reason: "Truncated TAP length field at byte \(offset).")
			}

			let blockLength = Int(data[offset]) | (Int(data[offset + 1]) << 8)
			offset += 2

			guard blockLength > 0 else {
				throw ZXError.invalidTapeImage(reason: "Encountered zero-length TAP block at byte \(offset - 2).")
			}

			guard (offset + blockLength) <= data.count else {
				throw ZXError.invalidTapeImage(
					reason: "TAP block at byte \(offset - 2) declares \(blockLength) bytes but file ended early."
				)
			}

			let blockBytes = data[offset..<(offset + blockLength)]
			offset += blockLength

			guard blockBytes.count >= 2 else {
				throw ZXError.invalidTapeImage(reason: "TAP block at byte \(offset - blockLength) is too short.")
			}

			let flag = blockBytes[blockBytes.startIndex]
			let checksum = blockBytes[blockBytes.index(before: blockBytes.endIndex)]
			let payloadRange = blockBytes.index(after: blockBytes.startIndex)..<blockBytes.index(before: blockBytes.endIndex)
			let payload = Data(blockBytes[payloadRange])

			parsedBlocks.append(
				ZXTapeBlock(
					flag: flag,
					payload: payload,
					checksum: checksum,
					pauseAfterBlockCycles: ZXTapeBlock.defaultPauseAfterBlockCycles
				)
			)
		}

		return parsedBlocks
	}

	private static func parseTZXBlocks(from data: Data) throws -> [ZXTapeBlock] {
		guard data.count >= tzxHeaderLength else {
			throw ZXError.invalidTapeImage(reason: "Truncated TZX header.")
		}

		var parsedBlocks: [ZXTapeBlock] = []
		parsedBlocks.reserveCapacity(64)

		var offset = tzxHeaderLength
		while offset < data.count {
			let blockStartOffset = offset
			let blockID = data[offset]
			offset += 1

			switch blockID {
				case 0x10:
					guard (offset + 4) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX standard-speed block header at byte \(blockStartOffset).")
					}

					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset))
					let blockLength = Int(readUInt16LE(from: data, at: offset + 2))
					offset += 4

					guard blockLength > 0 else {
						throw ZXError.invalidTapeImage(reason: "Encountered zero-length TZX block at byte \(blockStartOffset).")
					}

					guard (offset + blockLength) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let blockBytes = Data(data[offset..<(offset + blockLength)])
					offset += blockLength
					parsedBlocks.append(
						try parseStandardSpeedBlock(
							blockBytes: blockBytes,
							pauseMilliseconds: pauseMilliseconds,
							blockStartOffset: blockStartOffset
						)
					)

				case 0x11:
					guard (offset + 18) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX turbo-speed block header at byte \(blockStartOffset).")
					}

					let pilotPulseCycles = Int(readUInt16LE(from: data, at: offset + 0))
					let syncFirstPulseCycles = Int(readUInt16LE(from: data, at: offset + 2))
					let syncSecondPulseCycles = Int(readUInt16LE(from: data, at: offset + 4))
					let zeroBitPulseCycles = Int(readUInt16LE(from: data, at: offset + 6))
					let oneBitPulseCycles = Int(readUInt16LE(from: data, at: offset + 8))
					let pilotPulseCount = Int(readUInt16LE(from: data, at: offset + 10))
					let usedBitsInLastByte = Int(data[offset + 12])
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset + 13))
					let blockLength = Int(readUInt24LE(from: data, at: offset + 15))
					offset += 18

					guard blockLength > 0 else {
						throw ZXError.invalidTapeImage(reason: "Encountered zero-length TZX turbo block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX turbo block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let blockBytes = Data(data[offset..<(offset + blockLength)])
					offset += blockLength
					let timings = ZXTapeDataTimings(
						pilotPulseCycles: pilotPulseCycles,
						pilotPulseCount: pilotPulseCount,
						syncFirstPulseCycles: syncFirstPulseCycles,
						syncSecondPulseCycles: syncSecondPulseCycles,
						zeroBitPulseCycles: zeroBitPulseCycles,
						oneBitPulseCycles: oneBitPulseCycles,
						usedBitsInLastByte: usedBitsInLastByte == 0 ? 8 : usedBitsInLastByte
					)
					parsedBlocks.append(
						.turboDataBlock(
							signalBytes: blockBytes,
							timings: timings,
							pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
						)
					)

				case 0x12:
					guard (offset + 4) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX pure-tone block at byte \(blockStartOffset).")
					}
					let pulseCycles = Int(readUInt16LE(from: data, at: offset))
					let pulseCount = Int(readUInt16LE(from: data, at: offset + 2))
					offset += 4
					parsedBlocks.append(.pureToneBlock(pulseCycles: pulseCycles, pulseCount: pulseCount))

				case 0x13:
					guard offset < data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX pulse-sequence block at byte \(blockStartOffset).")
					}
					let pulseCount = Int(data[offset])
					offset += 1
					guard (offset + (pulseCount * 2)) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX pulse sequence at byte \(blockStartOffset) is truncated (expected \(pulseCount) pulses)."
						)
					}
					var pulses: [Int] = []
					pulses.reserveCapacity(pulseCount)
					for _ in 0..<pulseCount {
						pulses.append(Int(readUInt16LE(from: data, at: offset)))
						offset += 2
					}
					parsedBlocks.append(.pulseSequenceBlock(pulseCycles: pulses))

				case 0x14:
					guard (offset + 10) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX pure-data block header at byte \(blockStartOffset).")
					}

					let zeroBitPulseCycles = Int(readUInt16LE(from: data, at: offset + 0))
					let oneBitPulseCycles = Int(readUInt16LE(from: data, at: offset + 2))
					let usedBitsInLastByte = Int(data[offset + 4])
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset + 5))
					let blockLength = Int(readUInt24LE(from: data, at: offset + 7))
					offset += 10

					guard blockLength > 0 else {
						throw ZXError.invalidTapeImage(reason: "Encountered zero-length TZX pure-data block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX pure-data block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let blockBytes = Data(data[offset..<(offset + blockLength)])
					offset += blockLength
					let timings = ZXTapeDataTimings(
						pilotPulseCycles: 0,
						pilotPulseCount: 0,
						syncFirstPulseCycles: 0,
						syncSecondPulseCycles: 0,
						zeroBitPulseCycles: zeroBitPulseCycles,
						oneBitPulseCycles: oneBitPulseCycles,
						usedBitsInLastByte: usedBitsInLastByte == 0 ? 8 : usedBitsInLastByte
					)
					parsedBlocks.append(
						.turboDataBlock(
							signalBytes: blockBytes,
							timings: timings,
							pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
						)
					)

				case 0x20:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX pause block at byte \(blockStartOffset).")
					}
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					let pauseCycles = pauseMilliseconds == 0 ? 0 : ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
					parsedBlocks.append(.pauseBlock(cycles: pauseCycles))

				// Metadata blocks we can safely ignore for playback.
				case 0x21:
					guard offset < data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX group-start block at byte \(blockStartOffset).")
					}
					let textLength = Int(data[offset])
					offset += 1
					guard (offset + textLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX group-start text at byte \(blockStartOffset).")
					}
					offset += textLength

				case 0x22:
					break

				case 0x2A:
					guard (offset + 4) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX stop-if-48k block at byte \(blockStartOffset).")
					}
					offset += 4

				case 0x28:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX select block at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + payloadLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX select payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x30:
					guard offset < data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX text block at byte \(blockStartOffset).")
					}
					let textLength = Int(data[offset])
					offset += 1
					guard (offset + textLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX text payload at byte \(blockStartOffset).")
					}
					offset += textLength

				case 0x31:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX message block at byte \(blockStartOffset).")
					}
					let textLength = Int(data[offset + 1])
					offset += 2
					guard (offset + textLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX message payload at byte \(blockStartOffset).")
					}
					offset += textLength

				case 0x32:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX archive-info block at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + payloadLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX archive-info payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x33:
					guard offset < data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX hardware-type block at byte \(blockStartOffset).")
					}
					let machineCount = Int(data[offset])
					offset += 1
					let payloadLength = machineCount * 3
					guard (offset + payloadLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX hardware-type payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x35:
					guard (offset + 20) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX custom-info block header at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt32LE(from: data, at: offset + 16))
					offset += 20
					guard (offset + payloadLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX custom-info payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x5A:
					guard (offset + 9) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX glue block at byte \(blockStartOffset).")
					}
					offset += 9

				// Control-flow blocks need explicit support to avoid incorrect sequencing.
				case 0x23, 0x24, 0x25, 0x26, 0x27:
					throw ZXError.invalidTapeImage(
						reason: "Unsupported TZX control-flow block id \(String(format: "0x%02X", blockID)) at byte \(blockStartOffset)."
					)

				default:
					throw ZXError.invalidTapeImage(
						reason: "Unsupported TZX block id \(String(format: "0x%02X", blockID)) at byte \(blockStartOffset)."
					)
			}
		}

		return parsedBlocks
	}

	private static func parseStandardSpeedBlock(
		blockBytes: Data,
		pauseMilliseconds: Int,
		blockStartOffset: Int
	) throws -> ZXTapeBlock {
		guard blockBytes.count >= 2 else {
			throw ZXError.invalidTapeImage(reason: "TZX standard-speed block at byte \(blockStartOffset) is too short.")
		}

		let flag = blockBytes[blockBytes.startIndex]
		let checksum = blockBytes[blockBytes.index(before: blockBytes.endIndex)]
		let payloadRange = blockBytes.index(after: blockBytes.startIndex)..<blockBytes.index(before: blockBytes.endIndex)
		let payload = Data(blockBytes[payloadRange])
		return ZXTapeBlock(
			flag: flag,
			payload: payload,
			checksum: checksum,
			pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
		)
	}

	private static func readUInt16LE(from data: Data, at offset: Int) -> UInt16 {
		UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
	}

	private static func readUInt24LE(from data: Data, at offset: Int) -> UInt32 {
		UInt32(data[offset])
			| (UInt32(data[offset + 1]) << 8)
			| (UInt32(data[offset + 2]) << 16)
	}

	private static func readUInt32LE(from data: Data, at offset: Int) -> UInt32 {
		UInt32(data[offset])
			| (UInt32(data[offset + 1]) << 8)
			| (UInt32(data[offset + 2]) << 16)
			| (UInt32(data[offset + 3]) << 24)
	}
}

public struct ZXTapeDataTimings: Equatable, Sendable, Codable {
	public let pilotPulseCycles: Int
	public let pilotPulseCount: Int
	public let syncFirstPulseCycles: Int
	public let syncSecondPulseCycles: Int
	public let zeroBitPulseCycles: Int
	public let oneBitPulseCycles: Int
	public let usedBitsInLastByte: Int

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

public enum ZXTapeSignalKind: String, Equatable, Sendable, Codable {
	case data
	case tone
	case pulseSequence
	case pause
}

public struct ZXTapeBlock: Equatable, Sendable, Codable {
	private static let headerPilotPulseCount = 8_063
	private static let dataPilotPulseCount = 3_223
	private static let standardPilotPulseCycles = 2_168
	private static let standardSyncFirstPulseCycles = 667
	private static let standardSyncSecondPulseCycles = 735
	private static let standardZeroBitPulseCycles = 855
	private static let standardOneBitPulseCycles = 1_710
	private static let cyclesPerMillisecond = 3_500

	public static let defaultPauseAfterBlockCycles = 3_500_000

	public let flag: UInt8
	public let payload: Data
	public let checksum: UInt8
	public let signalKind: ZXTapeSignalKind
	public let signalBytes: Data
	public let dataTimings: ZXTapeDataTimings?
	public let tonePulseCycles: Int
	public let tonePulseCount: Int
	public let pulseSequence: [Int]
	public let pauseAfterBlockCycles: Int
	public let supportsFastLoadTrap: Bool

	enum CodingKeys: String, CodingKey {
		case flag
		case payload
		case checksum
		case signalKind
		case signalBytes
		case dataTimings
		case tonePulseCycles
		case tonePulseCount
		case pulseSequence
		case pauseAfterBlockCycles
		case supportsFastLoadTrap
	}

	public init(
		flag: UInt8,
		payload: Data,
		checksum: UInt8,
		pauseAfterBlockCycles: Int = defaultPauseAfterBlockCycles
	) {
		let encodedBytes = Self.makeSignalBytes(flag: flag, payload: payload, checksum: checksum)
		self.flag = flag
		self.payload = payload
		self.checksum = checksum
		self.signalKind = .data
		self.signalBytes = encodedBytes
		self.dataTimings = Self.standardDataTimings(forFlag: flag)
		self.tonePulseCycles = 0
		self.tonePulseCount = 0
		self.pulseSequence = []
		self.pauseAfterBlockCycles = max(0, pauseAfterBlockCycles)
		self.supportsFastLoadTrap = true
	}

	init(flag: UInt8, payload: Data, pauseAfterBlockCycles: Int = defaultPauseAfterBlockCycles) {
		self.init(
			flag: flag,
			payload: payload,
			checksum: Self.calculateChecksum(flag: flag, payload: payload),
			pauseAfterBlockCycles: pauseAfterBlockCycles
		)
	}

	static func turboDataBlock(
		signalBytes: Data,
		timings: ZXTapeDataTimings,
		pauseAfterBlockCycles: Int
	) -> ZXTapeBlock {
		let decoded = decodeFastLoadFields(from: signalBytes)
		return ZXTapeBlock(
			flag: decoded?.flag ?? 0x00,
			payload: decoded?.payload ?? Data(),
			checksum: decoded?.checksum ?? 0x00,
			signalKind: .data,
			signalBytes: signalBytes,
			dataTimings: timings,
			tonePulseCycles: 0,
			tonePulseCount: 0,
			pulseSequence: [],
			pauseAfterBlockCycles: max(0, pauseAfterBlockCycles),
			supportsFastLoadTrap: false
		)
	}

	static func pureToneBlock(pulseCycles: Int, pulseCount: Int) -> ZXTapeBlock {
		ZXTapeBlock(
			flag: 0x00,
			payload: Data(),
			checksum: 0x00,
			signalKind: .tone,
			signalBytes: Data(),
			dataTimings: nil,
			tonePulseCycles: max(1, pulseCycles),
			tonePulseCount: max(0, pulseCount),
			pulseSequence: [],
			pauseAfterBlockCycles: 0,
			supportsFastLoadTrap: false
		)
	}

	static func pulseSequenceBlock(pulseCycles: [Int], pauseAfterBlockCycles: Int = 0) -> ZXTapeBlock {
		ZXTapeBlock(
			flag: 0x00,
			payload: Data(),
			checksum: 0x00,
			signalKind: .pulseSequence,
			signalBytes: Data(),
			dataTimings: nil,
			tonePulseCycles: 0,
			tonePulseCount: 0,
			pulseSequence: pulseCycles.map { max(1, $0) },
			pauseAfterBlockCycles: max(0, pauseAfterBlockCycles),
			supportsFastLoadTrap: false
		)
	}

	static func pauseBlock(cycles: Int) -> ZXTapeBlock {
		ZXTapeBlock(
			flag: 0x00,
			payload: Data(),
			checksum: 0x00,
			signalKind: .pause,
			signalBytes: Data(),
			dataTimings: nil,
			tonePulseCycles: 0,
			tonePulseCount: 0,
			pulseSequence: [],
			pauseAfterBlockCycles: max(0, cycles),
			supportsFastLoadTrap: false
		)
	}

	private init(
		flag: UInt8,
		payload: Data,
		checksum: UInt8,
		signalKind: ZXTapeSignalKind,
		signalBytes: Data,
		dataTimings: ZXTapeDataTimings?,
		tonePulseCycles: Int,
		tonePulseCount: Int,
		pulseSequence: [Int],
		pauseAfterBlockCycles: Int,
		supportsFastLoadTrap: Bool
	) {
		self.flag = flag
		self.payload = payload
		self.checksum = checksum
		self.signalKind = signalKind
		self.signalBytes = signalBytes
		self.dataTimings = dataTimings
		self.tonePulseCycles = max(0, tonePulseCycles)
		self.tonePulseCount = max(0, tonePulseCount)
		self.pulseSequence = pulseSequence
		self.pauseAfterBlockCycles = max(0, pauseAfterBlockCycles)
		self.supportsFastLoadTrap = supportsFastLoadTrap
	}

	var isChecksumValid: Bool {
		guard supportsFastLoadTrap else {
			return false
		}
		return Self.calculateChecksum(flag: flag, payload: payload) == checksum
	}

	var isFastLoadTrapCompatible: Bool {
		supportsFastLoadTrap && signalKind == .data && !signalBytes.isEmpty
	}

	func encodedPayloadBytes() -> Data {
		signalKind == .data ? signalBytes : Data()
	}

	var tapPayloadBytes: Data? {
		guard isFastLoadTrapCompatible else {
			return nil
		}
		return encodedPayloadBytes()
	}

	static func pauseCycles(milliseconds: Int) -> Int {
		max(0, milliseconds) * cyclesPerMillisecond
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)

		let decodedFlag = try container.decodeIfPresent(UInt8.self, forKey: .flag) ?? 0x00
		let decodedPayload = try container.decodeIfPresent(Data.self, forKey: .payload) ?? Data()
		let decodedChecksum = try container.decodeIfPresent(UInt8.self, forKey: .checksum)
			?? Self.calculateChecksum(flag: decodedFlag, payload: decodedPayload)
		let decodedSignalKind = try container.decodeIfPresent(ZXTapeSignalKind.self, forKey: .signalKind) ?? .data
		let decodedSignalBytes = try container.decodeIfPresent(Data.self, forKey: .signalBytes)
			?? Self.makeSignalBytes(flag: decodedFlag, payload: decodedPayload, checksum: decodedChecksum)
		let decodedDataTimings = try container.decodeIfPresent(ZXTapeDataTimings.self, forKey: .dataTimings)
			?? (decodedSignalKind == .data ? Self.standardDataTimings(forFlag: decodedFlag) : nil)
		let decodedTonePulseCycles = try container.decodeIfPresent(Int.self, forKey: .tonePulseCycles) ?? 0
		let decodedTonePulseCount = try container.decodeIfPresent(Int.self, forKey: .tonePulseCount) ?? 0
		let decodedPulseSequence = try container.decodeIfPresent([Int].self, forKey: .pulseSequence) ?? []
		let decodedPauseAfterBlockCycles = try container.decodeIfPresent(Int.self, forKey: .pauseAfterBlockCycles)
			?? Self.defaultPauseAfterBlockCycles
		let decodedSupportsFastLoadTrap = try container.decodeIfPresent(Bool.self, forKey: .supportsFastLoadTrap)
			?? (decodedSignalKind == .data)

		self.init(
			flag: decodedFlag,
			payload: decodedPayload,
			checksum: decodedChecksum,
			signalKind: decodedSignalKind,
			signalBytes: decodedSignalBytes,
			dataTimings: decodedDataTimings,
			tonePulseCycles: decodedTonePulseCycles,
			tonePulseCount: decodedTonePulseCount,
			pulseSequence: decodedPulseSequence,
			pauseAfterBlockCycles: decodedPauseAfterBlockCycles,
			supportsFastLoadTrap: decodedSupportsFastLoadTrap
		)
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(flag, forKey: .flag)
		try container.encode(payload, forKey: .payload)
		try container.encode(checksum, forKey: .checksum)
		try container.encode(signalKind, forKey: .signalKind)
		try container.encode(signalBytes, forKey: .signalBytes)
		try container.encodeIfPresent(dataTimings, forKey: .dataTimings)
		try container.encode(tonePulseCycles, forKey: .tonePulseCycles)
		try container.encode(tonePulseCount, forKey: .tonePulseCount)
		try container.encode(pulseSequence, forKey: .pulseSequence)
		try container.encode(pauseAfterBlockCycles, forKey: .pauseAfterBlockCycles)
		try container.encode(supportsFastLoadTrap, forKey: .supportsFastLoadTrap)
	}

	private static func calculateChecksum(flag: UInt8, payload: Data) -> UInt8 {
		var value = flag
		for byte in payload {
			value ^= byte
		}
		return value
	}

	private static func makeSignalBytes(flag: UInt8, payload: Data, checksum: UInt8) -> Data {
		var bytes = Data([flag])
		bytes.append(payload)
		bytes.append(checksum)
		return bytes
	}

	private static func standardDataTimings(forFlag flag: UInt8) -> ZXTapeDataTimings {
		let pilotCount = flag == 0x00 ? Self.headerPilotPulseCount : Self.dataPilotPulseCount
		return ZXTapeDataTimings(
			pilotPulseCycles: Self.standardPilotPulseCycles,
			pilotPulseCount: pilotCount,
			syncFirstPulseCycles: Self.standardSyncFirstPulseCycles,
			syncSecondPulseCycles: Self.standardSyncSecondPulseCycles,
			zeroBitPulseCycles: Self.standardZeroBitPulseCycles,
			oneBitPulseCycles: Self.standardOneBitPulseCycles,
			usedBitsInLastByte: 8
		)
	}

	private static func decodeFastLoadFields(from signalBytes: Data) -> (flag: UInt8, payload: Data, checksum: UInt8)? {
		guard signalBytes.count >= 2 else {
			return nil
		}
		let flag = signalBytes[signalBytes.startIndex]
		let checksum = signalBytes[signalBytes.index(before: signalBytes.endIndex)]
		let payloadRange = signalBytes.index(after: signalBytes.startIndex)..<signalBytes.index(before: signalBytes.endIndex)
		let payload = Data(signalBytes[payloadRange])
		return (flag: flag, payload: payload, checksum: checksum)
	}
}

struct ZXTapeDeck {
	private var blocks: [ZXTapeBlock] = []
	private(set) var index: Int = 0

	var remainingBlocks: Int {
		max(0, blocks.count - index)
	}

	var currentBlock: ZXTapeBlock? {
		guard index < blocks.count else {
			return nil
		}
		return blocks[index]
	}

	mutating func insert(_ tape: ZXTapeImage) {
		blocks = tape.blocks
		index = 0
	}

	mutating func eject() {
		blocks = []
		index = 0
	}

	mutating func consumeNextBlock() -> ZXTapeBlock? {
		guard index < blocks.count else {
			return nil
		}

		let block = blocks[index]
		index += 1
		return block
	}

	mutating func append(flag: UInt8, payload: Data) {
		blocks.append(ZXTapeBlock(flag: flag, payload: payload))
	}

	func makeTapeImage() -> ZXTapeImage? {
		guard !blocks.isEmpty else {
			return nil
		}
		return ZXTapeImage(blocks: blocks)
	}

	struct Snapshot: Sendable, Codable {
		let blocks: [ZXTapeBlock]
		let index: Int
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(blocks: blocks, index: index)
	}

	mutating func restore(snapshot: Snapshot) throws {
		guard snapshot.index >= 0 && snapshot.index <= snapshot.blocks.count else {
			throw ZXError.invalidSnapshot(
				reason: "Tape deck index \(snapshot.index) is out of range for \(snapshot.blocks.count) blocks."
			)
		}
		blocks = snapshot.blocks
		index = snapshot.index
	}
}
