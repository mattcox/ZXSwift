//
//  ZXTapeImage.swift
//  ZXCore
//
//  Created by Matt Cox on 31/03/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// A tape file's blocks, parsed from a TAP or TZX file.
///
/// A TZX file's control blocks (loops, calls, jumps, selections) are
/// resolved as it is parsed, so ``blocks`` is the order the tape plays in.
///
public struct ZXTapeImage: Equatable, Sendable {
	private static let tzxSignature: [UInt8] = [0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A] // "ZXTape!\x1A"
	private static let tzxHeaderLength = 10

/// Which option a TZX select block takes. The emulator plays on unattended,
/// so it can't ask.
///
	public enum TZXSelectChoicePolicy: Equatable, Sendable {
/// The first option.
///
		case firstOption

/// The option at this index. Out of range is an error.
///
		case optionIndex(Int)
	}

/// How to resolve a TZX file's control blocks.
///
	public struct TZXParsingOptions: Equatable, Sendable {
/// Whether "stop the tape if in 48K mode" blocks end the tape.
///
		public var stopTapeIf48K: Bool

/// Which option select blocks take.
///
		public var selectChoicePolicy: TZXSelectChoicePolicy

/// Initialize a new set of options.
///
/// - Parameters:
///   - stopTapeIf48K: Whether "stop the tape if in 48K mode" blocks end
///   the tape.
///   - selectChoicePolicy: Which option select blocks take.
///
		public init(
			stopTapeIf48K: Bool = false,
			selectChoicePolicy: TZXSelectChoicePolicy = .firstOption
		) {
			self.stopTapeIf48K = stopTapeIf48K
			self.selectChoicePolicy = selectChoicePolicy
		}

/// Play on through "stop if 48K" blocks, and take the first option.
///
		public static let `default` = TZXParsingOptions()
	}

/// Decompresses zlib data, returning `nil` if it is invalid.
///
	public typealias Inflate = ([UInt8]) -> [UInt8]?

/// The blocks, in the order the tape plays them.
///
	public let blocks: [ZXTapeBlock]

/// Initialize a new tape image from blocks.
///
/// - Parameters:
///   - blocks: The blocks, in the order the tape plays them.
///
	public init(blocks: [ZXTapeBlock]) {
		self.blocks = blocks
	}

/// Parses a TAP or TZX file.
///
/// - Parameters:
///   - bytes: The whole file.
///   - tzxParsingOptions: How to resolve a TZX file's control blocks.
///   - inflate: Decompresses zlib data, for TZX CSW blocks that use it.
///   Without it, such a block is an error.
///
/// - Throws: ``ZXTapeError`` if the file can't be parsed.
///
	public init(
		bytes: [UInt8],
		tzxParsingOptions: TZXParsingOptions = .default,
		inflate: Inflate? = nil
	) throws(ZXTapeError) {
		if Self.isTZXData(bytes) {
			self.blocks = try Self.parseTZXBlocks(from: bytes, options: tzxParsingOptions, inflate: inflate)
		}
		else {
			self.blocks = try Self.parseTAPBlocks(from: bytes)
		}
	}

/// The blocks a TAP file can hold, as a TAP file. Blocks that only a TZX
/// file can describe are left out.
///
/// - Returns: The file.
///
	public func encodedTAPBytes() -> [UInt8] {
		var output: [UInt8] = []
		for block in blocks {
			guard let payload = block.tapPayloadBytes else {
				continue
			}
			let length = UInt16(payload.count)
			output.append(UInt8(length & 0xFF))
			output.append(UInt8((length >> 8) & 0xFF))
			output.append(contentsOf: payload)
		}
		return output
	}

// Whether a file starts with the TZX signature.
//
// - Parameters:
//   - data: The file.
//
// - Returns: Whether it is a TZX file.
//
	private static func isTZXData(_ data: [UInt8]) -> Bool {
		guard data.count >= tzxHeaderLength else {
			return false
		}
		return data.prefix(tzxSignature.count).elementsEqual(tzxSignature)
	}

// Parses a TAP file: each block is a 2-byte length, then the flag, payload
// and checksum.
//
// - Parameters:
//   - data: The file.
//
// - Returns: The blocks.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func parseTAPBlocks(from data: [UInt8]) throws(ZXTapeError) -> [ZXTapeBlock] {
		var parsedBlocks: [ZXTapeBlock] = []
		parsedBlocks.reserveCapacity(32)

