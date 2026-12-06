//
//  ZXTape.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import Foundation
#if canImport(Compression)
import Compression
#endif

public struct ZXTapeImage: Equatable, Sendable, Codable {
	private static let tzxSignature: [UInt8] = [0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A] // "ZXTape!\x1A"
	private static let tzxHeaderLength = 10

	public enum TZXSelectChoicePolicy: Equatable, Sendable, Codable {
		case firstOption
		case optionIndex(Int)
	}

	public struct TZXParsingOptions: Equatable, Sendable, Codable {
		public var stopTapeIf48K: Bool
		public var selectChoicePolicy: TZXSelectChoicePolicy

		public init(
			stopTapeIf48K: Bool = false,
			selectChoicePolicy: TZXSelectChoicePolicy = .firstOption
		) {
			self.stopTapeIf48K = stopTapeIf48K
			self.selectChoicePolicy = selectChoicePolicy
		}

		public static let `default` = TZXParsingOptions()
	}

	public let blocks: [ZXTapeBlock]

	public init(blocks: [ZXTapeBlock]) {
		self.blocks = blocks
	}

	public init(data: Data) throws {
		try self.init(data: data, tzxParsingOptions: .default)
	}

	public init(data: Data, tzxParsingOptions: TZXParsingOptions) throws {
		if Self.isTZXData(data) {
			self.blocks = try Self.parseTZXBlocks(from: data, options: tzxParsingOptions)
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

	private enum ParsedTZXEntry {
		case playable(ZXTapeBlock)
		case jump(relativeOffset: Int16)
		case loopStart(repetitions: Int)
		case loopEnd
		case callSequence(relativeOffsets: [Int16])
		case returnSequence
		case select(relativeOffsets: [Int16])
		case stopTapeIf48K
		case setSignalLevel(high: Bool)
	}

	private struct TZXLoopFrame {
		let bodyStartIndex: Int
		var remainingIterations: Int
	}

	private struct TZXCallFrame {
		let callEntryIndex: Int
		let returnIndex: Int
		let relativeOffsets: [Int16]
		var nextOffsetIndex: Int
	}

	private static func parseTZXBlocks(
		from data: Data,
		options: TZXParsingOptions
	) throws -> [ZXTapeBlock] {
		guard data.count >= tzxHeaderLength else {
			throw ZXError.invalidTapeImage(reason: "Truncated TZX header.")
		}

		var parsedEntries: [ParsedTZXEntry] = []
		parsedEntries.reserveCapacity(64)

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
					parsedEntries.append(
						.playable(
							try parseStandardSpeedBlock(
								blockBytes: blockBytes,
								pauseMilliseconds: pauseMilliseconds,
								blockStartOffset: blockStartOffset
							)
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
					parsedEntries.append(
						.playable(
							.turboDataBlock(
								signalBytes: blockBytes,
								timings: timings,
								pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
							)
						)
					)

				case 0x12:
					guard (offset + 4) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX pure-tone block at byte \(blockStartOffset).")
					}
					let pulseCycles = Int(readUInt16LE(from: data, at: offset))
					let pulseCount = Int(readUInt16LE(from: data, at: offset + 2))
					offset += 4
					parsedEntries.append(.playable(.pureToneBlock(pulseCycles: pulseCycles, pulseCount: pulseCount)))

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
					parsedEntries.append(.playable(.pulseSequenceBlock(pulseCycles: pulses)))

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
					parsedEntries.append(
						.playable(
							.turboDataBlock(
								signalBytes: blockBytes,
								timings: timings,
								pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
							)
						)
					)

				case 0x15:
					guard (offset + 8) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX direct-recording block header at byte \(blockStartOffset).")
					}
					let sampleCycles = Int(readUInt16LE(from: data, at: offset + 0))
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset + 2))
					let usedBitsInLastByte = Int(data[offset + 4])
					let blockLength = Int(readUInt24LE(from: data, at: offset + 5))
					offset += 8

					guard blockLength > 0 else {
						throw ZXError.invalidTapeImage(reason: "Encountered zero-length TZX direct-recording block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX direct-recording block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let samples = Data(data[offset..<(offset + blockLength)])
					offset += blockLength
					parsedEntries.append(
						.playable(
							.directRecordingBlock(
								samples: samples,
								sampleCycles: sampleCycles,
								usedBitsInLastByte: usedBitsInLastByte == 0 ? 8 : usedBitsInLastByte,
								pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
							)
						)
					)

				case 0x18:
					guard (offset + 4) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX CSW recording block header at byte \(blockStartOffset).")
					}

					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength > 0 else {
						throw ZXError.invalidTapeImage(reason: "Encountered zero-length TZX CSW recording block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX CSW recording block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let payload = Data(data[offset..<(offset + blockLength)])
					offset += blockLength
					parsedEntries.append(.playable(try parseCSWRecordingBlock(payload, blockStartOffset: blockStartOffset)))

				case 0x19:
					guard (offset + 4) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX generalized-data block header at byte \(blockStartOffset).")
					}

					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength > 0 else {
						throw ZXError.invalidTapeImage(reason: "Encountered zero-length TZX generalized-data block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX generalized-data block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let payload = Data(data[offset..<(offset + blockLength)])
					offset += blockLength
					parsedEntries.append(.playable(try parseGeneralizedDataBlock(payload, blockStartOffset: blockStartOffset)))

				case 0x20:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX pause block at byte \(blockStartOffset).")
					}
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					let pauseCycles = pauseMilliseconds == 0 ? 0 : ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
					parsedEntries.append(.playable(.pauseBlock(cycles: pauseCycles)))

				case 0x2B:
					guard (offset + 5) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX set-signal-level block at byte \(blockStartOffset).")
					}
					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength == 1 else {
						throw ZXError.invalidTapeImage(
							reason: "TZX set-signal-level block at byte \(blockStartOffset) has invalid length \(blockLength); expected 1."
						)
					}
					let rawLevel = data[offset]
					offset += 1
					guard rawLevel == 0x00 || rawLevel == 0x01 else {
						throw ZXError.invalidTapeImage(
							reason: "TZX set-signal-level block at byte \(blockStartOffset) has invalid level \(rawLevel); expected 0x00 or 0x01."
						)
					}
					parsedEntries.append(.setSignalLevel(high: rawLevel == 0x01))

				case 0x23:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX jump block at byte \(blockStartOffset).")
					}
					let relativeOffset = readInt16LE(from: data, at: offset)
					offset += 2
					parsedEntries.append(.jump(relativeOffset: relativeOffset))

				case 0x24:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX loop-start block at byte \(blockStartOffset).")
					}
					let rawRepetitions = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					let repetitions = rawRepetitions == 0 ? 65_536 : rawRepetitions
					parsedEntries.append(.loopStart(repetitions: repetitions))

				case 0x25:
					parsedEntries.append(.loopEnd)

				case 0x26:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX call-sequence block at byte \(blockStartOffset).")
					}
					let callCount = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + (callCount * 2)) <= data.count else {
						throw ZXError.invalidTapeImage(
							reason: "TZX call-sequence block at byte \(blockStartOffset) is truncated (expected \(callCount) calls)."
						)
					}
					var relativeOffsets: [Int16] = []
					relativeOffsets.reserveCapacity(callCount)
					for _ in 0..<callCount {
						relativeOffsets.append(readInt16LE(from: data, at: offset))
						offset += 2
					}
					parsedEntries.append(.callSequence(relativeOffsets: relativeOffsets))

				case 0x27:
					parsedEntries.append(.returnSequence)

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
					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength == 0 else {
						throw ZXError.invalidTapeImage(
							reason: "TZX stop-if-48k block at byte \(blockStartOffset) has invalid length \(blockLength); expected 0."
						)
					}
					parsedEntries.append(.stopTapeIf48K)

				case 0x28:
					guard (offset + 2) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX select block at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + payloadLength) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX select payload at byte \(blockStartOffset).")
					}
					let payload = Data(data[offset..<(offset + payloadLength)])
					offset += payloadLength
					let relativeOffsets = try parseSelectBlock(
						payload,
						blockStartOffset: blockStartOffset
					)
					parsedEntries.append(.select(relativeOffsets: relativeOffsets))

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

				case 0x34:
					guard (offset + 8) <= data.count else {
						throw ZXError.invalidTapeImage(reason: "Truncated TZX emulation-info block at byte \(blockStartOffset).")
					}
					offset += 8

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

				default:
					throw ZXError.invalidTapeImage(
						reason: "Unsupported TZX block id \(String(format: "0x%02X", blockID)) at byte \(blockStartOffset)."
					)
			}
		}

		return try resolveTZXPlayableBlocks(from: parsedEntries, options: options)
	}

	private static func resolveTZXPlayableBlocks(
		from entries: [ParsedTZXEntry],
		options: TZXParsingOptions
	) throws -> [ZXTapeBlock] {
		var resolved: [ZXTapeBlock] = []
		resolved.reserveCapacity(entries.count)

		var loopStack: [TZXLoopFrame] = []
		var callStack: [TZXCallFrame] = []
		var pendingSignalLevel: Bool?
		var programCounter = 0
		var steps = 0
		let maxSteps = max(100_000, entries.count * 20_000)

		while programCounter < entries.count {
			steps += 1
			if steps > maxSteps {
				throw ZXError.invalidTapeImage(
					reason: "Exceeded TZX control-flow step limit while resolving tape sequence (possible infinite loop)."
				)
			}

			switch entries[programCounter] {
				case .playable(let block):
					if let signalLevel = pendingSignalLevel {
						resolved.append(block.withInitialEarHigh(signalLevel))
						pendingSignalLevel = nil
					}
					else {
						resolved.append(block)
					}
					programCounter += 1

				case .jump(let relativeOffset):
					programCounter = try controlFlowTargetIndex(
						from: programCounter,
						relativeOffset: relativeOffset,
						entryCount: entries.count,
						allowsPastEnd: true
					)

				case .loopStart(let repetitions):
					loopStack.append(
						TZXLoopFrame(
							bodyStartIndex: programCounter + 1,
							remainingIterations: max(1, repetitions)
						)
					)
					programCounter += 1

				case .loopEnd:
					guard var frame = loopStack.last else {
						throw ZXError.invalidTapeImage(reason: "TZX loop-end block without matching loop-start.")
					}
					if frame.remainingIterations > 1 {
						frame.remainingIterations -= 1
						loopStack[loopStack.count - 1] = frame
						programCounter = frame.bodyStartIndex
					}
					else {
						loopStack.removeLast()
						programCounter += 1
					}

				case .callSequence(let relativeOffsets):
					guard !relativeOffsets.isEmpty else {
						programCounter += 1
						continue
					}
					callStack.append(
						TZXCallFrame(
							callEntryIndex: programCounter,
							returnIndex: programCounter + 1,
							relativeOffsets: relativeOffsets,
							nextOffsetIndex: 1
						)
					)
					programCounter = try controlFlowTargetIndex(
						from: programCounter,
						relativeOffset: relativeOffsets[0],
						entryCount: entries.count,
						allowsPastEnd: false
					)

				case .returnSequence:
					guard var frame = callStack.last else {
						throw ZXError.invalidTapeImage(reason: "TZX return block without an active call sequence.")
					}

					if frame.nextOffsetIndex < frame.relativeOffsets.count {
						let relativeOffset = frame.relativeOffsets[frame.nextOffsetIndex]
						frame.nextOffsetIndex += 1
						callStack[callStack.count - 1] = frame
						programCounter = try controlFlowTargetIndex(
							from: frame.callEntryIndex,
							relativeOffset: relativeOffset,
							entryCount: entries.count,
							allowsPastEnd: false
						)
					}
					else {
						callStack.removeLast()
						programCounter = frame.returnIndex
					}

				case .select(let relativeOffsets):
					guard let selectedOffset = try selectedSelectOffset(
						from: relativeOffsets,
						policy: options.selectChoicePolicy
					) else {
						programCounter += 1
						continue
					}
					programCounter = try controlFlowTargetIndex(
						from: programCounter,
						relativeOffset: selectedOffset,
						entryCount: entries.count,
						allowsPastEnd: false
					)

				case .stopTapeIf48K:
					if options.stopTapeIf48K {
						programCounter = entries.count
					}
					else {
						programCounter += 1
					}

				case .setSignalLevel(let high):
					pendingSignalLevel = high
					programCounter += 1
			}
		}

		guard callStack.isEmpty else {
			throw ZXError.invalidTapeImage(reason: "TZX ended with an unterminated call sequence.")
		}
		guard loopStack.isEmpty else {
			throw ZXError.invalidTapeImage(reason: "TZX ended with an unterminated loop block.")
		}

		return resolved
	}

	private static func controlFlowTargetIndex(
		from currentIndex: Int,
		relativeOffset: Int16,
		entryCount: Int,
		allowsPastEnd: Bool
	) throws -> Int {
		let targetIndex = currentIndex + 1 + Int(relativeOffset)
		let upperBound = allowsPastEnd ? entryCount : (entryCount - 1)
		guard targetIndex >= 0 && targetIndex <= upperBound else {
			throw ZXError.invalidTapeImage(
				reason: "TZX control-flow jump targeted entry \(targetIndex), which is outside 0...\(upperBound)."
			)
		}
		return targetIndex
	}

	private static func selectedSelectOffset(
		from relativeOffsets: [Int16],
		policy: TZXSelectChoicePolicy
	) throws -> Int16? {
		guard !relativeOffsets.isEmpty else {
			return nil
		}

		switch policy {
			case .firstOption:
				return relativeOffsets[0]

			case .optionIndex(let index):
				guard index >= 0 && index < relativeOffsets.count else {
					throw ZXError.invalidTapeImage(
						reason: "TZX select-choice policy requested option index \(index), but block only has \(relativeOffsets.count) option(s)."
					)
				}
				return relativeOffsets[index]
		}
	}

	private static func parseSelectBlock(
		_ payload: Data,
		blockStartOffset: Int
	) throws -> [Int16] {
		guard !payload.isEmpty else {
			return []
		}

		let optionCount = Int(payload[payload.startIndex])
		var offset = 1
		var relativeOffsets: [Int16] = []
		relativeOffsets.reserveCapacity(optionCount)

		for _ in 0..<optionCount {
			guard (offset + 3) <= payload.count else {
				throw ZXError.invalidTapeImage(
					reason: "Truncated TZX select option header at byte \(blockStartOffset)."
				)
			}
			let relativeOffset = readInt16LE(from: payload, at: offset)
			offset += 2
			let optionTextLength = Int(payload[offset])
			offset += 1
			guard (offset + optionTextLength) <= payload.count else {
				throw ZXError.invalidTapeImage(
					reason: "Truncated TZX select option text at byte \(blockStartOffset)."
				)
			}
			offset += optionTextLength
			relativeOffsets.append(relativeOffset)
		}

		guard offset == payload.count else {
			throw ZXError.invalidTapeImage(
				reason: "TZX select block at byte \(blockStartOffset) has \(payload.count - offset) trailing byte(s)."
			)
		}

		return relativeOffsets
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

	private static func parseCSWRecordingBlock(
		_ payload: Data,
		blockStartOffset: Int
	) throws -> ZXTapeBlock {
		guard payload.count >= 10 else {
			throw ZXError.invalidTapeImage(
				reason: "TZX CSW recording block at byte \(blockStartOffset) is too short."
			)
		}

		let pauseMilliseconds = Int(readUInt16LE(from: payload, at: 0))
		let sampleRate = Int(readUInt24LE(from: payload, at: 2))
		guard sampleRate > 0 else {
			throw ZXError.invalidTapeImage(
				reason: "TZX CSW recording block at byte \(blockStartOffset) has invalid sample rate \(sampleRate)."
			)
		}

		let compressionType = payload[5]
		let declaredPulseCount = Int(readUInt32LE(from: payload, at: 6))
		let pulseStream = Data(payload[10...])

		let sampleCounts: [Int]
		switch compressionType {
			case 0x01:
				sampleCounts = try decodeCSWRLEPulseCounts(pulseStream, blockStartOffset: blockStartOffset)
			case 0x02:
				sampleCounts = try decodeCSWZRLEPulseCounts(pulseStream, blockStartOffset: blockStartOffset)
			default:
				throw ZXError.invalidTapeImage(
					reason: "Unsupported TZX CSW compression type \(compressionType) at byte \(blockStartOffset)."
				)
		}

		if declaredPulseCount > 0 && sampleCounts.count != declaredPulseCount {
			throw ZXError.invalidTapeImage(
				reason: "TZX CSW pulse count mismatch at byte \(blockStartOffset): header=\(declaredPulseCount), decoded=\(sampleCounts.count)."
			)
		}

		let pulseCycles = sampleCounts.map { sampleCount in
			sampleCountToCycles(sampleCount, sampleRate: sampleRate)
		}
		return .pulseSequenceBlock(
			pulseCycles: pulseCycles,
			pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
		)
	}

	private struct TZXGeneralizedSymbol {
		let flags: UInt8
		let pulseCycles: [Int]
	}

	private enum TZXGeneralizedStartPolarity: Int {
		case opposite = 0
		case same = 1
		case forceLow = 2
		case forceHigh = 3

		init(flags: UInt8) {
			self = TZXGeneralizedStartPolarity(rawValue: Int(flags & 0x03)) ?? .opposite
		}
	}

	private static func parseGeneralizedDataBlock(
		_ payload: Data,
		blockStartOffset: Int
	) throws -> ZXTapeBlock {
		guard payload.count >= 14 else {
			throw ZXError.invalidTapeImage(
				reason: "TZX generalized-data block at byte \(blockStartOffset) is too short."
			)
		}

		let pauseMilliseconds = Int(readUInt16LE(from: payload, at: 0))
		let totalPilotSymbols = Int(readUInt32LE(from: payload, at: 2))
		let maxPilotPulsesPerSymbol = Int(payload[6])
		let rawPilotAlphabetCount = payload[7]
		let totalDataSymbols = Int(readUInt32LE(from: payload, at: 8))
		let maxDataPulsesPerSymbol = Int(payload[12])
		let rawDataAlphabetCount = payload[13]

		var offset = 14
		var signalEvents: [ZXTapeSignalEvent] = []
		signalEvents.reserveCapacity(4_096)
		let maxFlattenedEventCount = 16_000_000

		if totalPilotSymbols > 0 {
			guard maxPilotPulsesPerSymbol > 0 else {
				throw ZXError.invalidTapeImage(
					reason: "TZX generalized-data block at byte \(blockStartOffset) has pilot stream data but zero max pilot pulses."
				)
			}
			let pilotAlphabetCount = generalizedAlphabetCount(from: rawPilotAlphabetCount)
			let pilotSymbols = try parseGeneralizedSymbols(
				in: payload,
				offset: &offset,
				symbolCount: pilotAlphabetCount,
				maxPulsesPerSymbol: maxPilotPulsesPerSymbol,
				blockStartOffset: blockStartOffset,
				contextName: "pilot/sync"
			)

			for _ in 0..<totalPilotSymbols {
				guard (offset + 3) <= payload.count else {
					throw ZXError.invalidTapeImage(
						reason: "Truncated TZX generalized-data pilot stream at byte \(blockStartOffset)."
					)
				}
				let symbolIndex = Int(payload[offset])
				offset += 1
				let repetitions = Int(readUInt16LE(from: payload, at: offset))
				offset += 2
				guard symbolIndex >= 0 && symbolIndex < pilotSymbols.count else {
					throw ZXError.invalidTapeImage(
						reason: "TZX generalized-data pilot stream references invalid symbol \(symbolIndex) at byte \(blockStartOffset)."
					)
				}

				let symbol = pilotSymbols[symbolIndex]
				guard repetitions > 0 else {
					continue
				}
				for _ in 0..<repetitions {
					try appendGeneralizedSymbolEvents(
						symbol,
						into: &signalEvents,
						maxEventCount: maxFlattenedEventCount,
						blockStartOffset: blockStartOffset
					)
				}
			}
		}

		if totalDataSymbols > 0 {
			guard maxDataPulsesPerSymbol > 0 else {
				throw ZXError.invalidTapeImage(
					reason: "TZX generalized-data block at byte \(blockStartOffset) has data stream symbols but zero max data pulses."
				)
			}
			let dataAlphabetCount = generalizedAlphabetCount(from: rawDataAlphabetCount)
			let dataSymbols = try parseGeneralizedSymbols(
				in: payload,
				offset: &offset,
				symbolCount: dataAlphabetCount,
				maxPulsesPerSymbol: maxDataPulsesPerSymbol,
				blockStartOffset: blockStartOffset,
				contextName: "data"
			)

			let bitsPerSymbol = bitsPerGeneralizedSymbol(forAlphabetCount: dataAlphabetCount)
			let dataBitCountResult = bitsPerSymbol.multipliedReportingOverflow(by: totalDataSymbols)
			guard !dataBitCountResult.overflow else {
				throw ZXError.invalidTapeImage(
					reason: "TZX generalized-data block at byte \(blockStartOffset) has an overflowing data bit count."
				)
			}
			let dataBitCount = dataBitCountResult.partialValue
			let dataByteCountResult = dataBitCount.addingReportingOverflow(7)
			guard !dataByteCountResult.overflow else {
				throw ZXError.invalidTapeImage(
					reason: "TZX generalized-data block at byte \(blockStartOffset) has an overflowing data byte count."
				)
			}
			let dataByteCount = dataByteCountResult.partialValue / 8
			guard (offset + dataByteCount) <= payload.count else {
				throw ZXError.invalidTapeImage(
					reason: "Truncated TZX generalized-data stream at byte \(blockStartOffset)."
				)
			}

			let dataStream = Data(payload[offset..<(offset + dataByteCount)])
			offset += dataByteCount

			var bitOffset = 0
			for _ in 0..<totalDataSymbols {
				let symbolIndex = readGeneralizedSymbolIndex(
					from: dataStream,
					bitsPerSymbol: bitsPerSymbol,
					bitOffset: &bitOffset
				)
				guard symbolIndex >= 0 && symbolIndex < dataSymbols.count else {
					throw ZXError.invalidTapeImage(
						reason: "TZX generalized-data stream references invalid symbol \(symbolIndex) at byte \(blockStartOffset)."
					)
				}

				let symbol = dataSymbols[symbolIndex]
				try appendGeneralizedSymbolEvents(
					symbol,
					into: &signalEvents,
					maxEventCount: maxFlattenedEventCount,
					blockStartOffset: blockStartOffset
				)
			}
		}

		guard offset == payload.count else {
			throw ZXError.invalidTapeImage(
				reason: "TZX generalized-data block at byte \(blockStartOffset) has \(payload.count - offset) trailing byte(s)."
			)
		}

		return .eventSequenceBlock(
			events: signalEvents,
			pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
		)
	}

	private static func generalizedAlphabetCount(from rawValue: UInt8) -> Int {
		rawValue == 0 ? 256 : Int(rawValue)
	}

	private static func bitsPerGeneralizedSymbol(forAlphabetCount alphabetCount: Int) -> Int {
		guard alphabetCount > 1 else {
			return 0
		}
		var bits = 0
		var values = 1
		while values < alphabetCount {
			values <<= 1
			bits += 1
		}
		return bits
	}

	private static func parseGeneralizedSymbols(
		in payload: Data,
		offset: inout Int,
		symbolCount: Int,
		maxPulsesPerSymbol: Int,
		blockStartOffset: Int,
		contextName: String
	) throws -> [TZXGeneralizedSymbol] {
		guard symbolCount > 0 else {
			return []
		}
		guard maxPulsesPerSymbol > 0 else {
			return Array(repeating: TZXGeneralizedSymbol(flags: 0, pulseCycles: []), count: symbolCount)
		}

		let bytesPerSymbol = 1 + (2 * maxPulsesPerSymbol)
		let totalBytesResult = symbolCount.multipliedReportingOverflow(by: bytesPerSymbol)
		guard !totalBytesResult.overflow else {
			throw ZXError.invalidTapeImage(
				reason: "TZX generalized-data \(contextName) symbol table at byte \(blockStartOffset) has an invalid size."
			)
		}
		let totalBytes = totalBytesResult.partialValue
		guard (offset + totalBytes) <= payload.count else {
			throw ZXError.invalidTapeImage(
				reason: "Truncated TZX generalized-data \(contextName) symbol table at byte \(blockStartOffset)."
			)
		}

		var symbols: [TZXGeneralizedSymbol] = []
		symbols.reserveCapacity(symbolCount)

		for _ in 0..<symbolCount {
			let flags = payload[offset]
			offset += 1

			var pulseCycles: [Int] = []
			pulseCycles.reserveCapacity(maxPulsesPerSymbol)
			var reachedTerminator = false

			for _ in 0..<maxPulsesPerSymbol {
				let pulseCyclesValue = Int(readUInt16LE(from: payload, at: offset))
				offset += 2

				if pulseCyclesValue == 0 {
					reachedTerminator = true
					continue
				}

				if reachedTerminator {
					throw ZXError.invalidTapeImage(
						reason: "Invalid TZX generalized-data \(contextName) symbol at byte \(blockStartOffset): non-zero pulse after terminator."
					)
				}
				pulseCycles.append(pulseCyclesValue)
			}

			symbols.append(TZXGeneralizedSymbol(flags: flags, pulseCycles: pulseCycles))
		}

		return symbols
	}

	private static func readGeneralizedSymbolIndex(
		from data: Data,
		bitsPerSymbol: Int,
		bitOffset: inout Int
	) -> Int {
		guard bitsPerSymbol > 0 else {
			return 0
		}

		var index = 0
		for _ in 0..<bitsPerSymbol {
			let absoluteBit = bitOffset
			let byteIndex = absoluteBit / 8
			let bitIndex = 7 - (absoluteBit % 8)
			let bit = Int((data[data.startIndex + byteIndex] >> bitIndex) & 0x01)
			index = (index << 1) | bit
			bitOffset += 1
		}
		return index
	}

	private static func appendGeneralizedSymbolEvents(
		_ symbol: TZXGeneralizedSymbol,
		into allEvents: inout [ZXTapeSignalEvent],
		maxEventCount: Int,
		blockStartOffset: Int
	) throws {
		guard !symbol.pulseCycles.isEmpty else {
			return
		}

		let polarity = TZXGeneralizedStartPolarity(flags: symbol.flags)
		let startAction: ZXTapeSignalAction
		switch polarity {
			case .opposite:
				startAction = .toggle
			case .same:
				startAction = .keep
			case .forceLow:
				startAction = .forceLow
			case .forceHigh:
				startAction = .forceHigh
		}

		try appendGeneralizedEvent(
			action: startAction,
			cycles: symbol.pulseCycles[0],
			into: &allEvents,
			maxEventCount: maxEventCount,
			blockStartOffset: blockStartOffset
		)

		if symbol.pulseCycles.count > 1 {
			for pulseCycles in symbol.pulseCycles.dropFirst() {
				try appendGeneralizedEvent(
					action: .toggle,
					cycles: pulseCycles,
					into: &allEvents,
					maxEventCount: maxEventCount,
					blockStartOffset: blockStartOffset
				)
			}
		}
	}

	private static func appendGeneralizedEvent(
		action: ZXTapeSignalAction,
		cycles: Int,
		into events: inout [ZXTapeSignalEvent],
		maxEventCount: Int,
		blockStartOffset: Int
	) throws {
		guard cycles > 0 else {
			return
		}
		let nextCount = events.count + 1
		guard nextCount <= maxEventCount else {
			throw ZXError.invalidTapeImage(
				reason: "TZX generalized-data block at byte \(blockStartOffset) expands beyond \(maxEventCount) signal events."
			)
		}
		events.append(.init(action: action, cycles: cycles))
	}

	private static func decodeCSWRLEPulseCounts(
		_ stream: Data,
		blockStartOffset: Int
	) throws -> [Int] {
		var counts: [Int] = []
		counts.reserveCapacity(stream.count)

		var offset = 0
		while offset < stream.count {
			let value = stream[stream.startIndex + offset]
			offset += 1

			let count: Int
			if value != 0 {
				count = Int(value)
			}
			else {
				guard (offset + 4) <= stream.count else {
					throw ZXError.invalidTapeImage(
						reason: "Truncated TZX CSW extended pulse count at byte \(blockStartOffset)."
					)
				}
				let extendedCount = Int(readUInt32LE(from: stream, at: offset))
				offset += 4
				count = max(1, extendedCount)
			}
			counts.append(max(1, count))
		}

		return counts
	}

	private static func decodeCSWZRLEPulseCounts(
		_ stream: Data,
		blockStartOffset: Int
	) throws -> [Int] {
#if canImport(Compression)
		let decompressed = try decompressCSWZlibData(stream, blockStartOffset: blockStartOffset)
		return try decodeCSWRLEPulseCounts(decompressed, blockStartOffset: blockStartOffset)
#else
		throw ZXError.invalidTapeImage(
			reason: "TZX CSW Z-RLE compression is not supported on this platform (block at byte \(blockStartOffset))."
		)
#endif
	}

#if canImport(Compression)
	private static func decompressCSWZlibData(
		_ stream: Data,
		blockStartOffset: Int
	) throws -> Data {
		guard !stream.isEmpty else {
			return Data()
		}

		let sourceCount = stream.count
		var destinationCapacity = max(1_024, sourceCount * 4)
		let maxDestinationCapacity = 64 * 1_024 * 1_024

		while destinationCapacity <= maxDestinationCapacity {
			var destination = Data(count: destinationCapacity)
			let decompressedCount = destination.withUnsafeMutableBytes { destinationBuffer in
				stream.withUnsafeBytes { sourceBuffer in
					guard
						let destinationBase = destinationBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
						let sourceBase = sourceBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
					else {
						return 0
					}
					return compression_decode_buffer(
						destinationBase,
						destinationCapacity,
						sourceBase,
						sourceCount,
						nil,
						COMPRESSION_ZLIB
					)
				}
			}

			if decompressedCount > 0 {
				destination.count = decompressedCount
				return destination
			}

			destinationCapacity *= 2
		}

		throw ZXError.invalidTapeImage(
			reason: "Failed to decompress TZX CSW Z-RLE payload at byte \(blockStartOffset)."
		)
	}
#endif

	private static func sampleCountToCycles(_ sampleCount: Int, sampleRate: Int) -> Int {
		guard sampleCount > 0 else {
			return 1
		}
		let numerator = UInt64(sampleCount) * 3_500_000
		let divisor = UInt64(max(1, sampleRate))
		let rounded = (numerator + (divisor / 2)) / divisor
		return max(1, Int(rounded))
	}

	private static func readUInt16LE(from data: Data, at offset: Int) -> UInt16 {
		UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
	}

	private static func readInt16LE(from data: Data, at offset: Int) -> Int16 {
		Int16(bitPattern: readUInt16LE(from: data, at: offset))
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

public enum ZXTapeSignalAction: String, Equatable, Sendable, Codable {
	case keep
	case toggle
	case forceLow
	case forceHigh
}

public struct ZXTapeSignalEvent: Equatable, Sendable, Codable {
	public let action: ZXTapeSignalAction
	public let cycles: Int

	public init(action: ZXTapeSignalAction, cycles: Int) {
		self.action = action
		self.cycles = max(1, cycles)
	}
}

public enum ZXTapeSignalKind: String, Equatable, Sendable, Codable {
	case data
	case tone
	case pulseSequence
	case eventSequence
	case pause
	case directRecording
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
	public let signalEvents: [ZXTapeSignalEvent]
	public let directSampleCycles: Int
	public let directUsedBitsInLastByte: Int
	public let initialEarHigh: Bool?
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
		case signalEvents
		case directSampleCycles
		case directUsedBitsInLastByte
		case initialEarHigh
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
		self.signalEvents = []
		self.directSampleCycles = 0
		self.directUsedBitsInLastByte = 8
		self.initialEarHigh = nil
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
				signalEvents: [],
				directSampleCycles: 0,
				directUsedBitsInLastByte: 8,
				initialEarHigh: nil,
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
				signalEvents: [],
				directSampleCycles: 0,
				directUsedBitsInLastByte: 8,
				initialEarHigh: nil,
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
				signalEvents: [],
				directSampleCycles: 0,
				directUsedBitsInLastByte: 8,
				initialEarHigh: nil,
				pauseAfterBlockCycles: max(0, pauseAfterBlockCycles),
				supportsFastLoadTrap: false
			)
	}

	static func eventSequenceBlock(
		events: [ZXTapeSignalEvent],
		pauseAfterBlockCycles: Int = 0
	) -> ZXTapeBlock {
		ZXTapeBlock(
			flag: 0x00,
			payload: Data(),
			checksum: 0x00,
			signalKind: .eventSequence,
			signalBytes: Data(),
			dataTimings: nil,
			tonePulseCycles: 0,
			tonePulseCount: 0,
			pulseSequence: [],
			signalEvents: events.filter { $0.cycles > 0 },
			directSampleCycles: 0,
			directUsedBitsInLastByte: 8,
			initialEarHigh: nil,
			pauseAfterBlockCycles: max(0, pauseAfterBlockCycles),
			supportsFastLoadTrap: false
		)
	}

	static func directRecordingBlock(
		samples: Data,
		sampleCycles: Int,
		usedBitsInLastByte: Int,
		pauseAfterBlockCycles: Int
	) -> ZXTapeBlock {
		ZXTapeBlock(
			flag: 0x00,
			payload: Data(),
			checksum: 0x00,
			signalKind: .directRecording,
			signalBytes: samples,
			dataTimings: nil,
			tonePulseCycles: 0,
			tonePulseCount: 0,
			pulseSequence: [],
			signalEvents: [],
			directSampleCycles: max(1, sampleCycles),
			directUsedBitsInLastByte: min(max(usedBitsInLastByte, 1), 8),
			initialEarHigh: nil,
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
			signalEvents: [],
			directSampleCycles: 0,
			directUsedBitsInLastByte: 8,
			initialEarHigh: nil,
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
		signalEvents: [ZXTapeSignalEvent],
		directSampleCycles: Int,
		directUsedBitsInLastByte: Int,
		initialEarHigh: Bool?,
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
		self.signalEvents = signalEvents
		self.directSampleCycles = max(0, directSampleCycles)
		self.directUsedBitsInLastByte = min(max(directUsedBitsInLastByte, 1), 8)
		self.initialEarHigh = initialEarHigh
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

	func withInitialEarHigh(_ level: Bool?) -> ZXTapeBlock {
		ZXTapeBlock(
			flag: flag,
			payload: payload,
			checksum: checksum,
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

	var directSampleCount: Int {
		guard signalKind == .directRecording else {
			return 0
		}
		guard !signalBytes.isEmpty else {
			return 0
		}
		return ((signalBytes.count - 1) * 8) + directUsedBitsInLastByte
	}

	func directSampleLevel(at sampleIndex: Int) -> Bool? {
		guard signalKind == .directRecording else {
			return nil
		}
		guard sampleIndex >= 0 && sampleIndex < directSampleCount else {
			return nil
		}
		let byteIndex = sampleIndex / 8
		let bitIndex = sampleIndex % 8
		let byte = signalBytes[signalBytes.startIndex + byteIndex]
		let mask = UInt8(0x80 >> bitIndex)
		return (byte & mask) != 0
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
		let decodedSignalEvents = try container.decodeIfPresent([ZXTapeSignalEvent].self, forKey: .signalEvents) ?? []
		let decodedDirectSampleCycles = try container.decodeIfPresent(Int.self, forKey: .directSampleCycles) ?? 0
		let decodedDirectUsedBitsInLastByte = try container.decodeIfPresent(Int.self, forKey: .directUsedBitsInLastByte) ?? 8
		let decodedInitialEarHigh = try container.decodeIfPresent(Bool.self, forKey: .initialEarHigh)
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
			signalEvents: decodedSignalEvents,
			directSampleCycles: decodedDirectSampleCycles,
			directUsedBitsInLastByte: decodedDirectUsedBitsInLastByte,
			initialEarHigh: decodedInitialEarHigh,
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
		try container.encode(signalEvents, forKey: .signalEvents)
		try container.encode(directSampleCycles, forKey: .directSampleCycles)
		try container.encode(directUsedBitsInLastByte, forKey: .directUsedBitsInLastByte)
		try container.encodeIfPresent(initialEarHigh, forKey: .initialEarHigh)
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

	/// Changes whenever the deck's contents or position change, so callers can
	/// cheaply tell whether anything happened since they last looked.
	private(set) var revision: Int = 0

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
		revision &+= 1
	}

	mutating func eject() {
		blocks = []
		index = 0
		revision &+= 1
	}

	mutating func consumeNextBlock() -> ZXTapeBlock? {
		guard index < blocks.count else {
			return nil
		}

		let block = blocks[index]
		index += 1
		revision &+= 1
		return block
	}

	mutating func append(flag: UInt8, payload: Data) {
		blocks.append(ZXTapeBlock(flag: flag, payload: payload))
		revision &+= 1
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
		revision &+= 1
	}
}
