//
//  ROMProvider.swift
//  ZXSwift
//
//  Created by Codex on 2026-03-30.
//

import Foundation

/// A source capable of providing ROM bytes for a specific Spectrum model.
public protocol ROMProvider {
	func romData(for model: Model) throws -> Data
}

/// A ROM provider that loads bundled ROM resources from this module.
public struct BundleROMProvider: ROMProvider {
	public init() {

	}

	public func romData(for model: Model) throws -> Data {
		guard let url = Bundle.module.url(forResource: model.romResourceName, withExtension: "rom") else {
			throw ZXError.romNotFound(model)
		}

		return try Data(contentsOf: url)
	}
}

/// A ROM provider backed by in-memory ROM data.
public struct StaticROMProvider: ROMProvider {
	private let roms: [Model: Data]

	public init(roms: [Model: Data]) {
		self.roms = roms
	}

	public func romData(for model: Model) throws -> Data {
		guard let data = roms[model] else {
			throw ZXError.romNotFound(model)
		}

		return data
	}
}
