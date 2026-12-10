//
//  ZXInputRecording.swift
//  ZXSwift
//
//  Created by Matt Cox on 10/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Foundation
import ZXCore

/// An input recording: an `.rzx` file, the replays the game archives keep.
///
/// A recording holds a snapshot to start from and, for each frame, how many
/// opcodes the CPU fetched and every byte its port reads returned. Playing
/// it back gives the machine the same input at the same points, so it runs
/// as it did when recorded. A recording can hold further snapshots, from
/// when the player rolled back, and more runs of frames after them.
///
public struct ZXInputRecording: Sendable {
/// A frame of input.
///
	public struct Frame: Sendable, Equatable {
/// The opcodes the CPU fetched, which end the frame.
///
		public let fetches: Int

/// What the frame's port reads returned, in order.
///
		public let input: [UInt8]
	}

/// A run of recorded frames.
///
	public struct Frames: Sendable {
/// The frame T-state the first frame starts on.
///
		public let startCycle: Int

/// The frames, in order.
///
		public let frames: [Frame]
	}

/// A part of the recording.
///
	public enum Block: Sendable {
/// A snapshot to put the machine in.
///
		case snapshot(ZXSnapshotFile)

/// Frames to play from where the machine is.
///
		case frames(Frames)
	}

/// The recording's parts, in order.
///
	public let blocks: [Block]

/// The program that made the recording, as it names itself.
///
	public let creator: String

/// The model of the recording's first snapshot, or `nil` if it has none,
/// when it starts from power-on.
///
	public var model: Model? {
		for block in blocks {
			if case .snapshot(let snapshot) = block {
				return snapshot.model
			}
		}
		return nil
	}

/// The frames in the whole recording.
///
	public var frameCount: Int {
		blocks.reduce(0) { count, block in
			if case .frames(let frames) = block {
				return count + frames.frames.count
			}
			return count
		}
	}

/// Reads an `.rzx` file.
///
/// - Parameters:
///   - data: The whole file.
///
/// - Throws: ``ZXError/invalidRecording(reason:)`` if it isn't an input
///   recording this emulator can play, such as one that is encrypted or
///   whose snapshot is in a separate file.
///
	public init(data: Data) throws {
		var reader = Reader(bytes: [UInt8](data))
		guard reader.bytes.count >= 10, reader.bytes[0..<4].elementsEqual(Array("RZX!".utf8)) else {
			throw ZXError.invalidRecording(reason: "The file isn't an RZX file.")
		}
		reader.offset = 10

		var blocks: [Block] = []
		var creator = ""
		while reader.remaining > 0 {
			let start = reader.offset
			let id = try reader.byte()
			let length = Int(try reader.dword())
			guard length >= 5, start + length <= reader.bytes.count else {
				throw ZXError.invalidRecording(reason: "Block \(blocks.count) runs past the end of the file.")
			}
			var block = Reader(bytes: Array(reader.bytes[(start + 5)..<(start + length)]))
			switch id {
				case 0x10:
					creator = String(decoding: try block.take(20).prefix { $0 != 0 }, as: UTF8.self)
				case 0x30:
					blocks.append(.snapshot(try Self.snapshot(from: &block)))
				case 0x80:
					blocks.append(.frames(try Self.frames(from: &block)))
				default:
					// Security information and signatures: a signed recording
					// plays the same.
					//
					break
			}
			reader.offset = start + length
		}
		guard blocks.contains(where: { if case .frames = $0 { true } else { false } }) else {
			throw ZXError.invalidRecording(reason: "The recording has no frames.")
		}
		self.blocks = blocks
		self.creator = creator
	}

// Reads a snapshot block, after its ID and length.
//
// - Parameters:
//   - block: The block's bytes.
//
// - Returns: The snapshot.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if it can't be read.
//
	private static func snapshot(from block: inout Reader) throws -> ZXSnapshotFile {
		let flags = try block.dword()
		guard flags & 0x01 == 0 else {
			throw ZXError.invalidRecording(reason: "The recording's snapshot is in a separate file.")
		}
		let extensionName = String(decoding: try block.take(4).prefix { $0 != 0 }, as: UTF8.self).lowercased()
		let length = Int(try block.dword())
		var bytes = try block.take(block.remaining)
		if flags & 0x02 != 0 {
			guard let inflated = ZXTapeImage.inflateZlib?(bytes), inflated.count == length else {
				throw ZXError.invalidRecording(reason: "The recording's snapshot can't be decompressed.")
			}
			bytes = inflated
		}
		let format: ZXSnapshotFile.Format
		switch extensionName {
			case "sna":
				format = .sna
			case "z80":
				format = .z80
			case "szx":
				format = .szx
			default:
				throw ZXError.invalidRecording(reason: "The recording's snapshot is a .\(extensionName) file, which this emulator can't read.")
		}
		do {
			return try ZXSnapshotFile(bytes: bytes, format: format, inflate: ZXTapeImage.inflateZlib)
		}
		catch {
			throw ZXError.invalidRecording(reason: "The recording's snapshot can't be read: \(error.reason)")
		}
	}

// Reads an input recording block, after its ID and length. A frame whose
// input count is FFFF repeats the last frame's input.
//
// - Parameters:
//   - block: The block's bytes.
//
// - Returns: The frames.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if they can't be read.
//
	private static func frames(from block: inout Reader) throws -> Frames {
		let count = Int(try block.dword())
		_ = try block.byte()
		let startCycle = Int(try block.dword())
		let flags = try block.dword()
		guard flags & 0x01 == 0 else {
			throw ZXError.invalidRecording(reason: "The recording is encrypted.")
		}
		var bytes = try block.take(block.remaining)
		if flags & 0x02 != 0 {
			guard let inflated = ZXTapeImage.inflateZlib?(bytes) else {
				throw ZXError.invalidRecording(reason: "The recording's frames can't be decompressed.")
			}
			bytes = inflated
		}

		var data = Reader(bytes: bytes)
		var frames: [Frame] = []
		frames.reserveCapacity(count)
		var input: [UInt8] = []
		for _ in 0..<count {
			let fetches = Int(try data.word())
			let inputCount = try data.word()
			if inputCount != 0xFFFF {
				input = try data.take(Int(inputCount))
			}
			frames.append(Frame(fetches: fetches, input: input))
		}
		return Frames(startCycle: startCycle, frames: frames)
	}

// Reads little-endian values from bytes in turn.
//
	private struct Reader {
// The bytes.
//
		let bytes: [UInt8]

// Where the next value starts.
//
		var offset = 0

// The bytes left to read.
//
		var remaining: Int {
			bytes.count - offset
		}

// Reads bytes.
//
// - Parameters:
//   - count: How many.
//
// - Returns: The bytes.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if too few are left.
//
		mutating func take(_ count: Int) throws -> [UInt8] {
			guard count >= 0, count <= remaining else {
				throw ZXError.invalidRecording(reason: "The recording is cut short.")
			}
			defer {
				offset += count
			}
			return Array(bytes[offset..<(offset + count)])
		}

// Reads a byte.
//
// - Returns: The byte.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if none is left.
//
		mutating func byte() throws -> UInt8 {
			try take(1)[0]
		}

// Reads a 16-bit little-endian value.
//
// - Returns: The value.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if too few bytes are
//   left.
//
		mutating func word() throws -> UInt16 {
			let bytes = try take(2)
			return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
		}

// Reads a 32-bit little-endian value.
//
// - Returns: The value.
//
// - Throws: ``ZXError/invalidRecording(reason:)`` if too few bytes are
//   left.
//
		mutating func dword() throws -> UInt32 {
			let bytes = try take(4)
			return UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
		}
	}
}
