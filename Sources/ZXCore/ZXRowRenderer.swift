//
//  ZXRowRenderer.swift
//  ZXCore
//
//  Created by Matt Cox on 09/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// Draws captured rows into an indexed frame.
///
/// Each pixel is one of the 16 colours in ``ZXScreen/palette``, 0 to 7 at
/// normal brightness and 8 to 15 bright. Rows are drawn four pixels to a
/// 32-bit word, from tables the renderer builds once, so drawing allocates
/// nothing. A renderer is cheap to keep: give each thread or processor that
/// draws rows its own, and it shares nothing with the machine.
///
public struct ZXRowRenderer: Sendable {
// For each 4 bits of a bitmap byte, a mask over 4 pixels: 0xFF in each
// pixel whose bit is set, the leftmost pixel from the highest bit. Cells
// are drawn by blending ink and paper through these.
//
	private let nibbleMasks: [UInt32]

// For each attribute byte, its paper as four pixels, then its ink XOR its
// paper, so a cell is drawn without working its colours out each time:
// 512 words as FLASH cells normally show, then 512 with them inverted.
//
	private let attributeColors: [UInt32]

/// Initialize a new renderer, building its tables.
///
	public init() {
		nibbleMasks = (0..<16).map { nibble in
			// Built in memory order, the leftmost pixel in the lowest byte,
			// then read as a word in the machine's own byte order.
			//
			var inMemoryOrder: UInt32 = 0
			for pixel in 0..<4 where nibble & (0x08 >> pixel) != 0 {
				inMemoryOrder |= 0xFF << (pixel * 8)
			}
			return UInt32(littleEndian: inMemoryOrder)
		}
		attributeColors = Self.attributeColors(flashInverted: false) + Self.attributeColors(flashInverted: true)
	}

/// Draws a row into a frame.
///
/// - Parameters:
///   - row: The row, as captured.
///   - pixels: The frame's pixels, ``ZXScreen/width`` by
///     ``ZXScreen/height``, one byte each, starting on a 4-byte boundary.
///
	public func render(_ row: ZXVideoRow, into pixels: UnsafeMutableBufferPointer<UInt8>) {
		withUnsafePointer(to: row) { row in
			render(rowAt: row, into: pixels)
		}
	}

/// Draws a row into a frame, from where the row is stored: the same as
/// ``render(_:into:)``, without copying the row to pass it.
///
/// - Parameters:
///   - row: The row, as captured.
///   - pixels: The frame's pixels, ``ZXScreen/width`` by
///     ``ZXScreen/height``, one byte each, starting on a 4-byte boundary.
///
	public func render(rowAt row: UnsafePointer<ZXVideoRow>, into pixels: UnsafeMutableBufferPointer<UInt8>) {
		precondition(pixels.count >= ZXScreen.width * ZXScreen.height, "The frame is too small")
		precondition(Int(bitPattern: pixels.baseAddress) & 3 == 0, "The frame isn't word aligned")

		// Four pixels at a time: a row is 80 words, each chunk of border 2,
		// and each byte of the bitmap 2.
		//
		let wordsPerRow = ZXScreen.width / 4
		let start = row.pointee.row &* wordsPerRow
		let words = UnsafeMutableRawPointer(pixels.baseAddress!).assumingMemoryBound(to: UInt32.self)
		let isBorderOnly = row.pointee.isBorderOnly
		if row.pointee.hasOneBorderColor {
			// The border as one colour, as almost every row has it.
			//
			let word = Self.fourPixels(row.pointee.border(atChunk: 0))
			if isBorderOnly {
				for x in start..<(start &+ wordsPerRow) {
					words[x] = word
				}
				return
			}
			let borderWords = ZXVideoRow.leftBorderChunks &* 2
			for x in start..<(start &+ borderWords) {
				words[x] = word
			}
			for x in (start &+ wordsPerRow &- borderWords)..<(start &+ wordsPerRow) {
				words[x] = word
			}
		}
		else {
			// Chunk by chunk, skipping the bitmap's.
			//
			let rightBorder = ZXVideoRow.leftBorderChunks &+ 32
			withUnsafeBytes(of: row.pointee.borders) { borders in
				for chunk in 0..<ZXVideoRow.chunkCount where isBorderOnly || chunk < ZXVideoRow.leftBorderChunks || chunk >= rightBorder {
					let word = Self.fourPixels(borders[chunk])
					words[start &+ chunk &* 2] = word
					words[start &+ chunk &* 2 &+ 1] = word
				}
			}
			if isBorderOnly {
				return
			}
		}

		let colorsOffset = row.pointee.flashInverted ? 512 : 0
		nibbleMasks.withUnsafeBufferPointer { masks in
			attributeColors.withUnsafeBufferPointer { colors in
				withUnsafeBytes(of: row.pointee.cells) { cells in
					var x = start &+ ZXVideoRow.leftBorderChunks &* 2
					for column in 0..<32 {
						let bits = cells[column]
						let colorIndex = colorsOffset &+ Int(cells[32 &+ column]) &* 2

						// Paper, with ink wherever the mask is set.
						//
						let paperWord = colors[colorIndex]
						let difference = colors[colorIndex &+ 1]
						words[x] = paperWord ^ (difference & masks[Int(bits >> 4)])
						words[x &+ 1] = paperWord ^ (difference & masks[Int(bits & 0x0F)])
						x &+= 2
					}
				}
			}
		}
	}

// The paper and ink-XOR-paper words for every attribute byte.
//
// - Parameters:
//   - flashInverted: Whether FLASH cells show ink as paper.
//
// - Returns: Two words for each attribute, paper first.
//
	private static func attributeColors(flashInverted: Bool) -> [UInt32] {
		var colors: [UInt32] = []
		colors.reserveCapacity(512)
		for attribute in 0..<256 {
			let bright = UInt8(attribute & 0x40) >> 3
			var ink = UInt8(attribute & 0x07) | bright
			var paper = UInt8((attribute >> 3) & 0x07) | bright
			if attribute & 0x80 != 0 && flashInverted {
				swap(&ink, &paper)
			}
			let paperWord = fourPixels(paper)
			colors.append(paperWord)
			colors.append(fourPixels(ink) ^ paperWord)
		}
		return colors
	}

// Four pixels of one colour, as a word.
//
// - Parameters:
//   - index: The colour's palette index.
//
// - Returns: The word.
//
	@inline(__always)
	private static func fourPixels(_ index: UInt8) -> UInt32 {
		UInt32(index) &* 0x0101_0101
	}
}
