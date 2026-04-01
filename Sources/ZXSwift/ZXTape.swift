//
//  ZXTape.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import Foundation

public struct ZXTapeImage: Equatable, Sendable, Codable {
	public let blocks: [ZXTapeBlock]

	public init(blocks: [ZXTapeBlock]) {
		self.blocks = blocks
	}

	public init(data: Data) throws {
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
					checksum: checksum
				)
			)
		}

		self.blocks = parsedBlocks
	}

	public func encodedTAPData() -> Data {
		var output = Data()
		for block in blocks {
			let payload = block.encodedPayloadBytes()
			let length = UInt16(payload.count)
			output.append(UInt8(length & 0xFF))
			output.append(UInt8((length >> 8) & 0xFF))
			output.append(payload)
		}
		return output
	}
}

public struct ZXTapeBlock: Equatable, Sendable, Codable {
	public let flag: UInt8
	public let payload: Data
	public let checksum: UInt8

	public init(flag: UInt8, payload: Data, checksum: UInt8) {
		self.flag = flag
		self.payload = payload
		self.checksum = checksum
	}

	init(flag: UInt8, payload: Data) {
		self.flag = flag
		self.payload = payload
		var checksum = flag
		for byte in payload {
			checksum ^= byte
		}
		self.checksum = checksum
	}

	var isChecksumValid: Bool {
		var value = flag
		for byte in payload {
			value ^= byte
		}
		return value == checksum
	}

	func encodedPayloadBytes() -> Data {
		var bytes = Data([flag])
		bytes.append(payload)
		bytes.append(checksum)
		return bytes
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
