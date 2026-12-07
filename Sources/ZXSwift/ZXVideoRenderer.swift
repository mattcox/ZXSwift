//
//  ZXVideoRenderer.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import EmulatorKit
import Z80
import ZXCore

enum ZXVideoRenderer {
	static func render(
		memory: any Z80CompatibleMemoryBus,
		frameIndex: UInt64,
		timestampCycles: UInt64,
		borderColor: UInt8
	) -> FrameBuffer<UInt32> {
		let memoryReader: (UInt16) -> UInt8
		if let memory128 = memory as? ZXMemoryBus128 {
			memoryReader = { address in
				memory128.readDisplayByte(at: address)
			}
		}
		else {
			memoryReader = { address in
				memory.read(address)
			}
		}

		// Read the geometry and colours once, not per pixel: they live in
		// ZXCore, so each access from here goes through a global accessor.
		let width = ZXScreen.width
		let height = ZXScreen.height
		let borderX = ZXScreen.borderX
		let borderY = ZXScreen.borderY
		let normalPalette = ZXScreen.normalPalette
		let brightPalette = ZXScreen.brightPalette

		let borderPixel = normalPalette[Int(borderColor & 0x07)]
		var pixels = Array(repeating: borderPixel, count: width * height)
		let flashActive = ((frameIndex / 16) & 0x01) == 0x01

		for y in 0..<ZXScreen.activeHeight {
			let pixelRowOffset = ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)
			let attributeRowOffset = (y >> 3) * 32

			for xByte in 0..<32 {
				let pixelAddress = UInt16(0x4000 + pixelRowOffset + xByte)
				let attributeAddress = UInt16(0x5800 + attributeRowOffset + xByte)

				let pixelData = memoryReader(pixelAddress)
				let attribute = memoryReader(attributeAddress)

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

				let xStart = borderX + (xByte * 8)
				let yTarget = borderY + y
				for bit in 0..<8 {
					let mask = UInt8(0x80 >> bit)
					let color = (pixelData & mask) != 0 ? inkColor : paperColor
					pixels[(yTarget * width) + xStart + bit] = color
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