		var offset = 0
		while offset < data.count {
			guard (offset + 2) <= data.count else {
				throw ZXTapeError(reason: "Truncated TAP length field at byte \(offset).")
			}

			let blockLength = Int(data[offset]) | (Int(data[offset + 1]) << 8)
			offset += 2

			guard blockLength > 0 else {
				throw ZXTapeError(reason: "Encountered zero-length TAP block at byte \(offset - 2).")
			}

			guard (offset + blockLength) <= data.count else {
				throw ZXTapeError(
					reason: "TAP block at byte \(offset - 2) declares \(blockLength) bytes but file ended early."
				)
			}

			let blockBytes = data[offset..<(offset + blockLength)]
			offset += blockLength

			guard blockBytes.count >= 2 else {
				throw ZXTapeError(reason: "TAP block at byte \(offset - blockLength) is too short.")
			}

			let flag = blockBytes[blockBytes.startIndex]
			let checksum = blockBytes[blockBytes.index(before: blockBytes.endIndex)]
			let payloadRange = blockBytes.index(after: blockBytes.startIndex)..<blockBytes.index(before: blockBytes.endIndex)
			let payload = Array(blockBytes[payloadRange])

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

// One TZX block as read, before the control blocks are followed.
//
	private enum ParsedTZXEntry {
/// A block that plays.
///
		case playable(ZXTapeBlock)

/// Jump to another block.
///
		case jump(relativeOffset: Int16)

/// Play the blocks up to the loop end this many times.
///
		case loopStart(repetitions: Int)

/// The end of a loop.
///
		case loopEnd

/// Play each of these blocks in turn, returning after each.
///
		case callSequence(relativeOffsets: [Int16])

/// Return from a call.
///
		case returnSequence

/// Let the user choose which block to play next.
///
		case select(relativeOffsets: [Int16])

/// Stop the tape on a 48K machine.
///
		case stopTapeIf48K

/// Set the level the next block starts at.
///
		case setSignalLevel(high: Bool)
	}

// A loop being played.
//
	private struct TZXLoopFrame {
/// The first block of the loop.
///
		let bodyStartIndex: Int

/// The times left to play it.
///
		var remainingIterations: Int
	}

// A call sequence being played.
//
	private struct TZXCallFrame {
/// The call block.
///
		let callEntryIndex: Int

/// The block after it, to go on to when the calls are done.
///
		let returnIndex: Int

/// The blocks to call, relative to the call block.
///
		let relativeOffsets: [Int16]

/// The next of them to call.
///
		var nextOffsetIndex: Int
	}

// Reads every block of a TZX file, then follows its control blocks.
//
// - Parameters:
//   - data: The file.
//   - options: How to resolve the control blocks.
//   - inflate: Decompresses zlib data, if the host can.
//
// - Returns: The blocks, in the order they play.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func parseTZXBlocks(
		from data: [UInt8],
		options: TZXParsingOptions,
		inflate: Inflate?
	) throws(ZXTapeError) -> [ZXTapeBlock] {
		guard data.count >= tzxHeaderLength else {
			throw ZXTapeError(reason: "Truncated TZX header.")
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
						throw ZXTapeError(reason: "Truncated TZX standard-speed block header at byte \(blockStartOffset).")
					}

					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset))
					let blockLength = Int(readUInt16LE(from: data, at: offset + 2))
					offset += 4

					guard blockLength > 0 else {
						throw ZXTapeError(reason: "Encountered zero-length TZX block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXTapeError(
							reason: "TZX block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let blockBytes = Array(data[offset..<(offset + blockLength)])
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
						throw ZXTapeError(reason: "Truncated TZX turbo-speed block header at byte \(blockStartOffset).")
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
						throw ZXTapeError(reason: "Encountered zero-length TZX turbo block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXTapeError(
							reason: "TZX turbo block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let blockBytes = Array(data[offset..<(offset + blockLength)])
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
						throw ZXTapeError(reason: "Truncated TZX pure-tone block at byte \(blockStartOffset).")
					}
					let pulseCycles = Int(readUInt16LE(from: data, at: offset))
					let pulseCount = Int(readUInt16LE(from: data, at: offset + 2))
					offset += 4
					parsedEntries.append(.playable(.pureToneBlock(pulseCycles: pulseCycles, pulseCount: pulseCount)))

				case 0x13:
					guard offset < data.count else {
						throw ZXTapeError(reason: "Truncated TZX pulse-sequence block at byte \(blockStartOffset).")
					}
					let pulseCount = Int(data[offset])
					offset += 1
					guard (offset + (pulseCount * 2)) <= data.count else {
						throw ZXTapeError(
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
						throw ZXTapeError(reason: "Truncated TZX pure-data block header at byte \(blockStartOffset).")
					}

					let zeroBitPulseCycles = Int(readUInt16LE(from: data, at: offset + 0))
					let oneBitPulseCycles = Int(readUInt16LE(from: data, at: offset + 2))
					let usedBitsInLastByte = Int(data[offset + 4])
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset + 5))
					let blockLength = Int(readUInt24LE(from: data, at: offset + 7))
					offset += 10

					guard blockLength > 0 else {
						throw ZXTapeError(reason: "Encountered zero-length TZX pure-data block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXTapeError(
							reason: "TZX pure-data block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let blockBytes = Array(data[offset..<(offset + blockLength)])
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
						throw ZXTapeError(reason: "Truncated TZX direct-recording block header at byte \(blockStartOffset).")
					}
					let sampleCycles = Int(readUInt16LE(from: data, at: offset + 0))
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset + 2))
					let usedBitsInLastByte = Int(data[offset + 4])
					let blockLength = Int(readUInt24LE(from: data, at: offset + 5))
					offset += 8

					guard blockLength > 0 else {
						throw ZXTapeError(reason: "Encountered zero-length TZX direct-recording block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXTapeError(
							reason: "TZX direct-recording block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let samples = Array(data[offset..<(offset + blockLength)])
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
						throw ZXTapeError(reason: "Truncated TZX CSW recording block header at byte \(blockStartOffset).")
					}

					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength > 0 else {
						throw ZXTapeError(reason: "Encountered zero-length TZX CSW recording block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXTapeError(
							reason: "TZX CSW recording block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let payload = Array(data[offset..<(offset + blockLength)])
					offset += blockLength
					parsedEntries.append(.playable(try parseCSWRecordingBlock(payload, blockStartOffset: blockStartOffset, inflate: inflate)))

				case 0x19:
					guard (offset + 4) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX generalized-data block header at byte \(blockStartOffset).")
					}

					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength > 0 else {
						throw ZXTapeError(reason: "Encountered zero-length TZX generalized-data block at byte \(blockStartOffset).")
					}
					guard (offset + blockLength) <= data.count else {
						throw ZXTapeError(
							reason: "TZX generalized-data block at byte \(blockStartOffset) declares \(blockLength) bytes but file ended early."
						)
					}

					let payload = Array(data[offset..<(offset + blockLength)])
					offset += blockLength
					parsedEntries.append(.playable(try parseGeneralizedDataBlock(payload, blockStartOffset: blockStartOffset)))

				case 0x20:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX pause block at byte \(blockStartOffset).")
					}
					let pauseMilliseconds = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					let pauseCycles = pauseMilliseconds == 0 ? 0 : ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
					parsedEntries.append(.playable(.pauseBlock(cycles: pauseCycles)))

				case 0x2B:
					guard (offset + 5) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX set-signal-level block at byte \(blockStartOffset).")
					}
					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength == 1 else {
						throw ZXTapeError(
							reason: "TZX set-signal-level block at byte \(blockStartOffset) has invalid length \(blockLength); expected 1."
						)
					}
					let rawLevel = data[offset]
					offset += 1
					guard rawLevel == 0x00 || rawLevel == 0x01 else {
						throw ZXTapeError(
							reason: "TZX set-signal-level block at byte \(blockStartOffset) has invalid level \(rawLevel); expected 0x00 or 0x01."
						)
					}
					parsedEntries.append(.setSignalLevel(high: rawLevel == 0x01))

				case 0x23:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX jump block at byte \(blockStartOffset).")
					}
					let relativeOffset = readInt16LE(from: data, at: offset)
					offset += 2
					parsedEntries.append(.jump(relativeOffset: relativeOffset))

				case 0x24:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX loop-start block at byte \(blockStartOffset).")
					}
					let rawRepetitions = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					let repetitions = rawRepetitions == 0 ? 65_536 : rawRepetitions
					parsedEntries.append(.loopStart(repetitions: repetitions))

				case 0x25:
					parsedEntries.append(.loopEnd)

				case 0x26:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX call-sequence block at byte \(blockStartOffset).")
					}
					let callCount = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + (callCount * 2)) <= data.count else {
						throw ZXTapeError(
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
				//
				case 0x21:
					guard offset < data.count else {
						throw ZXTapeError(reason: "Truncated TZX group-start block at byte \(blockStartOffset).")
					}
					let textLength = Int(data[offset])
					offset += 1
					guard (offset + textLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX group-start text at byte \(blockStartOffset).")
					}
					offset += textLength

				case 0x22:
					break

				case 0x2A:
					guard (offset + 4) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX stop-if-48k block at byte \(blockStartOffset).")
					}
					let blockLength = Int(readUInt32LE(from: data, at: offset))
					offset += 4
					guard blockLength == 0 else {
						throw ZXTapeError(
							reason: "TZX stop-if-48k block at byte \(blockStartOffset) has invalid length \(blockLength); expected 0."
						)
					}
					parsedEntries.append(.stopTapeIf48K)

				case 0x28:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX select block at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + payloadLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX select payload at byte \(blockStartOffset).")
					}
					let payload = Array(data[offset..<(offset + payloadLength)])
					offset += payloadLength
					let relativeOffsets = try parseSelectBlock(
						payload,
						blockStartOffset: blockStartOffset
					)
					parsedEntries.append(.select(relativeOffsets: relativeOffsets))

				case 0x30:
					guard offset < data.count else {
						throw ZXTapeError(reason: "Truncated TZX text block at byte \(blockStartOffset).")
					}
					let textLength = Int(data[offset])
					offset += 1
					guard (offset + textLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX text payload at byte \(blockStartOffset).")
					}
					offset += textLength

				case 0x31:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX message block at byte \(blockStartOffset).")
					}
					let textLength = Int(data[offset + 1])
					offset += 2
					guard (offset + textLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX message payload at byte \(blockStartOffset).")
					}
					offset += textLength

				case 0x32:
					guard (offset + 2) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX archive-info block at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt16LE(from: data, at: offset))
					offset += 2
					guard (offset + payloadLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX archive-info payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x33:
					guard offset < data.count else {
						throw ZXTapeError(reason: "Truncated TZX hardware-type block at byte \(blockStartOffset).")
					}
					let machineCount = Int(data[offset])
					offset += 1
					let payloadLength = machineCount * 3
					guard (offset + payloadLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX hardware-type payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x34:
					guard (offset + 8) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX emulation-info block at byte \(blockStartOffset).")
					}
					offset += 8

				case 0x35:
					guard (offset + 20) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX custom-info block header at byte \(blockStartOffset).")
					}
					let payloadLength = Int(readUInt32LE(from: data, at: offset + 16))
					offset += 20
					guard (offset + payloadLength) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX custom-info payload at byte \(blockStartOffset).")
					}
					offset += payloadLength

				case 0x5A:
					guard (offset + 9) <= data.count else {
						throw ZXTapeError(reason: "Truncated TZX glue block at byte \(blockStartOffset).")
					}
					offset += 9

				default:
					throw ZXTapeError(
						reason: "Unsupported TZX block id 0x\(hexByte(blockID)) at byte \(blockStartOffset)."
					)
			}
		}

		return try resolveTZXPlayableBlocks(from: parsedEntries, options: options)
	}

