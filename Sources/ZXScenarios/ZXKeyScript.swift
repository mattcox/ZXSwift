//
//  ZXKeyScript.swift
//  ZXScenarios
//
//  Created by Matt Cox on 06/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorTesting
import ZXSwift

/// A key script for a Spectrum.
///
public typealias ZXKeyScript = KeyScript<ZXKey>

extension KeyScript where Key == ZXKey {
/// Types plain text one character at a time.
///
/// This suits the 128K editor, where keywords are spelled out letter by
/// letter. For 48K BASIC, where keywords come from single key presses,
/// use ``press(_:)`` with the keyword's key instead.
///
/// - Parameters:
///   - text: The text. Characters with no key are skipped.
///
	public mutating func type(_ text: String) {
		for character in text {
			guard let keys = Self.keys(for: character) else {
				preconditionFailure("No Spectrum key mapping for character '\(character)'")
			}
			press(keys)
		}
	}

/// The keys that produce a character in L (lower case) mode.
///
/// - Parameters:
///   - character: The character.
///
/// - Returns: The keys to hold together, or `nil` if no keys type it.
///
	static func keys(for character: Character) -> [ZXKey]? {
		switch character {
			case "a": return [.a]
			case "b": return [.b]
			case "c": return [.c]
			case "d": return [.d]
			case "e": return [.e]
			case "f": return [.f]
			case "g": return [.g]
			case "h": return [.h]
			case "i": return [.i]
			case "j": return [.j]
			case "k": return [.k]
			case "l": return [.l]
			case "m": return [.m]
			case "n": return [.n]
			case "o": return [.o]
			case "p": return [.p]
			case "q": return [.q]
			case "r": return [.r]
			case "s": return [.s]
			case "t": return [.t]
			case "u": return [.u]
			case "v": return [.v]
			case "w": return [.w]
			case "x": return [.x]
			case "y": return [.y]
			case "z": return [.z]
			case "0": return [.num0]
			case "1": return [.num1]
			case "2": return [.num2]
			case "3": return [.num3]
			case "4": return [.num4]
			case "5": return [.num5]
			case "6": return [.num6]
			case "7": return [.num7]
			case "8": return [.num8]
			case "9": return [.num9]
			case " ": return [.space]
			case "\n": return [.enter]
			case "=": return [.symbolShift, .l]
			case ":": return [.symbolShift, .z]
			case ";": return [.symbolShift, .o]
			case ",": return [.symbolShift, .n]
			case ".": return [.symbolShift, .m]
			case "^": return [.symbolShift, .h]
			case "\"": return [.symbolShift, .p]
			case "+": return [.symbolShift, .k]
			case "-": return [.symbolShift, .j]
			case "*": return [.symbolShift, .b]
			case "/": return [.symbolShift, .v]
			default: return nil
		}
	}
}
