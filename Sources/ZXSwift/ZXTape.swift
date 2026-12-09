//
//  ZXTape.swift
//  ZXSwift
//
//  Created by Matt Cox on 31/03/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Foundation
#if canImport(Compression)
import Compression
#endif

// Tape files are parsed in ZXCore, on byte arrays. This adds what a desktop
// host needs: files as `Data`, zlib for compressed TZX CSW blocks, saving
// tapes in snapshots, and the deck the machine plays from.
//

extension ZXTapeImage {
/// Parses a TAP or TZX file with the default options.
///
/// - Parameters:
///   - data: The whole file.
///
/// - Throws: ``ZXError/invalidTapeImage(reason:)`` if it can't be parsed.
///
	public init(data: Data) throws {
		try self.init(data: data, tzxParsingOptions: .default)
	}

/// Parses a TAP or TZX file.
///
/// - Parameters:
///   - data: The whole file.
///   - tzxParsingOptions: How to resolve a TZX file's control blocks.
///
/// - Throws: ``ZXError/invalidTapeImage(reason:)`` if it can't be parsed.
///
	public init(data: Data, tzxParsingOptions: TZXParsingOptions) throws {
		do {
			try self.init(bytes: [UInt8](data), tzxParsingOptions: tzxParsingOptions, inflate: Self.inflateZlib)
		}
		catch {
			throw ZXError.invalidTapeImage(reason: error.reason)
		}
	}

/// The blocks a TAP file can hold, as a TAP file.
///
/// - Returns: The file.
///
	public func encodedTAPData() -> Data {
		Data(encodedTAPBytes())
	}

/// zlib decompression, where the platform has it.
///
	static var inflateZlib: Inflate? {
#if canImport(Compression)
		{ data in
			// The platform's decoder takes the raw deflate stream: the zlib
			// header goes, and the checksum after the stream is ignored.
			//
			var compressed = data[...]
			if data.count >= 2 && data[0] & 0x0F == 8 && data[1] & 0x20 == 0
				&& (UInt16(data[0]) << 8 | UInt16(data[1])) % 31 == 0
			{
				compressed = data.dropFirst(2)
			}
			let maximumCapacity = 64 * 1_024 * 1_024
			var capacity = max(1_024, compressed.count * 4)
			while capacity <= maximumCapacity {
				var destination = [UInt8](repeating: 0, count: capacity)
				let count = destination.withUnsafeMutableBufferPointer { destination in
					compressed.withUnsafeBufferPointer { source in
						compression_decode_buffer(
							destination.baseAddress!,
							capacity,
							source.baseAddress!,
							source.count,
							nil,
							COMPRESSION_ZLIB
						)
					}
				}
				// Filling the buffer may mean the data was cut short.
				//
				if count > 0 && count < capacity {
					destination.removeSubrange(count...)
					return destination
				}
				capacity *= 2
			}
			return nil
		}
#else
		nil
#endif
	}
}

extension ZXTapeImage: Codable {
	enum CodingKeys: String, CodingKey {
		case blocks
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.init(blocks: try container.decode([ZXTapeBlock].self, forKey: .blocks))
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(blocks, forKey: .blocks)
	}
}

// Saved as before ZXCore held the block: byte fields as `Data`, the kind by
// name, and the loader's fields spelled out.
//
extension ZXTapeBlock: Codable {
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

