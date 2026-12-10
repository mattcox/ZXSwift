//
//  ZXError.swift
//  ZXSwift
//
//  Created by Matt Cox on 06/06/2024.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// What can go wrong running a Spectrum.
///
public enum ZXError: Error {
/// Something failed.
///
	case failed

/// There is no ROM for the model.
///
	case romNotFound(Model)

/// The ROM is the wrong size for the model.
///
	case invalidROMSize(model: Model, expected: Int, actual: Int)

/// A tape file couldn't be parsed.
///
	case invalidTapeImage(reason: String)

/// A disk image couldn't be parsed.
///
	case invalidDiskImage(reason: String)

/// The model has no disk drive: only the +3 does.
///
	case noDiskDrive(Model)

/// A snapshot can't be restored into this machine.
///
	case invalidSnapshot(reason: String)

/// An input recording couldn't be read, or can't be played on this
/// machine.
///
	case invalidRecording(reason: String)
}

extension ZXError: Equatable {

}

extension ZXError: Sendable {

}
