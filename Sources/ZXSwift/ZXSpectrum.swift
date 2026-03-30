//
//  Spectrum.swift
//  ZXSwift
//
//  Created by Matt Cox on 06/06/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

public class ZXSpectrum: Z80CompatibleVirtualMachine {
	public var processor: Z80
	public var memory: any Z80CompatibleMemoryBus
	public var ports: any Z80CompatibleIOBus
	
	init(model: Model) throws {
		self.processor = Z80()
		self.memory = try ZXMemoryBus16()
		self.ports = ZXIOBus()
	}
}

extension ZXSpectrum: Resettable {
	public func reset() {
//		processor.reset()
		memory.reset()
		ports.reset()
	}
}