// Follows a TZX file's jumps, loops, calls and selections to give the
// blocks in the order they play. Stops with an error if it runs for too
// long, which only a file that loops forever does.
//
// - Parameters:
//   - entries: The blocks as read.
//   - options: How to resolve the control blocks.
//
// - Returns: The blocks, in the order they play.
//
// - Throws: ``ZXTapeError`` if a jump goes out of range, or the file loops for
// too long.
//
	private static func resolveTZXPlayableBlocks(
		from entries: [ParsedTZXEntry],
		options: TZXParsingOptions
	) throws(ZXTapeError) -> [ZXTapeBlock] {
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
				throw ZXTapeError(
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
						throw ZXTapeError(reason: "TZX loop-end block without matching loop-start.")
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
						throw ZXTapeError(reason: "TZX return block without an active call sequence.")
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
			throw ZXTapeError(reason: "TZX ended with an unterminated call sequence.")
		}
		guard loopStack.isEmpty else {
			throw ZXTapeError(reason: "TZX ended with an unterminated loop block.")
		}

		return resolved
	}

// The block a jump lands on. `allowsPastEnd` allows the position just past
// the last block, which ends the tape.
//
// - Parameters:
//   - currentIndex: The jumping block.
//   - relativeOffset: The jump, relative to the jumping block.
//   - entryCount: The number of blocks.
//   - allowsPastEnd: Whether the jump may land just past the last block.
//
// - Returns: The block it lands on.
//
// - Throws: ``ZXTapeError`` if it lands out of range.
//
	private static func controlFlowTargetIndex(
		from currentIndex: Int,
		relativeOffset: Int16,
		entryCount: Int,
		allowsPastEnd: Bool
	) throws(ZXTapeError) -> Int {
		let targetIndex = currentIndex + 1 + Int(relativeOffset)
		let upperBound = allowsPastEnd ? entryCount : (entryCount - 1)
		guard targetIndex >= 0 && targetIndex <= upperBound else {
			throw ZXTapeError(
				reason: "TZX control-flow jump targeted entry \(targetIndex), which is outside 0...\(upperBound)."
			)
		}
		return targetIndex
	}

