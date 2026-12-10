//
//  ZXBeam.swift
//  ZXCore
//
//  Created by Matt Cox on 09/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// The row of the picture the ULA is drawing, held from before the beam
/// reaches it until the beam has crossed it.
///
/// The row is captured when it opens, then each change to the screen, the
/// border or which screen is shown is applied to the chunks the beam hasn't
/// reached yet. A chunk shows a change made before the T-state 4 after the
/// beam reaches it, as in Fuse: the beam takes 4 T-states over each chunk
/// of 8 pixels.
///
/// Times are the T-states the changes happen at: 3 T-states into a memory
/// write cycle, and 1 into an I/O write cycle after any early delay.
///
public struct ZXBeam: Sendable {
/// The T-states the beam takes over a chunk of 8 pixels.
///
	public static let cyclesPerChunk = 4

/// The T-states the beam takes to cross a row, border included.
///
	public static let cyclesToCrossRow = ZXVideoRow.chunkCount * cyclesPerChunk

/// The row being drawn, up to date with the changes so far, or once
/// closed, as it was drawn.
///
	public private(set) var row: ZXVideoRow

/// Whether a row is open.
///
	public private(set) var isOpen = false

/// The frame T-state at which the beam reaches the row's first chunk.
///
	public private(set) var startCycle = 0

// Where the open row's 32 bitmap bytes start in the screen bank, or
// ``noOffset`` when there are none.
//
	@usableFromInline
	var bitmapOffset = Self.noOffset

// Where the open row's 32 attribute bytes start in the screen bank, or
// ``noOffset`` when there are none.
//
	@usableFromInline
	var attributeOffset = Self.noOffset

// An offset beyond any in a 16 KiB bank, so a write misses a row with no
// bytes in one comparison, as it misses any other.
//
	@usableFromInline
	static let noOffset = 0x10000

/// Initialize a new beam, with no row open.
///
	public init() {
		row = ZXVideoRow(row: 0, screen: UnsafeBufferPointer(start: nil, count: 0), border: 0, flashInverted: false)
	}

/// Opens a row, captured from the screen memory and border as they are
/// now, to be kept up to date until it closes.
///
/// - Parameters:
///   - row: The row of the frame, 0 at the top, below ``ZXScreen/height``.
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells show ink as paper.
///   - startCycle: The frame T-state at which the beam reaches its first
///     chunk.
///
	public mutating func open(row: Int, screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool, startingAt startCycle: Int) {
		self.row.capture(row: row, screen: screen, border: border, flashInverted: flashInverted)
		self.startCycle = startCycle
		isOpen = true
		if let line = self.row.line {
			bitmapOffset = ZXScreen.bitmapOffset(ofLine: line)
			attributeOffset = ZXScreen.attributeOffset(ofLine: line)
		}
		else {
			bitmapOffset = Self.noOffset
			attributeOffset = Self.noOffset
		}
	}

/// Closes the row once the beam has crossed it, leaving ``row`` as it was
/// drawn.
///
	public mutating func close() {
		isOpen = false
		bitmapOffset = Self.noOffset
		attributeOffset = Self.noOffset
	}

/// Draws the row into a picture, as ``ZXVideo/render(_:)`` does with
/// ``row``, but from where the row is stored here, which saves copying its
/// 112 bytes for each row.
///
/// - Parameters:
///   - video: The picture.
///
	public mutating func draw(into video: inout ZXVideo) {
		withUnsafePointer(to: &row) { row in
			video.render(rowAt: row)
		}
	}

/// A refresh of the memory the ULA shares, which can land on the ULA's
/// fetch of the screen and make it read the wrong bytes, the screen's
/// "snow".
///
/// The ULA fetches two columns' bitmap and attribute bytes in each
/// 8 T-states of a line, from the T-state before the first column's chunk.
/// Its memory takes the low 7 bits of an address as the row, and keeps the
/// row for both of a column's bytes. A refresh starting 1 T-state into the
/// 8 gives the first column the refresh's row, the low 7 bits of `R` once
/// the fetch has counted, in place of its own. One starting 3 T-states in
/// stops the second column's fetch, so it repeats the first column. A
/// refresh at any other T-state changes nothing.
///
/// This follows Weiv's tests on real machines, written up for his
/// emulator Spectramine, and Chris Smith's account of the ULA, The ZX
/// Spectrum ULA. Fuse doesn't show snow, so there is no emulator here to
/// compare with.
///
/// - Parameters:
///   - refresh: `R` once the fetch has counted.
///   - cycle: The frame T-state the refresh starts on.
///   - screen: The 16 KiB RAM bank the snow comes from: the one the ULA
///     is showing, or on the 128K another, as ``ZXBus`` works out.
///
	public mutating func refresh(_ refresh: UInt8, at cycle: Int, screen: UnsafeBufferPointer<UInt8>) {
		guard bitmapOffset != Self.noOffset else {
			return
		}
		let inBitmap = cycle &- (startCycle &+ ZXVideoRow.leftBorderChunks &* Self.cyclesPerChunk &- 1)
		guard UInt(bitPattern: inBitmap) < UInt(32 &* Self.cyclesPerChunk) else {
			return
		}
		let column = (inBitmap >> 3) &<< 1
		switch inBitmap & 7 {
			case 1:
				let refreshRow = Int(refresh & 0x7F)
				row.setCell(screen[(bitmapOffset &+ column) & 0x3F80 | refreshRow], at: column)
				row.setCell(screen[(attributeOffset &+ column) & 0x3F80 | refreshRow], at: 32 &+ column)
			case 3:
				row.setCell(row.cell(column), at: column &+ 1)
				row.setCell(row.cell(32 &+ column), at: 33 &+ column)
			default:
				break
		}
	}

/// Whether a write to an offset in the screen bank lands on the open row:
/// the quick test made on every write to contended memory.
///
/// - Parameters:
///   - offset: The offset in the 16 KiB bank.
///
/// - Returns: Whether it is one of the row's bitmap or attribute bytes.
///
	@inlinable
	public func holds(offset: Int) -> Bool {
		UInt(bitPattern: offset &- bitmapOffset) < 32 || UInt(bitPattern: offset &- attributeOffset) < 32
	}

/// Applies a write to one of the open row's bytes, if the beam hasn't
/// reached its chunk.
///
/// - Parameters:
///   - value: The byte written.
///   - offset: Its offset in the screen bank, one ``holds(offset:)``
///     accepts.
///   - cycle: The frame T-state of the write.
///
	public mutating func write(_ value: UInt8, atOffset offset: Int, at cycle: Int) {
		let isBitmap = UInt(bitPattern: offset &- bitmapOffset) < 32
		let column = isBitmap ? offset &- bitmapOffset : offset &- attributeOffset
		if isAhead(ofChunk: ZXVideoRow.leftBorderChunks &+ column, at: cycle) {
			row.setCell(value, at: isBitmap ? column : 32 &+ column)
		}
	}

/// Applies a change of border colour to the chunks the beam hasn't reached.
///
/// - Parameters:
///   - color: The new colour, 0 to 7.
///   - cycle: The frame T-state of the change.
///
	public mutating func setBorder(_ color: UInt8, at cycle: Int) {
		guard isOpen else {
			return
		}
		let chunk = cycle < startCycle ? 0 : (cycle &- startCycle) / Self.cyclesPerChunk
		if chunk < ZXVideoRow.chunkCount {
			row.setBorder(color, fromChunk: chunk)
		}
	}

/// Applies a switch to another screen bank: the cells the beam hasn't
/// reached are taken from it.
///
/// - Parameters:
///   - screen: The screen bank now shown.
///   - cycle: The frame T-state of the switch.
///
	public mutating func switchScreen(to screen: UnsafeBufferPointer<UInt8>, at cycle: Int) {
		guard isOpen, row.line != nil else {
			return
		}
		for column in 0..<32 where isAhead(ofChunk: ZXVideoRow.leftBorderChunks &+ column, at: cycle) {
			row.setCell(screen[bitmapOffset &+ column], at: column)
			row.setCell(screen[attributeOffset &+ column], at: 32 &+ column)
		}
	}

// Whether a change at a T-state still shows in a chunk: the beam reaches
// the chunk later, or less than 4 T-states earlier.
//
// - Parameters:
//   - chunk: The chunk, 0 to 39.
//   - cycle: The frame T-state of the change.
//
// - Returns: Whether the chunk shows the change.
//
	private func isAhead(ofChunk chunk: Int, at cycle: Int) -> Bool {
		cycle < startCycle &+ (chunk &+ 1) &* Self.cyclesPerChunk
	}
}
