//
//  ROMProvider.swift
//  ZXSwift
//
//  Created by Matt Cox on 31/03/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Foundation

/// A source capable of providing ROM bytes for a specific Spectrum model.
///
public protocol ROMProvider {
/// The ROM for a model.
///
/// - Parameters:
///   - model: The model.
///
/// - Returns: The ROM, ``Model/romSize`` bytes.
///
/// - Throws: An error if it can't be found.
///
	func romData(for model: Model) throws -> Data
}

/// A ROM provider that loads bundled ROM resources from this module.
///
public struct BundleROMProvider: ROMProvider {
/// Initialize a new provider.
///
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
///
public struct StaticROMProvider: ROMProvider {
	private let roms: [Model: Data]

/// Initialize a new provider.
///
/// - Parameters:
///   - roms: The ROM for each model it provides.
///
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