	private static let kindNames: [(ZXTapeSignalKind, String)] = [
		(.data, "data"),
		(.tone, "tone"),
		(.pulseSequence, "pulseSequence"),
		(.eventSequence, "eventSequence"),
		(.pause, "pause"),
		(.directRecording, "directRecording"),
	]

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)

		let flag = try container.decodeIfPresent(UInt8.self, forKey: .flag) ?? 0x00
		let payload = [UInt8](try container.decodeIfPresent(Data.self, forKey: .payload) ?? Data())
		let checksum = try container.decodeIfPresent(UInt8.self, forKey: .checksum)
			?? Self.checksum(flag: flag, payload: payload[...])
		let kindName = try container.decodeIfPresent(String.self, forKey: .signalKind) ?? "data"
		guard let signalKind = Self.kindNames.first(where: { $0.1 == kindName })?.0 else {
			throw DecodingError.dataCorruptedError(forKey: .signalKind, in: container, debugDescription: "Unknown tape signal kind \(kindName).")
		}
		let signalBytes = try container.decodeIfPresent(Data.self, forKey: .signalBytes).map { [UInt8]($0) }
			?? [flag] + payload + [checksum]

		self.init(
			signalKind: signalKind,
			signalBytes: signalBytes,
			dataTimings: try container.decodeIfPresent(ZXTapeDataTimings.self, forKey: .dataTimings)
				?? (signalKind == .data ? Self.standardDataTimings(forFlag: flag) : nil),
			tonePulseCycles: try container.decodeIfPresent(Int.self, forKey: .tonePulseCycles) ?? 0,
			tonePulseCount: try container.decodeIfPresent(Int.self, forKey: .tonePulseCount) ?? 0,
			pulseSequence: try container.decodeIfPresent([Int].self, forKey: .pulseSequence) ?? [],
			signalEvents: try container.decodeIfPresent([ZXTapeSignalEvent].self, forKey: .signalEvents) ?? [],
			directSampleCycles: try container.decodeIfPresent(Int.self, forKey: .directSampleCycles) ?? 0,
			directUsedBitsInLastByte: try container.decodeIfPresent(Int.self, forKey: .directUsedBitsInLastByte) ?? 8,
			initialEarHigh: try container.decodeIfPresent(Bool.self, forKey: .initialEarHigh),
			pauseAfterBlockCycles: try container.decodeIfPresent(Int.self, forKey: .pauseAfterBlockCycles)
				?? Self.defaultPauseAfterBlockCycles,
			supportsFastLoadTrap: try container.decodeIfPresent(Bool.self, forKey: .supportsFastLoadTrap)
				?? (signalKind == .data)
		)
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(flag, forKey: .flag)
		try container.encode(Data(payload), forKey: .payload)
		try container.encode(checksum, forKey: .checksum)
		try container.encode(Self.kindNames.first { $0.0 == signalKind }!.1, forKey: .signalKind)
		try container.encode(Data(signalBytes), forKey: .signalBytes)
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
}

/// The tape in the machine's deck: its blocks, and which plays next.
///
struct ZXTapeDeck {
	private var blocks: [ZXTapeBlock] = []

/// The block that plays next.
///
	private(set) var index: Int = 0

/// Changes whenever the deck's contents or position change, so callers can
/// cheaply tell whether anything happened since they last looked.
///
	private(set) var revision: Int = 0

/// The blocks left, including the one that plays next.
///
	var remainingBlocks: Int {
		max(0, blocks.count - index)
	}

/// The block that plays next, or `nil` at the end of the tape.
///
	var currentBlock: ZXTapeBlock? {
		guard index < blocks.count else {
			return nil
		}
		return blocks[index]
	}

/// Puts a tape in, rewound.
///
/// - Parameters:
///   - tape: The tape.
///
	mutating func insert(_ tape: ZXTapeImage) {
		blocks = tape.blocks
		index = 0
		revision &+= 1
	}

/// Takes the tape out.
///
	mutating func eject() {
		blocks = []
		index = 0
		revision &+= 1
	}

/// Moves past the block that plays next.
///
/// - Returns: That block, or `nil` at the end of the tape.
///
	mutating func consumeNextBlock() -> ZXTapeBlock? {
		guard index < blocks.count else {
			return nil
		}

		let block = blocks[index]
		index += 1
		revision &+= 1
		return block
	}

/// Adds a block the save trap wrote to the end of the tape.
///
/// - Parameters:
///   - flag: The flag byte.
///   - payload: The bytes saved.
///
	mutating func append(flag: UInt8, payload: [UInt8]) {
		blocks.append(ZXTapeBlock(flag: flag, payload: payload))
		revision &+= 1
	}

/// Every block on the tape, played or not.
///
/// - Returns: The tape, or `nil` if it is empty.
///
	func makeTapeImage() -> ZXTapeImage? {
		guard !blocks.isEmpty else {
			return nil
		}
		return ZXTapeImage(blocks: blocks)
	}

/// The deck, as saved in a machine snapshot.
///
	struct Snapshot: Sendable, Codable {
/// Every block on the tape.
///
		let blocks: [ZXTapeBlock]

/// The block that plays next.
///
		let index: Int
	}

/// Captures the deck.
///
/// - Returns: The snapshot.
///
	func makeSnapshot() -> Snapshot {
		Snapshot(blocks: blocks, index: index)
	}

/// Puts back a captured deck.
///
/// - Parameters:
///   - snapshot: The deck to restore.
///
/// - Throws: ``ZXError/invalidSnapshot(reason:)`` if its position is out of
/// range.
///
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
