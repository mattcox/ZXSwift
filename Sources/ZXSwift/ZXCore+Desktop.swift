//
//  ZXCore+Desktop.swift
//  ZXSwift
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Foundation
@_exported import ZXCore

// The parts of ZXCore's types that need Foundation or the bundled ROMs, so
// only desktop builds have them. ZXSwift re-exports ZXCore, so apps that
// import ZXSwift see one API.
//

public extension Model {
/// Initialize a new model from a command-line argument such as "48k".
///
/// - Parameters:
///   - argument: The argument. Case and surrounding spaces don't matter.
///
	init?(argument: String) {
		switch argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "16k", "16", "spectrum16k", "spectrum16":
				self = .spectrum16K
			case "48k", "48", "spectrum48k", "spectrum48":
				self = .spectrum48K
			case "128k", "128", "spectrum128k", "spectrum128":
				self = .spectrum128k
			case "+2", "plus2", "spectrumplus2":
				self = .spectrumPlus2
			case "+2a", "plus2a", "+2b", "plus2b", "spectrumplus2a":
				self = .spectrumPlus2A
			case "+3", "plus3", "spectrumplus3":
				self = .spectrumPlus3
			default:
				return nil
		}
	}

/// The name of the model's ROM in this package's resources.
///
	var romResourceName: String {
		switch self {
			case .spectrum16K:
				"ZXSpectrum16"
			case .spectrum48K:
				"ZXSpectrum48"
			case .spectrum128k:
				"ZXSpectrum128"
			case .spectrumPlus2:
				"ZXSpectrumPlus2"
			case .spectrumPlus2A, .spectrumPlus3:
				"ZXSpectrumPlus3"
		}
	}
}

public extension ZXKey {
/// Initialize a new key from a command-line argument such as "enter" or
/// "a".
///
/// - Parameters:
///   - argument: The argument. Case and surrounding spaces don't matter.
///
	init?(argument: String) {
		switch argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "caps", "capsshift", "caps-shift", "shift":
				self = .capsShift
			case "sym", "symbol", "symbolshift", "symbol-shift":
				self = .symbolShift
			case "enter", "return":
				self = .enter
			case "space", "spacebar":
				self = .space
			case "a": self = .a
			case "b": self = .b
			case "c": self = .c
			case "d": self = .d
			case "e": self = .e
			case "f": self = .f
			case "g": self = .g
			case "h": self = .h
			case "i": self = .i
			case "j": self = .j
			case "k": self = .k
			case "l": self = .l
			case "m": self = .m
			case "n": self = .n
			case "o": self = .o
			case "p": self = .p
			case "q": self = .q
			case "r": self = .r
			case "s": self = .s
			case "t": self = .t
			case "u": self = .u
			case "v": self = .v
			case "w": self = .w
			case "x": self = .x
			case "y": self = .y
			case "z": self = .z
			case "0": self = .num0
			case "1": self = .num1
			case "2": self = .num2
			case "3": self = .num3
			case "4": self = .num4
			case "5": self = .num5
			case "6": self = .num6
			case "7": self = .num7
			case "8": self = .num8
			case "9": self = .num9
			default:
				return nil
		}
	}
}

public extension ZXSnapshotFile {
/// Reads a `.sna`, `.z80` or `.szx` snapshot file, working out its format
/// from its contents.
///
/// - Parameters:
///   - data: The whole file.
///
/// - Throws: ``ZXError/invalidSnapshot(reason:)`` if it can't be read.
///
	init(data: Data) throws {
		do {
			try self.init(bytes: [UInt8](data), inflate: ZXTapeImage.inflateZlib)
		}
		catch {
			throw ZXError.invalidSnapshot(reason: error.reason)
		}
	}
}
