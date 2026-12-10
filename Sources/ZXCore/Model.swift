//
//  Model.swift
//  ZXCore
//
//  Created by Matt Cox on 30/03/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// A Spectrum model, and the hardware facts that differ between them.
///
public enum Model {
/// The original 16K Spectrum.
///
	case spectrum16K

/// The 48K Spectrum and Spectrum+.
///
	case spectrum48K

/// The Spectrum 128, with paged RAM and an AY sound chip.
///
	case spectrum128k

/// The grey Spectrum +2: a 128K with a built-in tape deck and its own ROMs.
///
	case spectrumPlus2

/// The black Spectrum +2A (and +2B): the +3's machine, without the disk
/// drive. Four ROMs, more ways to page the RAM, and different contention.
///
	case spectrumPlus2A

/// The Spectrum +3: the +2A with a 3-inch disk drive.
///
	case spectrumPlus3
}

extension Model: CaseIterable {

}

extension Model: Hashable {

}

extension Model: Sendable {

}

// The hardware facts are `@inlinable` because the machine loop reads some of
// them on every instruction; inlined, each one folds down to a constant.
//
public extension Model {
/// The model's short name, such as "48K".
///
	var displayName: String {
		switch self {
			case .spectrum16K:
				"16K"
			case .spectrum48K:
				"48K"
			case .spectrum128k:
				"128K"
			case .spectrumPlus2:
				"+2"
			case .spectrumPlus2A:
				"+2A"
			case .spectrumPlus3:
				"+3"
		}
	}

/// The RAM, in bytes.
///
	@inlinable
	var ramSize: Int {
		switch self {
			case .spectrum16K:
				16 * 1024
			case .spectrum48K:
				48 * 1024
			case .spectrum128k, .spectrumPlus2, .spectrumPlus2A, .spectrumPlus3:
				128 * 1024
		}
	}

/// The ROM, in bytes: one 16 KiB ROM, two on the 128K and +2, or four on
/// the +2A and +3.
///
	@inlinable
	var romSize: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				16 * 1024
			case .spectrum128k, .spectrumPlus2:
				32 * 1024
			case .spectrumPlus2A, .spectrumPlus3:
				64 * 1024
		}
	}

/// How the RAM and ROMs are paged.
///
	@inlinable
	var paging: Paging {
		switch self {
			case .spectrum16K, .spectrum48K:
				.none
			case .spectrum128k, .spectrumPlus2:
				.spectrum128
			case .spectrumPlus2A, .spectrumPlus3:
				.plus3
		}
	}

/// Whether the model has an AY sound chip.
///
	@inlinable
	var hasAY: Bool {
		paging != .none
	}

/// Whether the model is built around Amstrad's gate array, as the +2A and
/// +3 are: the ULA delays only memory accesses, with its own pattern, and
/// a port nothing answers reads `FF`.
///
	@inlinable
	var hasGateArray: Bool {
		paging == .plus3
	}

/// Whether the model has a disk controller and drive: the +3.
///
	@inlinable
	var hasDiskDrive: Bool {
		self == .spectrumPlus3
	}

/// The T-states from one frame interrupt to the next.
///
	@inlinable
	var cyclesPerFrame: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				69_888
			case .spectrum128k, .spectrumPlus2, .spectrumPlus2A, .spectrumPlus3:
				70_908
		}
	}

/// Cycle budget for a host-driven 60Hz update slice.
///
	@inlinable
	var hostFrameCycleBudget60Hz: Int {
		cpuClockHz / 60
	}

/// The CPU clock, in hertz.
///
	@inlinable
	var cpuClockHz: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				3_500_000
			case .spectrum128k, .spectrumPlus2, .spectrumPlus2A, .spectrumPlus3:
				3_546_900
		}
	}

/// The rate the machine makes sound samples at, in hertz.
///
	@inlinable
	var audioSampleRate: Int {
		44_100
	}
}

/// How a model pages its RAM and ROMs.
///
public enum Paging: Sendable {
/// No paging: the 16K and 48K.
///
	case none

/// The 128K and +2: port `7FFD` picks the RAM bank at `C000`, the ROM, and
/// the screen.
///
	case spectrum128

/// The +2A and +3: port `7FFD` as on the 128K, and port `1FFD` the high bit
/// of the ROM, or one of four all-RAM layouts.
///
	case plus3
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
//
extension Model: Codable {
}
#endif
