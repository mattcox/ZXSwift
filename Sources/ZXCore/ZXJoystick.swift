//
//  ZXJoystick.swift
//  ZXCore
//
//  Created by Matt Cox on 10/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// The joysticks a Spectrum reads, and how.
///
/// A Kempston interface has a port of its own, `1F`. The others press keys,
/// so any game that lets the player pick keys can use them, as Fuse has
/// them:
///
/// | Joystick   | Left | Right | Up | Down | Fire |
/// |------------|------|-------|----|------|------|
/// | Sinclair 1 | 6    | 7     | 9  | 8    | 0    |
/// | Sinclair 2 | 1    | 2     | 4  | 3    | 5    |
/// | Cursor     | 5    | 8     | 7  | 6    | 0    |
///
/// The Sinclair joysticks are the Interface 2's two ports, and the +2, +2A
/// and +3's own. Sinclair 1 is the Interface 2's port 1, which is the +2's
/// right-hand port. The Cursor joystick is the Protek and AGF interfaces',
/// which follow the arrows on the 5 to 8 keys.
///
public enum ZXJoystick: String, CaseIterable, Sendable {
/// A Kempston interface, on port `1F`.
///
	case kempston

/// Sinclair's joystick port 1, on keys 6 to 0.
///
	case sinclair1

/// Sinclair's joystick port 2, on keys 1 to 5.
///
	case sinclair2

/// A Cursor joystick, on keys 5 to 8 and 0.
///
	case cursor

/// The joystick's name, as a menu would show it.
///
	public var displayName: String {
		switch self {
			case .kempston:
				"Kempston"
			case .sinclair1:
				"Sinclair 1"
			case .sinclair2:
				"Sinclair 2"
			case .cursor:
				"Cursor"
		}
	}

/// The keys the joystick presses, or `nil` for the Kempston, which doesn't.
///
	public var keys: (left: ZXKey, right: ZXKey, up: ZXKey, down: ZXKey, fire: ZXKey)? {
		switch self {
			case .kempston:
				nil
			case .sinclair1:
				(.num6, .num7, .num9, .num8, .num0)
			case .sinclair2:
				(.num1, .num2, .num4, .num3, .num5)
			case .cursor:
				(.num5, .num8, .num7, .num6, .num0)
		}
	}

/// The keys held for a state of the joystick: none for the Kempston.
///
/// - Parameters:
///   - state: The directions and fire button held.
///
/// - Returns: The keys.
///
	public func keys(for state: ZXJoystickState) -> [ZXKey] {
		guard let keys else {
			return []
		}
		var held: [ZXKey] = []
		if state.contains(.left) {
			held.append(keys.left)
		}
		if state.contains(.right) {
			held.append(keys.right)
		}
		if state.contains(.up) {
			held.append(keys.up)
		}
		if state.contains(.down) {
			held.append(keys.down)
		}
		if state.contains(.fire) {
			held.append(keys.fire)
		}
		return held
	}
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in
// input movies and snapshots.
//
extension ZXJoystick: Codable {
}
#endif
