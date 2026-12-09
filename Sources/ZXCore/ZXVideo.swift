//
//  ZXVideo.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit

/// The ULA's picture, drawn a row at a time as the frame goes by.
///
/// Each of the frame's 256 rows is drawn at the end of the scanline it
/// shows, from the screen memory and border colour as they are then. So a
/// program that changes the border or the screen part way down the frame
/// changes only the rows below, as on a real Spectrum: border stripes from
/// tape loading show up, and so does a split screen.
///
/// The frame is indexed: each pixel is one of the 16 colours in
/// ``ZXScreen/palette``, 0 to 7 at normal brightness and 8 to 15 bright.
/// Nothing is allocated while the frame is drawn.
///
public struct ZXVideo: Sendable {
/// The picture. It is finished when the machine's frame ends, and the
/// next frame starts overwriting it from the top at row 0's scanline.
///
	public var frame: IndexedFrame

/// The row drawn next, or ``ZXScreen/height`` once every row has been.
///
	public var nextRow = 0

/// The frame T-state at which row 0 is drawn: the end of its scanline.
///
	public let firstRowCycle: Int

/// The T-states between rows.
///
	public let cyclesPerRow: Int

// For each 4 bits of a bitmap byte, a mask over 4 pixels: 0xFF in each
// pixel whose bit is set, the leftmost pixel from the highest bit. Rows
// are drawn 4 pixels to a word, blending ink and paper through these.
//
	private let nibbleMasks: [UInt32]

// For each attribute byte, its paper as four pixels, then its ink XOR its
// paper, so a cell is drawn without working its colours out each time:
// 512 words as FLASH cells normally show, then 512 with them inverted.
//
	private let attributeColors: [UInt32]

/// Initialize a new picture, blank, with row 0 next.
///
/// - Parameters:
///   - model: The Spectrum whose timings to use.
///
	public init(model: Model) {
		frame = IndexedFrame(width: ZXScreen.width, height: ZXScreen.height)
		cyclesPerRow = model.cyclesPerLine
		firstRowCycle = (model.firstScreenLine - ZXScreen.borderY + 1) * model.cyclesPerLine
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

/// The frame T-state at which `row` is drawn.
///
/// - Parameters:
///   - row: The row, 0 at the top of the frame.
///
/// - Returns: The frame T-state.
///
	public func cycle(ofRow row: Int) -> Int {
		firstRowCycle &+ row &* cyclesPerRow
	}

/// Draws ``nextRow`` and moves on to the one below.
///
/// - Parameters:
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells currently show ink as paper.
///
	public mutating func drawNextRow(screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool) {
		let row = nextRow
		nextRow += 1
		let y = row - ZXScreen.borderY
		let borderWord = Self.fourPixels(border)

		// Four pixels at a time: a row is 80 words, each border 8, and
		// each byte of the bitmap two.
		//
		let wordsPerRow = ZXScreen.width / 4
		let start = row &* wordsPerRow
		let borderWords = ZXScreen.borderX / 4

		let colorsOffset = flashInverted ? 512 : 0

		nibbleMasks.withUnsafeBufferPointer { masks in
			attributeColors.withUnsafeBufferPointer { colors in
				frame.pixels.withUnsafeMutableBufferPointer { pixels in
					pixels.withMemoryRebound(to: UInt32.self) { words in
						guard (0..<ZXScreen.activeHeight).contains(y) else {
							for x in start..<(start + wordsPerRow) {
								words[x] = borderWord
							}
							return
						}

						for x in start..<(start + borderWords) {
							words[x] = borderWord
						}
						for x in (start + wordsPerRow - borderWords)..<(start + wordsPerRow) {
							words[x] = borderWord
						}

						// The bitmap's rows are interleaved: the address bits
						// of y go third, row-in-character, then character row.
						// The attributes follow the bitmap, one row of 32 per
						// character row.
						//
						let bitmapRow = ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)
						let attributeRow = ZXScreen.bitmapByteCount + (y >> 3) * 32
						var x = start + borderWords
						for column in 0..<32 {
							let bits = screen[bitmapRow + column]
							let colorIndex = colorsOffset &+ Int(screen[attributeRow + column]) &* 2

							// Paper, with ink wherever the mask is set.
							//
							let paperWord = colors[colorIndex]
							let difference = colors[colorIndex &+ 1]
							words[x] = paperWord ^ (difference & masks[Int(bits >> 4)])
							words[x + 1] = paperWord ^ (difference & masks[Int(bits & 0x0F)])
							x += 2
						}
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

extension Model {
/// The scanline that shows the bitmap's first row. The 64 lines above it
/// (63 on the 128K) are top border and vertical retrace.
///
	public var firstScreenLine: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				64
			case .spectrum128k:
				63
		}
	}
}
