//
//  ZXVideoRenderer.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import EmulatorKit
import ZXCore

/// Turns the screen memory the machine captured at the end of a frame into
/// an RGBA picture with a plain border.
enum ZXVideoRenderer {
	/// - Parameters:
	///   - screen: The 6,912 bytes of screen memory: the bitmap, then the
	///     attributes.
	///   - frameIndex: The frame number, which sets the FLASH phase: it swaps
	///     every 16 frames.
	static func render(
		screen: [UInt8],
		borderColor: UInt8,
		frameIndex: UInt64,
		timestampCycles: UInt64
	) -> FrameBuffer<UInt32> {
		precondition(screen.count == ZXMachine.screenByteCount, "The screen is 6,912 bytes")

		// Read the geometry and colours once, not per pixel: they live in
		// ZXCore, so each access from here goes through a global accessor.
		let width = ZXScreen.width
		let height = ZXScreen.height
		let borderX = ZXScreen.borderX
		let borderY = ZXScreen.borderY
		let normalPalette = ZXScreen.normalPalette
		let brightPalette = ZXScreen.brightPalette

		var pixels = Array(repeating: normalPalette[Int(borderColor & 0x07)], count: width * height)
		let flashActive = ((frameIndex / 16) & 0x01) == 0x01
		let attributeStart = 32 * ZXScreen.activeHeight

		for y in 0..<ZXScreen.activeHeight {
			// The bitmap's rows are interleaved: the address bits of y go
			// third, row-in-character, then character row.
			let pixelRowOffset = ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)
			let attributeRowOffset = attributeStart + (y >> 3) * 32
			let rowStart = (borderY + y) * width + borderX

			for xByte in 0..<32 {
				let pixelData = screen[pixelRowOffset + xByte]
				let attribute = screen[attributeRowOffset + xByte]

				let bright = (attribute & 0x40) != 0
				let flash = (attribute & 0x80) != 0
				var ink = attribute & 0x07
				var paper = (attribute >> 3) & 0x07

				if flash && flashActive {
					swap(&ink, &paper)
				}

				let palette = bright ? brightPalette : normalPalette
				let inkColor = palette[Int(ink)]
				let paperColor = palette[Int(paper)]

				let start = rowStart + xByte * 8
				for bit in 0..<8 {
					pixels[start + bit] = (pixelData << bit) & 0x80 != 0 ? inkColor : paperColor
				}
			}
		}

		return FrameBuffer(
			width: width,
			height: height,
			pixels: pixels,
			timestampCycles: timestampCycles
		)
	}
}
