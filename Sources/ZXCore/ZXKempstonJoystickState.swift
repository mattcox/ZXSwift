//
//  ZXKempstonJoystickState.swift
//  ZXCore
//
//  Copyright © 2024–2026 Matt Cox. All rights reserved.
//

public struct ZXKempstonJoystickState: OptionSet, Sendable {
	public let rawValue: UInt8

	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

	public static let right = ZXKempstonJoystickState(rawValue: 1 << 0)
	public static let left = ZXKempstonJoystickState(rawValue: 1 << 1)
	public static let down = ZXKempstonJoystickState(rawValue: 1 << 2)
	public static let up = ZXKempstonJoystickState(rawValue: 1 << 3)
	public static let fire = ZXKempstonJoystickState(rawValue: 1 << 4)
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
extension ZXKempstonJoystickState: Codable {
}
#endif
