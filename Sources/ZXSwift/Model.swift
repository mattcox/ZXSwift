//
//  Model.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import Foundation
import Z80

public enum Model {
	case spectrum16K
	case spectrum48K
	case spectrum128k
}

extension Model {
	var memorySize: Int {
		switch self {
			case .spectrum16K:
				16*1024
			case .spectrum48K:
				48*1024
			case .spectrum128k:
				128*1024
		}
	}
	
	var rom: Program {
		switch self {
			case .spectrum16K:
				fatalError("Where is the 16K ROM?")
			case .spectrum48K:
				fatalError("Where is the 48K ROM?")
			case .spectrum128k:
				fatalError("Where is the 128K ROM?")
		}
	}
}
