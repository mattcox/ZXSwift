//
//  ZXTimingContention.swift
//  ZXSwift
//
//  Created by Codex on 2026-04-02.
//

import Foundation

protocol ZXContentionTraceSink: AnyObject {
	func recordMemoryRead(address: UInt16)
	func recordMemoryWrite(address: UInt16)
	func recordPortRead(address: UInt16)
	func recordPortWrite(address: UInt16)
}

/// Tracks bus accesses during one CPU instruction so machine timing can add
/// ULA contention wait states without coupling Z80 internals to ZX hardware.
final class ZXInstructionContentionTracer: ZXContentionTraceSink {
	private struct ProbeEvent {
		let accessIndex: Int
		let probeCount: Int
	}

	private static let contentionLineCount = 192
	private static let contendedCyclesPerLine = 128
	private static let contentionPattern = [6, 5, 4, 3, 2, 1, 0, 0]

	private let model: Model
	private var frameCycleAtInstructionStart: Int = 0
	private var highBankContended: Bool = false
	private var instructionActive: Bool = false
	private var totalAccessCount: Int = 0
	private var probeEvents: [ProbeEvent] = []

	init(model: Model) {
		self.model = model
		probeEvents.reserveCapacity(8)
	}

	func beginInstruction(frameCycle: Int, highBankContended: Bool) {
		frameCycleAtInstructionStart = positiveModulo(frameCycle, by: model.cyclesPerFrame)
		self.highBankContended = highBankContended
		instructionActive = true
		totalAccessCount = 0
		probeEvents.removeAll(keepingCapacity: true)
	}

	func recordMemoryRead(address: UInt16) {
		record(accessProbeCount: isContendedMemoryAddress(address) ? 1 : 0)
	}

	func recordMemoryWrite(address: UInt16) {
		record(accessProbeCount: isContendedMemoryAddress(address) ? 1 : 0)
	}

	func recordPortRead(address: UInt16) {
		record(accessProbeCount: probeCountForPortAddress(address))
	}

	func recordPortWrite(address: UInt16) {
		record(accessProbeCount: probeCountForPortAddress(address))
	}

	func contentionCycles(baseCycles: Int) -> Int {
		defer {
			instructionActive = false
			totalAccessCount = 0
			probeEvents.removeAll(keepingCapacity: true)
		}

		guard let timing = contentionTiming else {
			return 0
		}
		guard baseCycles > 0 else {
			return 0
		}
		guard totalAccessCount > 0 else {
			return 0
		}
		guard !probeEvents.isEmpty else {
			return 0
		}

		let count = totalAccessCount
		var addedWait = 0

		for event in probeEvents {
			let nominalOffset = ((event.accessIndex + 1) * baseCycles) / (count + 1)
			for probe in 0..<event.probeCount {
				let frameCycle = positiveModulo(
					frameCycleAtInstructionStart + nominalOffset + probe + addedWait,
					by: model.cyclesPerFrame
				)
				addedWait += ulaDelay(atFrameCycle: frameCycle, timing: timing)
			}
		}

		return addedWait
	}

	private var contentionTiming: (startTState: Int, cyclesPerLine: Int)? {
		switch model {
			case .spectrum48K:
				return (startTState: 14_336, cyclesPerLine: 224)
			case .spectrum128k:
				return (startTState: 14_361, cyclesPerLine: 228)
			case .spectrum16K:
				return nil
		}
	}

	private func record(accessProbeCount: Int) {
		guard instructionActive else {
			return
		}

		let accessIndex = totalAccessCount
		totalAccessCount += 1

		guard accessProbeCount > 0 else {
			return
		}
		probeEvents.append(.init(accessIndex: accessIndex, probeCount: accessProbeCount))
	}

	private func probeCountForPortAddress(_ address: UInt16) -> Int {
		let lowBitReset = (address & 0x0001) == 0
		let highByteContended = isPortHighByteContended(address)
		switch (lowBitReset, highByteContended) {
			case (false, false):
				return 0 // N:4
			case (true, false):
				return 1 // N:1,C:3
			case (true, true):
				return 2 // C:1,C:3
			case (false, true):
				return 4 // C:1,C:1,C:1,C:1
		}
	}

	private func isContendedMemoryAddress(_ address: UInt16) -> Bool {
		switch model {
			case .spectrum48K:
				return address >= 0x4000 && address <= 0x7FFF
			case .spectrum128k:
				if address >= 0x4000 && address <= 0x7FFF {
					return true
				}
				if address >= 0xC000 && address <= 0xFFFF {
					return highBankContended
				}
				return false
			case .spectrum16K:
				return false
		}
	}

	private func isPortHighByteContended(_ address: UInt16) -> Bool {
		let high = UInt8((address >> 8) & 0x00FF)
		if (0x40...0x7F).contains(high) {
			return true
		}

		guard model == .spectrum128k else {
			return false
		}
		guard highBankContended else {
			return false
		}
		return (0xC0...0xFF).contains(high)
	}

	private func ulaDelay(atFrameCycle frameCycle: Int, timing: (startTState: Int, cyclesPerLine: Int)) -> Int {
		let contentionWindowLength = Self.contentionLineCount * timing.cyclesPerLine
		let start = timing.startTState
		let end = start + contentionWindowLength

		guard frameCycle >= start && frameCycle < end else {
			return 0
		}

		let cycleInWindow = frameCycle - start
		let cycleInLine = cycleInWindow % timing.cyclesPerLine
		guard cycleInLine < Self.contendedCyclesPerLine else {
			return 0
		}

		return Self.contentionPattern[cycleInLine & 0x07]
	}

	private func positiveModulo(_ value: Int, by divisor: Int) -> Int {
		guard divisor > 0 else {
			return value
		}

		let result = value % divisor
		return result >= 0 ? result : result + divisor
	}
}
