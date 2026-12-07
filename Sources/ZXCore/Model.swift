//
//  Model.swift
//  ZXCore
//
//  Copyright © 2024–2026 Matt Cox. All rights reserved.
//

/// A Spectrum model, and the hardware facts that differ between them.
public enum Model {
	case spectrum16K
	case spectrum48K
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
public extension Model {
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
	@inlinable
	var hostFrameCycleBudget60Hz: Int {
		cpuClockHz / 60
	}

	@inlinable
	var cpuClockHz: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				3_500_000
			case .spectrum128k:
				3_546_900
		}
	}

	@inlinable
	var audioSampleRate: Int {
		44_100
	}
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
extension Model: Codable {
}
#endif
