//
//  ZXKempstonJoystickState.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// The directions and fire button held on a Kempston joystick, as its
/// interface reads on port `1F`.
///
public struct ZXKempstonJoystickState: OptionSet, Sendable {
	public let rawValue: UInt8

	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

/// Right, bit 0.
///
	public static let right = ZXKempstonJoystickState(rawValue: 1 << 0)

/// Left, bit 1.
///
	public static let left = ZXKempstonJoystickState(rawValue: 1 << 1)

/// Down, bit 2.
///
	public static let down = ZXKempstonJoystickState(rawValue: 1 << 2)

/// Up, bit 3.
///
	public static let up = ZXKempstonJoystickState(rawValue: 1 << 3)

/// Fire, bit 4.
///
	public static let fire = ZXKempstonJoystickState(rawValue: 1 << 4)
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
//
extension ZXKempstonJoystickState: Codable {
}
#endif
