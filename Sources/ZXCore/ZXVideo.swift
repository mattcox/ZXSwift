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

/// Initialize a new picture, blank, with row 0 next.
///
/// - Parameters:
///   - model: The Spectrum whose timings to use.
///
	public init(model: Model) {
		frame = IndexedFrame(width: ZXScreen.width, height: ZXScreen.height)
		cyclesPerRow = model.cyclesPerLine
		firstRowCycle = (model.firstScreenLine - ZXScreen.borderY + 1) * model.cyclesPerLine
	}

/// The frame T-state at which `row` is drawn.
///
/// - Parameters:
///   - row: The row, 0 at the top of the frame.
///
/// - Returns: The frame T-state.
///
	public func cycle(ofRow row: Int) -> Int {
		firstRowCycle + row * cyclesPerRow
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
		let start = row * ZXScreen.width
		let y = row - ZXScreen.borderY

		frame.pixels.withUnsafeMutableBufferPointer { pixels in
			guard (0..<ZXScreen.activeHeight).contains(y) else {
				for x in start..<(start + ZXScreen.width) {
					pixels[x] = border
				}
				return
			}

			for x in start..<(start + ZXScreen.borderX) {
				pixels[x] = border
			}
			let rightBorder = start + ZXScreen.borderX + ZXScreen.activeWidth
			for x in rightBorder..<(start + ZXScreen.width) {
				pixels[x] = border
			}

			// The bitmap's rows are interleaved: the address bits of y go
			// third, row-in-character, then character row. The attributes
			// follow the bitmap, one row of 32 per character row.
			//
			let bitmapRow = ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)
			let attributeRow = ZXScreen.bitmapByteCount + (y >> 3) * 32
			var x = start + ZXScreen.borderX
			for column in 0..<32 {
				let bits = screen[bitmapRow + column]
				let attribute = screen[attributeRow + column]

				let bright = (attribute & 0x40) >> 3
				var ink = (attribute & 0x07) | bright
				var paper = ((attribute >> 3) & 0x07) | bright
				if attribute & 0x80 != 0 && flashInverted {
					swap(&ink, &paper)
				}

				var mask: UInt8 = 0x80
				while mask != 0 {
					pixels[x] = bits & mask != 0 ? ink : paper
					x += 1
					mask >>= 1
				}
			}
		}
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
