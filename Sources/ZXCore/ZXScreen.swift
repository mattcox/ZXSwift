//
//  ZXScreen.swift
//  ZXCore
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// The size of the Spectrum's picture and its colours.
public enum ZXScreen {
	/// The output frame, including the border.
	public static let width = 320
	public static let height = 256

	/// The 256 × 192 bitmap area in the middle of the frame.
	public static let activeWidth = 256
	public static let activeHeight = 192

	/// Where the bitmap area starts in the frame.
	public static let borderX = (width - activeWidth) / 2
	public static let borderY = (height - activeHeight) / 2

	/// The eight colours at normal brightness, as `0xAARRGGBB`.
	public static let normalPalette: [UInt32] = [
		0xFF000000, // black
		0xFF0000C0, // blue
		0xFFC00000, // red
		0xFFC000C0, // magenta
		0xFF00C000, // green
		0xFF00C0C0, // cyan
		0xFFC0C000, // yellow
		0xFFC0C0C0  // white
	]

	/// The eight colours with BRIGHT set. Bright black is still black.
	public static let brightPalette: [UInt32] = [
		0xFF000000,
		0xFF0000FF,
		0xFFFF0000,
		0xFFFF00FF,
		0xFF00FF00,
		0xFF00FFFF,
		0xFFFFFF00,
		0xFFFFFFFF
	]

	/// A colour from its 3-bit index (the low 3 bits of `index` are used).
	public static func color(index: UInt8, bright: Bool) -> UInt32 {
		let paletteIndex = Int(index & 0x07)
		return bright ? brightPalette[paletteIndex] : normalPalette[paletteIndex]
	}
}
