//
//  ZXDisk.swift
//  ZXSwift
//
//  Created by Matt Cox on 10/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Foundation
@_exported import UPD765

// Disk images are parsed in the UPD765 package, on byte arrays. This adds
// files as `Data`, for a desktop host.
//

extension DiskImage {
/// Parses a `.dsk` file, standard or extended.
///
/// - Parameters:
///   - data: The whole file.
///
/// - Throws: ``ZXError/invalidDiskImage(reason:)`` if it can't be parsed.
///
	public init(data: Data) throws {
		do {
			try self.init(bytes: [UInt8](data))
		}
		catch {
			throw ZXError.invalidDiskImage(reason: error.reason)
		}
	}

/// The disk as an extended `.dsk` file.
///
	public var encodedData: Data {
		Data(encodedBytes())
	}
}
