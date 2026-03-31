//
//  ZXVideoRenderer.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import EmulatorKit
import Z80

enum ZXVideoRenderer {
	static let width = 320
	static let height = 256
	static let activeWidth = 256
	static let activeHeight = 192
	static let borderX = (width - activeWidth) / 2
	static let borderY = (height - activeHeight) / 2

	private static let normalPalette: [UInt32] = [
		0xFF000000,
		0xFF0000C0,
		0xFFC00000,
		0xFFC000C0,
		0xFF00C000,
		0xFF00C0C0,
		0xFFC0C000,
		0xFFC0C0C0
	]

	private static let brightPalette: [UInt32] = [
		0xFF000000,
		0xFF0000FF,
		0xFFFF0000,
		0xFFFF00FF,
		0xFF00FF00,
		0xFF00FFFF,
		0xFFFFFF00,
		0xFFFFFFFF
	]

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

		let borderPixel = paletteColor(index: borderColor, bright: false)
		var pixels = Array(repeating: borderPixel, count: width * height)
		let flashActive = ((frameIndex / 16) & 0x01) == 0x01

		for y in 0..<activeHeight {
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

				let inkColor = paletteColor(index: ink, bright: bright)
				let paperColor = paletteColor(index: paper, bright: bright)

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

	private static func paletteColor(index: UInt8, bright: Bool) -> UInt32 {
		let paletteIndex = Int(index & 0x07)
		if bright {
			return brightPalette[paletteIndex]
		}
		return normalPalette[paletteIndex]
	}
}
