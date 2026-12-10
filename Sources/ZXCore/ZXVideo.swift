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
/// Each of the frame's 256 rows is drawn as the beam crosses it, 8 pixels
/// every 4 T-states, from the screen memory and border colour as they are
/// at each moment. So a program that changes the border or the screen
/// partway through the frame changes only what the beam hasn't reached,
/// as on a real Spectrum: border stripes from tape loading show up, and so
/// do a split screen and attributes rewritten just ahead of the beam for
/// more colours in a cell.
///
/// Drawing a row is two steps, which can be taken apart: capturing it,
/// which has to happen before the beam reaches it, after which a
/// ``ZXBeam`` keeps it up to date until the beam has crossed it; and
/// rendering it into pixels (``render(_:)``), which can happen any time
/// after, or elsewhere with a ``ZXRowRenderer`` of its own. ``ZXMachine``
/// does both as the frame goes by. ``drawNextRow(screen:border:flashInverted:)``
/// does both at once, for a row nothing changes partway across.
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

/// The frame T-state at which the beam reaches row 0's first chunk, at
/// the left edge of the border.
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
		firstRowCycle = model.topLeftPixelCycle - ZXScreen.borderY * model.cyclesPerLine - ZXVideoRow.leftBorderChunks * ZXBeam.cyclesPerChunk
	}

/// The frame T-state at which the beam reaches `row`'s first chunk.
///
/// - Parameters:
///   - row: The row, 0 at the top of the frame.
///
/// - Returns: The frame T-state.
///
	public func cycle(ofRow row: Int) -> Int {
		firstRowCycle &+ row &* cyclesPerRow
	}

/// The frame T-state at which `row` is captured: as the beam finishes the
/// row above, early enough that no instruction can run on past the row's
/// start before it is captured. Changes between the two reach every chunk.
///
/// - Parameters:
///   - row: The row, 0 at the top of the frame.
///
/// - Returns: The frame T-state.
///
	public func captureCycle(ofRow row: Int) -> Int {
		cycle(ofRow: row) &- (cyclesPerRow &- ZXBeam.cyclesToCrossRow)
	}

/// Captures ``nextRow`` from the screen memory and border as they are now,
/// and moves on to the one below. Call it before the beam reaches the row,
/// at ``captureCycle(ofRow:)``.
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
		withUnsafePointer(to: row) { row in
			render(rowAt: row)
		}
	}

/// Draws a row into ``frame``, from where the row is stored: the same as
/// ``render(_:)``, without copying the row to pass it.
///
/// - Parameters:
///   - row: The row.
///
	public mutating func render(rowAt row: UnsafePointer<ZXVideoRow>) {
		frame.pixels.withUnsafeMutableBufferPointer { pixels in
			renderer.render(rowAt: row, into: pixels)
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
