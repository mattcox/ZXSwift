//
//  ZXError.swift
//  ZXSwift
//
//  Created by Matt Cox on 06/06/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

public enum ZXError: Error {
	case failed
	case romNotFound(Model)
	case invalidROMSize(model: Model, expected: Int, actual: Int)
	case invalidTapeImage(reason: String)
	case invalidSnapshot(reason: String)
}

extension ZXError: Equatable {

}

extension ZXError: Sendable {

}
