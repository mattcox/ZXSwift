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

	/// The bitmap's size in screen memory. The attributes follow it.
	public static let bitmapByteCount = 6_144

	/// The bitmap and the attributes, from the start of the screen bank.
	public static let screenByteCount = 6_912

	/// The 16 colours as `0xAARRGGBB`, indexed as ``ZXVideo`` draws them: the
	/// eight at normal brightness, then the eight with BRIGHT set. Bright black
	/// is still black.
	public static let palette: [UInt32] = [
		0xFF000000, // black
		0xFF0000C0, // blue
		0xFFC00000, // red
		0xFFC000C0, // magenta
		0xFF00C000, // green
		0xFF00C0C0, // cyan
		0xFFC0C000, // yellow
		0xFFC0C0C0, // white
		0xFF000000,
		0xFF0000FF,
		0xFFFF0000,
		0xFFFF00FF,
		0xFF00FF00,
		0xFF00FFFF,
		0xFFFFFF00,
		0xFFFFFFFF
	]
}
