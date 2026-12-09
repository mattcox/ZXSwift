//
//  ZXVideoRow.swift
//  ZXCore
//
//  Created by Matt Cox on 09/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// One row of the picture as the ULA saw it when the row was due: enough to
/// draw it later, anywhere, exactly as it would have been drawn then.
///
/// A row has to be captured at its own T-state, because a program can
/// change the screen or the border at any moment and the rows below show
/// it. Drawing it into pixels can happen any time after, on any thread or
/// processor, with a ``ZXRowRenderer``. The row holds its bytes inline:
/// capturing one allocates nothing, and it can be copied as plain memory.
///
public struct ZXVideoRow: Sendable {
/// The row of the frame, 0 at the top, below ``ZXScreen/height``.
///
	public let row: Int

/// The border colour, 0 to 7.
///
	public let border: UInt8

/// Whether FLASH cells showed ink as paper.
///
	public let flashInverted: Bool

/// The row's 32 bitmap bytes, then its 32 attribute bytes, for a row in the
/// bitmap; zero for a row of border only.
///
	@usableFromInline
	var cells: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0, 0, 0, 0)

/// Captures a row from the screen memory and border as they are now.
///
/// - Parameters:
///   - row: The row of the frame, 0 at the top, below ``ZXScreen/height``.
///   - screen: The 16 KiB RAM bank the ULA is showing.
///   - border: The border colour, 0 to 7.
///   - flashInverted: Whether FLASH cells show ink as paper.
///
	public init(row: Int, screen: UnsafeBufferPointer<UInt8>, border: UInt8, flashInverted: Bool) {
		precondition((0..<ZXScreen.height).contains(row), "Row \(row) is out of range")
		self.row = row
		self.border = border
		self.flashInverted = flashInverted

		let y = row &- ZXScreen.borderY
		guard (0..<ZXScreen.activeHeight).contains(y) else {
			return
		}
		precondition(screen.count >= ZXScreen.screenByteCount, "The screen is too small")

		// The bitmap's rows are interleaved: the address bits of y go third,
		// row-in-character, then character row. The attributes follow the
		// bitmap, one row of 32 per character row.
		//
		let bitmapRow = ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)
		let attributeRow = ZXScreen.bitmapByteCount &+ (y >> 3) &* 32
		let source = UnsafeRawPointer(screen.baseAddress!)
		withUnsafeMutableBytes(of: &cells) { cells in
			cells.baseAddress!.copyMemory(from: source + bitmapRow, byteCount: 32)
			(cells.baseAddress! + 32).copyMemory(from: source + attributeRow, byteCount: 32)
		}
	}

/// Whether the row is border all the way across, above or below the bitmap.
///
	public var isBorderOnly: Bool {
		!(0..<ZXScreen.activeHeight).contains(row &- ZXScreen.borderY)
	}
}