// The option a select block takes, or `nil` if it has none.
//
// - Parameters:
//   - relativeOffsets: The options' offsets.
//   - policy: Which option to take.
//
// - Returns: The offset taken, or `nil` if there are no options.
//
// - Throws: ``ZXTapeError`` if the policy's option doesn't exist.
//
	private static func selectedSelectOffset(
		from relativeOffsets: [Int16],
		policy: TZXSelectChoicePolicy
	) throws(ZXTapeError) -> Int16? {
		guard !relativeOffsets.isEmpty else {
			return nil
		}

		switch policy {
			case .firstOption:
				return relativeOffsets[0]

			case .optionIndex(let index):
				guard index >= 0 && index < relativeOffsets.count else {
					throw ZXTapeError(
						reason: "TZX select-choice policy requested option index \(index), but block only has \(relativeOffsets.count) option(s)."
					)
				}
				return relativeOffsets[index]
		}
	}

// Reads a select block's options as offsets to their blocks.
//
// - Parameters:
//   - payload: The block's payload.
//   - blockStartOffset: Where the block starts in the file, for errors.
//
// - Returns: Each option's offset.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func parseSelectBlock(
		_ payload: [UInt8],
		blockStartOffset: Int
	) throws(ZXTapeError) -> [Int16] {
		guard !payload.isEmpty else {
			return []
		}

		let optionCount = Int(payload[payload.startIndex])
		var offset = 1
		var relativeOffsets: [Int16] = []
		relativeOffsets.reserveCapacity(optionCount)

		for _ in 0..<optionCount {
			guard (offset + 3) <= payload.count else {
				throw ZXTapeError(
					reason: "Truncated TZX select option header at byte \(blockStartOffset)."
				)
			}
			let relativeOffset = readInt16LE(from: payload, at: offset)
			offset += 2
			let optionTextLength = Int(payload[offset])
			offset += 1
			guard (offset + optionTextLength) <= payload.count else {
				throw ZXTapeError(
					reason: "Truncated TZX select option text at byte \(blockStartOffset)."
				)
			}
			offset += optionTextLength
			relativeOffsets.append(relativeOffset)
		}

		guard offset == payload.count else {
			throw ZXTapeError(
				reason: "TZX select block at byte \(blockStartOffset) has \(payload.count - offset) trailing byte(s)."
			)
		}

		return relativeOffsets
	}

