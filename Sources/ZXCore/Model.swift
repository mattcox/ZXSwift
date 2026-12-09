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
			case .spectrum128k:
				128 * 1024
		}
	}

/// The ROM, in bytes: one 16 KiB ROM, or two on the 128K.
///
	@inlinable
	var romSize: Int {
		switch self {
			case .spectrum16K:
				16 * 1024
			case .spectrum48K:
				16 * 1024
			case .spectrum128k:
				32 * 1024
		}
	}

/// The T-states from one frame interrupt to the next.
///
	@inlinable
	var cyclesPerFrame: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				69_888
			case .spectrum128k:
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
			case .spectrum128k:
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

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
//
extension Model: Codable {
}
#endif
