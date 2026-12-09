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
/// Drawing a row is two steps, which can be taken apart: capturing it
/// (``captureNextRow(screen:border:flashInverted:)``), which has to happen
/// when the row is due, and rendering it into pixels (``render(_:)``),
/// which can happen any time after, or elsewhere with a ``ZXRowRenderer``
/// of its own. ``drawNextRow(screen:border:flashInverted:)`` does both.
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

/// Draws captured rows into ``frame``.
///
	public let renderer = ZXRowRenderer()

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
		firstRowCycle &+ row &* cyclesPerRow
	}

/// Captures ``nextRow`` from the screen memory and border as they are now,
/// and moves on to the one below. Call it when the row is due, at
/// ``cycle(ofRow:)``.
///
/// - Parameters:
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells currently show ink as paper.
///
/// - Returns: The row, ready to render.
///
	public mutating func captureNextRow(screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool) -> ZXVideoRow {
		let row = ZXVideoRow(row: nextRow, screen: screen, border: border, flashInverted: flashInverted)
		nextRow &+= 1
		return row
	}

/// Renders a captured row into ``frame``.
///
/// - Parameters:
///   - row: The row, as captured.
///
	public mutating func render(_ row: ZXVideoRow) {
		frame.pixels.withUnsafeMutableBufferPointer { pixels in
			renderer.render(row, into: pixels)
		}
	}

/// Captures ``nextRow`` and renders it at once, then moves on to the one
/// below.
///
/// - Parameters:
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells currently show ink as paper.
///
	public mutating func drawNextRow(screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool) {
		render(captureNextRow(screen: screen, border: border, flashInverted: flashInverted))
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
