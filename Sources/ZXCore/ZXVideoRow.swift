//
//  ZXVideoRow.swift
//  ZXCore
//
//  Created by Matt Cox on 09/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// One row of the picture as the ULA drew it: enough to draw it later,
/// anywhere, exactly as it was drawn then.
///
/// The ULA draws a row as the beam crosses it, in 40 chunks of 8 pixels:
/// 4 of left border, 32 cells of the bitmap, then 4 of right border. Each
/// chunk shows the screen and border as they were when the beam reached
/// it, so a program can change a row partway across: border stripes from a
/// tape loader land mid-row, and an attribute written just ahead of the
/// beam shows on the row being drawn. ``ZXMachine`` captures each row before
/// the beam reaches it, then brings each chunk up to date with the changes
/// that reach it in time.
///
/// Drawing a row into pixels can happen any time after, on any thread or
/// processor, with a ``ZXRowRenderer``. The row holds its bytes inline:
/// capturing one allocates nothing, and it can be copied as plain memory.
///
public struct ZXVideoRow: Sendable {
/// The chunks of 8 pixels across a row, border included.
///
	public static let chunkCount = ZXScreen.width / 8

/// The chunks of left border, before the bitmap's first cell.
///
	public static let leftBorderChunks = ZXScreen.borderX / 8

/// The row of the frame, 0 at the top, below ``ZXScreen/height``.
///
	public private(set) var row: Int

/// Whether FLASH cells showed ink as paper.
///
	public private(set) var flashInverted: Bool

/// The row's 32 bitmap bytes, then its 32 attribute bytes, for a row in the
/// bitmap; zero for a row of border only.
///
	@usableFromInline
	var cells: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0, 0, 0, 0)

/// The border colour of each chunk, one byte each. Chunks in the bitmap
/// hold the colour too, but don't show it.
///
	@usableFromInline
	var borders: (UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0)

/// Captures a row from the screen memory and border as they are now.
///
/// - Parameters:
///   - row: The row of the frame, 0 at the top, below ``ZXScreen/height``.
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells show ink as paper.
///
	public init(row: Int, screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool) {
		self.row = row
		self.flashInverted = flashInverted
		capture(row: row, screen: screen, border: border, flashInverted: flashInverted)
	}

/// Captures a row in place of this one, from the screen memory and border
/// as they are now. The same as making a new row, without copying one.
///
/// - Parameters:
///   - row: The row of the frame, 0 at the top, below ``ZXScreen/height``.
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells show ink as paper.
///
	public mutating func capture(row: Int, screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool) {
		precondition((0..<ZXScreen.height).contains(row), "Row \(row) is out of range")
		self.row = row
		self.flashInverted = flashInverted
		let borderWord = Self.repeated(border)
		borders = (borderWord, borderWord, borderWord, borderWord, borderWord)

		guard let line else {
			cells = (0, 0, 0, 0, 0, 0, 0, 0)
			return
		}
		precondition(screen.count >= ZXScreen.screenByteCount, "The screen is too small")

		let source = UnsafeRawPointer(screen.baseAddress!)
		withUnsafeMutableBytes(of: &cells) { cells in
			cells.baseAddress!.copyMemory(from: source + ZXScreen.bitmapOffset(ofLine: line), byteCount: 32)
			(cells.baseAddress! + 32).copyMemory(from: source + ZXScreen.attributeOffset(ofLine: line), byteCount: 32)
		}
	}

/// A byte repeated across a 64-bit word, made in 32 bits, which processors
/// without 64-bit registers multiply in one instruction.
///
/// - Parameters:
///   - byte: The byte.
///
/// - Returns: The word.
///
	@inlinable
	static func repeated(_ byte: UInt8) -> UInt64 {
		let half = UInt64(UInt32(byte) &* 0x0101_0101)
		return half << 32 | half
	}

/// Whether the row is border all the way across, above or below the bitmap.
///
	public var isBorderOnly: Bool {
		line == nil
	}

/// The line of the bitmap the row shows, 0 to 191, or `nil` for a row of
/// border only.
///
	public var line: Int? {
		let line = row &- ZXScreen.borderY
		return (0..<ZXScreen.activeHeight).contains(line) ? line : nil
	}

/// The border colour of a chunk.
///
/// - Parameters:
///   - chunk: The chunk, 0 to 39 from the left.
///
/// - Returns: The colour, 0 to 7.
///
	@inlinable
	public func border(atChunk chunk: Int) -> UInt8 {
		precondition((0..<Self.chunkCount).contains(chunk), "Chunk \(chunk) is out of range")
		return withUnsafeBytes(of: borders) { $0[chunk] }
	}

/// A bitmap or attribute byte of the row.
///
/// - Parameters:
///   - index: The byte: 0 to 31 for the bitmap, 32 to 63 for the
///     attributes, by column.
///
/// - Returns: The byte.
///
	@inlinable
	public func cell(_ index: Int) -> UInt8 {
		precondition((0..<64).contains(index), "Cell byte \(index) is out of range")
		return withUnsafeBytes(of: cells) { $0[index] }
	}

/// Whether every chunk has the same border colour: the row's border
/// didn't change as the beam crossed it.
///
	@inlinable
	public var hasOneBorderColor: Bool {
		let first = Self.repeated(UInt8(truncatingIfNeeded: borders.0))
		return borders.0 == first && borders.1 == first && borders.2 == first && borders.3 == first && borders.4 == first
	}

/// Sets the border colour from a chunk to the right edge.
///
/// - Parameters:
///   - color: The colour, 0 to 7.
///   - chunk: The first chunk to change, 0 to 39.
///
	public mutating func setBorder(_ color: UInt8, fromChunk chunk: Int) {
		withUnsafeMutableBytes(of: &borders) { borders in
			for index in chunk..<Self.chunkCount {
				borders[index] = color
			}
		}
	}

/// Sets a bitmap or attribute byte of the row.
///
/// - Parameters:
///   - value: The byte.
///   - index: The byte: 0 to 31 for the bitmap, 32 to 63 for the
///     attributes, by column.
///
	public mutating func setCell(_ value: UInt8, at index: Int) {
		precondition((0..<64).contains(index), "Cell byte \(index) is out of range")
		withUnsafeMutableBytes(of: &cells) { $0[index] = value }
	}
}
