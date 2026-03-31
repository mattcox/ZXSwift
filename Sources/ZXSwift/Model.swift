//
//  Model.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import Foundation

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

extension Model: Codable {

}

public extension Model {
	init?(argument: String) {
		switch argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
			case "16k", "16", "spectrum16k", "spectrum16":
				self = .spectrum16K
			case "48k", "48", "spectrum48k", "spectrum48":
				self = .spectrum48K
			case "128k", "128", "spectrum128k", "spectrum128":
				self = .spectrum128k
			default:
				return nil
		}
	}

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

	var romResourceName: String {
		switch self {
			case .spectrum16K:
				"ZXSpectrum16"
			case .spectrum48K:
				"ZXSpectrum48"
			case .spectrum128k:
				"ZXSpectrum128"
		}
	}

	var cyclesPerFrame: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				69_888
			case .spectrum128k:
				70_908
		}
	}

	/// Cycle budget for a host-driven 60Hz update slice.
	var hostFrameCycleBudget60Hz: Int {
		cpuClockHz / 60
	}

	var cpuClockHz: Int {
		switch self {
			case .spectrum16K, .spectrum48K:
				3_500_000
			case .spectrum128k:
				3_546_900
		}
	}

	var audioSampleRate: Int {
		44_100
	}
}
