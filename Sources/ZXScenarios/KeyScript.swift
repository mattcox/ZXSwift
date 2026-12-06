//
//  KeyScript.swift
//  ZXScenarios
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import ZXSwift

/// A deterministic sequence of keyboard actions, measured in host frames.
///
/// The Spectrum ROM scans the keyboard on each interrupt and needs a key to be
/// held for a couple of frames, then released, before it accepts the next one.
/// A key script turns "type these keys" into exactly which keys are down on
/// each host frame, so every run of a scenario sees identical input.
public struct KeyScript: Sendable {
	/// One thing that happens on the keyboard.
	public enum Step: Sendable {
		/// Hold these keys together, then release them all.
		case press([ZXKey])
		/// Do nothing for this many host frames.
		case wait(frames: Int)
	}

	/// How long each key press is held, in host frames.
	public static let holdFrames = 4

	/// How long the keyboard stays idle after each key press, in host frames.
	public static let releaseFrames = 4

	public private(set) var steps: [Step]

	public init(_ steps: [Step] = []) {
		self.steps = steps
	}

	/// The total number of host frames the script takes.
	public var frameCount: Int {
		steps.reduce(0) { total, step in
			switch step {
				case .press:
					return total + Self.holdFrames + Self.releaseFrames
				case .wait(let frames):
					return total + frames
			}
		}
	}

	/// Expands the script into the set of keys held down on each host frame.
	public func keysByFrame() -> [[ZXKey]] {
		var frames: [[ZXKey]] = []
		frames.reserveCapacity(frameCount)
		for step in steps {
			switch step {
				case .press(let keys):
					frames.append(contentsOf: repeatElement(keys, count: Self.holdFrames))
					frames.append(contentsOf: repeatElement([], count: Self.releaseFrames))
				case .wait(let count):
					frames.append(contentsOf: repeatElement([], count: count))
			}
		}
		return frames
	}

	public mutating func wait(frames: Int) {
		steps.append(.wait(frames: frames))
	}

	public mutating func press(_ keys: ZXKey...) {
		steps.append(.press(keys))
	}

	/// Types plain text one character at a time.
	///
	/// This suits the 128K editor, where keywords are spelled out letter by
	/// letter. For 48K BASIC, where keywords come from single key presses,
	/// use ``press(_:)`` with the keyword's key instead.
	public mutating func type(_ text: String) {
		for character in text {
			guard let keys = Self.keys(for: character) else {
				preconditionFailure("No Spectrum key mapping for character '\(character)'")
			}
			steps.append(.press(keys))
		}
	}

	/// The keys that produce a character in L (lower case) mode.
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
