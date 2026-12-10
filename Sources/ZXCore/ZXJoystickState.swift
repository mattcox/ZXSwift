//
//  ZXJoystickState.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// The directions and fire button held on a joystick. The bits are as a
/// Kempston interface reads them on port `1F`; the other joysticks, which
/// press keys, use the same state.
///
public struct ZXJoystickState: OptionSet, Sendable {
	public let rawValue: UInt8

	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

/// Right, bit 0.
///
	public static let right = ZXJoystickState(rawValue: 1 << 0)

/// Left, bit 1.
///
	public static let left = ZXJoystickState(rawValue: 1 << 1)

/// Down, bit 2.
///
	public static let down = ZXJoystickState(rawValue: 1 << 2)

/// Up, bit 3.
///
	public static let up = ZXJoystickState(rawValue: 1 << 3)

/// Fire, bit 4.
///
	public static let fire = ZXJoystickState(rawValue: 1 << 4)
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
//
extension ZXJoystickState: Codable {
}
#endif