// Reads a standard-speed data block, as in a TAP file.
//
// - Parameters:
//   - blockBytes: The flag, payload and checksum.
//   - pauseMilliseconds: The pause after the block.
//   - blockStartOffset: Where the block starts in the file, for errors.
//
// - Returns: The block.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func parseStandardSpeedBlock(
		blockBytes: [UInt8],
		pauseMilliseconds: Int,
		blockStartOffset: Int
	) throws(ZXTapeError) -> ZXTapeBlock {
		guard blockBytes.count >= 2 else {
			throw ZXTapeError(reason: "TZX standard-speed block at byte \(blockStartOffset) is too short.")
		}

		let flag = blockBytes[blockBytes.startIndex]
		let checksum = blockBytes[blockBytes.index(before: blockBytes.endIndex)]
		let payloadRange = blockBytes.index(after: blockBytes.startIndex)..<blockBytes.index(before: blockBytes.endIndex)
		let payload = Array(blockBytes[payloadRange])
		return ZXTapeBlock(
			flag: flag,
			payload: payload,
			checksum: checksum,
			pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
		)
	}

// Reads a CSW recording block into a sequence of pulses.
//
// - Parameters:
//   - payload: The block's payload.
//   - blockStartOffset: Where the block starts in the file, for errors.
//   - inflate: Decompresses zlib data, if the host can.
//
// - Returns: The block.
//
// - Throws: ``ZXTapeError`` if the block is malformed, or compressed and can't
// be decompressed.
//
	private static func parseCSWRecordingBlock(
		_ payload: [UInt8],
		blockStartOffset: Int,
		inflate: Inflate?
	) throws(ZXTapeError) -> ZXTapeBlock {
		guard payload.count >= 10 else {
			throw ZXTapeError(
				reason: "TZX CSW recording block at byte \(blockStartOffset) is too short."
			)
		}

		let pauseMilliseconds = Int(readUInt16LE(from: payload, at: 0))
		let sampleRate = Int(readUInt24LE(from: payload, at: 2))
		guard sampleRate > 0 else {
			throw ZXTapeError(
				reason: "TZX CSW recording block at byte \(blockStartOffset) has invalid sample rate \(sampleRate)."
			)
		}

		let compressionType = payload[5]
		let declaredPulseCount = Int(readUInt32LE(from: payload, at: 6))
		let pulseStream = Array(payload[10...])

		let sampleCounts: [Int]
		switch compressionType {
			case 0x01:
				sampleCounts = try decodeCSWRLEPulseCounts(pulseStream, blockStartOffset: blockStartOffset)
			case 0x02:
				sampleCounts = try decodeCSWZRLEPulseCounts(pulseStream, blockStartOffset: blockStartOffset, inflate: inflate)
			default:
				throw ZXTapeError(
					reason: "Unsupported TZX CSW compression type \(compressionType) at byte \(blockStartOffset)."
				)
		}

		if declaredPulseCount > 0 && sampleCounts.count != declaredPulseCount {
			throw ZXTapeError(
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

// One symbol of a generalised data block: its pulses, and how it sets the
// level as it starts.
//
	private struct TZXGeneralizedSymbol {
/// How the symbol sets the level as it starts, in bits 0 and 1.
///
		let flags: UInt8

/// The pulse lengths. Zero ends the symbol early.
///
		let pulseCycles: [Int]
	}

// How a generalised data block's symbol sets the level as it starts.
//
	private enum TZXGeneralizedStartPolarity: Int {
/// Flips it.
///
		case opposite = 0

/// Keeps it.
///
		case same = 1

/// Sets it low.
///
		case forceLow = 2

/// Sets it high.
///
		case forceHigh = 3

/// Initialize a new polarity from a symbol's flags.
///
/// - Parameters:
///   - flags: The flags. Only bits 0 and 1 count.
///
		init(flags: UInt8) {
			self = TZXGeneralizedStartPolarity(rawValue: Int(flags & 0x03)) ?? .opposite
		}
	}

// Reads a generalised data block into an event sequence.
//
// - Parameters:
//   - payload: The block's payload.
//   - blockStartOffset: Where the block starts in the file, for errors.
//
// - Returns: The block.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func parseGeneralizedDataBlock(
		_ payload: [UInt8],
		blockStartOffset: Int
	) throws(ZXTapeError) -> ZXTapeBlock {
		guard payload.count >= 14 else {
			throw ZXTapeError(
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
				throw ZXTapeError(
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
					throw ZXTapeError(
						reason: "Truncated TZX generalized-data pilot stream at byte \(blockStartOffset)."
					)
				}
				let symbolIndex = Int(payload[offset])
				offset += 1
				let repetitions = Int(readUInt16LE(from: payload, at: offset))
				offset += 2
				guard symbolIndex >= 0 && symbolIndex < pilotSymbols.count else {
					throw ZXTapeError(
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
				throw ZXTapeError(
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
				throw ZXTapeError(
					reason: "TZX generalized-data block at byte \(blockStartOffset) has an overflowing data bit count."
				)
			}
			let dataBitCount = dataBitCountResult.partialValue
			let dataByteCountResult = dataBitCount.addingReportingOverflow(7)
			guard !dataByteCountResult.overflow else {
				throw ZXTapeError(
					reason: "TZX generalized-data block at byte \(blockStartOffset) has an overflowing data byte count."
				)
			}
			let dataByteCount = dataByteCountResult.partialValue / 8
			guard (offset + dataByteCount) <= payload.count else {
				throw ZXTapeError(
					reason: "Truncated TZX generalized-data stream at byte \(blockStartOffset)."
				)
			}

			let dataStream = Array(payload[offset..<(offset + dataByteCount)])
			offset += dataByteCount

			var bitOffset = 0
			for _ in 0..<totalDataSymbols {
				let symbolIndex = readGeneralizedSymbolIndex(
					from: dataStream,
					bitsPerSymbol: bitsPerSymbol,
					bitOffset: &bitOffset
				)
				guard symbolIndex >= 0 && symbolIndex < dataSymbols.count else {
					throw ZXTapeError(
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
			throw ZXTapeError(
				reason: "TZX generalized-data block at byte \(blockStartOffset) has \(payload.count - offset) trailing byte(s)."
			)
		}

		return .eventSequenceBlock(
			events: signalEvents,
			pauseAfterBlockCycles: ZXTapeBlock.pauseCycles(milliseconds: pauseMilliseconds)
		)
	}

// A generalised data block's alphabet size, where 0 means 256.
//
// - Parameters:
//   - rawValue: The stored size.
//
// - Returns: The size.
//
	private static func generalizedAlphabetCount(from rawValue: UInt8) -> Int {
		rawValue == 0 ? 256 : Int(rawValue)
	}

// The bits it takes to number every symbol of an alphabet.
//
// - Parameters:
//   - alphabetCount: The alphabet's size.
//
// - Returns: The bits per symbol: 0 for an alphabet of one.
//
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

// Reads a generalised data block's symbol table.
//
// - Parameters:
//   - payload: The block's payload.
//   - offset: Where the table starts, advanced past it.
//   - symbolCount: The number of symbols.
//   - maxPulsesPerSymbol: The pulses stored for each symbol.
//   - blockStartOffset: Where the block starts in the file, for errors.
//   - contextName: Which table it is, pilot or data, for errors.
//
// - Returns: The symbols.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func parseGeneralizedSymbols(
		in payload: [UInt8],
		offset: inout Int,
		symbolCount: Int,
		maxPulsesPerSymbol: Int,
		blockStartOffset: Int,
		contextName: String
	) throws(ZXTapeError) -> [TZXGeneralizedSymbol] {
		guard symbolCount > 0 else {
			return []
		}
		guard maxPulsesPerSymbol > 0 else {
			return Array(repeating: TZXGeneralizedSymbol(flags: 0, pulseCycles: []), count: symbolCount)
		}

		let bytesPerSymbol = 1 + (2 * maxPulsesPerSymbol)
		let totalBytesResult = symbolCount.multipliedReportingOverflow(by: bytesPerSymbol)
		guard !totalBytesResult.overflow else {
			throw ZXTapeError(
				reason: "TZX generalized-data \(contextName) symbol table at byte \(blockStartOffset) has an invalid size."
			)
		}
		let totalBytes = totalBytesResult.partialValue
		guard (offset + totalBytes) <= payload.count else {
			throw ZXTapeError(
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
					throw ZXTapeError(
						reason: "Invalid TZX generalized-data \(contextName) symbol at byte \(blockStartOffset): non-zero pulse after terminator."
					)
				}
				pulseCycles.append(pulseCyclesValue)
			}

			symbols.append(TZXGeneralizedSymbol(flags: flags, pulseCycles: pulseCycles))
		}

		return symbols
	}

// Reads one symbol number from a bit stream, most significant bit first.
//
// - Parameters:
//   - data: The bit stream.
//   - bitsPerSymbol: The bits per symbol.
//   - bitOffset: Where to read, advanced past the symbol.
//
// - Returns: The symbol's number.
//
	private static func readGeneralizedSymbolIndex(
		from data: [UInt8],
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

// Adds a symbol's pulses to an event sequence.
//
// - Parameters:
//   - symbol: The symbol.
//   - allEvents: The sequence to add to.
//   - maxEventCount: The most events a block may have.
//   - blockStartOffset: Where the block starts in the file, for errors.
//
// - Throws: ``ZXTapeError`` if the block has too many events.
//
	private static func appendGeneralizedSymbolEvents(
		_ symbol: TZXGeneralizedSymbol,
		into allEvents: inout [ZXTapeSignalEvent],
		maxEventCount: Int,
		blockStartOffset: Int
	) throws(ZXTapeError) {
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

// Adds one event to a sequence. Events with no wait are dropped, and a
// block with too many events is an error.
//
// - Parameters:
//   - action: What happens to the level.
//   - cycles: The wait afterwards.
//   - events: The sequence to add to.
//   - maxEventCount: The most events a block may have.
//   - blockStartOffset: Where the block starts in the file, for errors.
//
// - Throws: ``ZXTapeError`` if the block has too many events.
//
	private static func appendGeneralizedEvent(
		action: ZXTapeSignalAction,
		cycles: Int,
		into events: inout [ZXTapeSignalEvent],
		maxEventCount: Int,
		blockStartOffset: Int
	) throws(ZXTapeError) {
		guard cycles > 0 else {
			return
		}
		let nextCount = events.count + 1
		guard nextCount <= maxEventCount else {
			throw ZXTapeError(
				reason: "TZX generalized-data block at byte \(blockStartOffset) expands beyond \(maxEventCount) signal events."
			)
		}
		events.append(.init(action: action, cycles: cycles))
	}

// Decodes run-length encoded CSW data: each byte is a pulse length in
// samples, or 0 followed by a 4-byte length.
//
// - Parameters:
//   - stream: The encoded data.
//   - blockStartOffset: Where the block starts in the file, for errors.
//
// - Returns: Each pulse's length in samples.
//
// - Throws: ``ZXTapeError`` if the file is malformed.
//
	private static func decodeCSWRLEPulseCounts(
		_ stream: [UInt8],
		blockStartOffset: Int
	) throws(ZXTapeError) -> [Int] {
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
					throw ZXTapeError(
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

// Decodes zlib-compressed CSW data. Without `inflate`, it is an error.
//
// - Parameters:
//   - stream: The compressed data.
//   - blockStartOffset: Where the block starts in the file, for errors.
//   - inflate: Decompresses zlib data, if the host can.
//
// - Returns: Each pulse's length in samples.
//
// - Throws: ``ZXTapeError`` if the data can't be decompressed or is malformed.
//
	private static func decodeCSWZRLEPulseCounts(
		_ stream: [UInt8],
		blockStartOffset: Int,
		inflate: Inflate?
	) throws(ZXTapeError) -> [Int] {
		guard let inflate else {
			throw ZXTapeError(
				reason: "TZX CSW Z-RLE compression needs zlib, which this host doesn't provide (block at byte \(blockStartOffset))."
			)
		}
		guard let decompressed = stream.isEmpty ? [] : inflate(stream) else {
			throw ZXTapeError(reason: "Failed to decompress TZX CSW Z-RLE payload at byte \(blockStartOffset).")
		}
		return try decodeCSWRLEPulseCounts(decompressed, blockStartOffset: blockStartOffset)
	}


// Converts a length in samples into T-states at 3.5 MHz, rounded, at least 1.
//
// - Parameters:
//   - sampleCount: The length in samples.
//   - sampleRate: The samples per second.
//
// - Returns: The length in T-states.
//
	private static func sampleCountToCycles(_ sampleCount: Int, sampleRate: Int) -> Int {
		guard sampleCount > 0 else {
			return 1
		}
		let numerator = UInt64(sampleCount) * 3_500_000
		let divisor = UInt64(max(1, sampleRate))
		let rounded = (numerator + (divisor / 2)) / divisor
		return max(1, Int(rounded))
	}

// A byte as two hex digits, for error messages.
//
// - Parameters:
//   - value: The byte.
//
// - Returns: The hex.
//
	private static func hexByte(_ value: UInt8) -> String {
		let digits: [Character] = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F"]
		return String([digits[Int(value >> 4)], digits[Int(value & 0x0F)]])
	}

// Reads a little-endian 16-bit value.
//
// - Parameters:
//   - data: The file.
//   - offset: Where the value starts.
//
// - Returns: The value.
//
	private static func readUInt16LE(from data: [UInt8], at offset: Int) -> UInt16 {
		UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
	}

// Reads a little-endian signed 16-bit value.
//
// - Parameters:
//   - data: The file.
//   - offset: Where the value starts.
//
// - Returns: The value.
//
	private static func readInt16LE(from data: [UInt8], at offset: Int) -> Int16 {
		Int16(bitPattern: readUInt16LE(from: data, at: offset))
	}

// Reads a little-endian 24-bit value.
//
// - Parameters:
//   - data: The file.
//   - offset: Where the value starts.
//
// - Returns: The value.
//
	private static func readUInt24LE(from data: [UInt8], at offset: Int) -> UInt32 {
		UInt32(data[offset])
			| (UInt32(data[offset + 1]) << 8)
			| (UInt32(data[offset + 2]) << 16)
	}

// Reads a little-endian 32-bit value.
//
// - Parameters:
//   - data: The file.
//   - offset: Where the value starts.
//
// - Returns: The value.
//
	private static func readUInt32LE(from data: [UInt8], at offset: Int) -> UInt32 {
		UInt32(data[offset])
			| (UInt32(data[offset + 1]) << 8)
			| (UInt32(data[offset + 2]) << 16)
			| (UInt32(data[offset + 3]) << 24)
	}
}

/// Why a tape file couldn't be parsed.
///
public struct ZXTapeError: Error, Equatable, Sendable {
/// What is wrong, and at which byte of the file.
///
	public let reason: String

/// Initialize a new error.
///
/// - Parameters:
///   - reason: What is wrong, and at which byte of the file.
///
	public init(reason: String) {
		self.reason = reason
	}
}

#if !hasFeature(Embedded)
extension ZXTapeImage.TZXSelectChoicePolicy: Codable {}
extension ZXTapeImage.TZXParsingOptions: Codable {}
#endif
