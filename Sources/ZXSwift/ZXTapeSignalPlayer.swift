//
//  ZXTapeSignalPlayer.swift
//  ZXSwift
//
//  Created by Codex on 2026-04-01.
//

import Foundation

struct ZXTapeSignalPlayer {
	private static let headerPilotPulseCount = 8_063
	private static let dataPilotPulseCount = 3_223
	private static let pilotPulseCycles = 2_168
	private static let syncFirstPulseCycles = 667
	private static let syncSecondPulseCycles = 735
	private static let zeroBitPulseCycles = 855
	private static let oneBitPulseCycles = 1_710
	private static let pauseCycles = 3_500_000

	enum Phase: Sendable, Codable {
		case idle
		case pilot(remainingPulses: Int)
		case syncFirst
		case syncSecond
		case data(byteIndex: Int, bitMask: UInt8, pulseInBit: Int)
		case pause(remainingCycles: Int)
	}

	private var phase: Phase = .idle
	private var currentBlock: ZXTapeBlock?
	private var cyclesUntilTransition: Int = 0
	private var earHigh: Bool = true

	mutating func reset() {
		phase = .idle
		currentBlock = nil
		cyclesUntilTransition = 0
		earHigh = true
	}

	mutating func advance(cycles: Int, currentBlock: ZXTapeBlock?) -> Bool {
		synchronize(to: currentBlock)
		guard cycles > 0 else {
			return earHigh
		}

		var remainingCycles = cycles
		while remainingCycles > 0 {
			guard cyclesUntilTransition > 0 else {
				primeNextTransition()
				if cyclesUntilTransition <= 0 {
					break
				}
				continue
			}

			if remainingCycles < cyclesUntilTransition {
				cyclesUntilTransition -= remainingCycles
				remainingCycles = 0
				continue
			}

			remainingCycles -= cyclesUntilTransition
			cyclesUntilTransition = 0

			if case .pause = phase {
				advancePhaseAfterTransition()
				continue
			}

			earHigh.toggle()
			advancePhaseAfterTransition()
		}

		return earHigh
	}

	struct Snapshot: Sendable, Codable {
		let phase: Phase
		let currentBlock: ZXTapeBlock?
		let cyclesUntilTransition: Int
		let earHigh: Bool
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(
			phase: phase,
			currentBlock: currentBlock,
			cyclesUntilTransition: cyclesUntilTransition,
			earHigh: earHigh
		)
	}

	mutating func restore(snapshot: Snapshot) {
		phase = snapshot.phase
		currentBlock = snapshot.currentBlock
		cyclesUntilTransition = max(0, snapshot.cyclesUntilTransition)
		earHigh = snapshot.earHigh
	}

	private mutating func synchronize(to nextBlock: ZXTapeBlock?) {
		guard nextBlock != currentBlock else {
			return
		}

		currentBlock = nextBlock
		earHigh = true
		phase = initialPhase(for: nextBlock)
		cyclesUntilTransition = 0
		primeNextTransition()
	}

	private mutating func primeNextTransition() {
		cyclesUntilTransition = duration(for: phase)
	}

	private func duration(for phase: Phase) -> Int {
		switch phase {
			case .idle:
				return 0
			case .pilot:
				return Self.pilotPulseCycles
			case .syncFirst:
				return Self.syncFirstPulseCycles
			case .syncSecond:
				return Self.syncSecondPulseCycles
			case .data(let byteIndex, let bitMask, _):
				guard let currentBlock else {
					return 0
				}
				let bytes = currentBlock.encodedPayloadBytes()
				guard byteIndex < bytes.count else {
					return 0
				}
				let bitSet = (bytes[bytes.startIndex + byteIndex] & bitMask) != 0
				return bitSet ? Self.oneBitPulseCycles : Self.zeroBitPulseCycles
			case .pause(let remainingCycles):
				return max(remainingCycles, 0)
		}
	}

	private func initialPhase(for block: ZXTapeBlock?) -> Phase {
		guard let block else {
			return .idle
		}
		let pilotPulses = block.flag == 0x00 ? Self.headerPilotPulseCount : Self.dataPilotPulseCount
		return .pilot(remainingPulses: pilotPulses)
	}

	private mutating func advancePhaseAfterTransition() {
		switch phase {
			case .idle:
				break
			case .pilot(let remainingPulses):
				if remainingPulses > 1 {
					phase = .pilot(remainingPulses: remainingPulses - 1)
				}
				else {
					phase = .syncFirst
				}
			case .syncFirst:
				phase = .syncSecond
			case .syncSecond:
				phase = .data(byteIndex: 0, bitMask: 0x80, pulseInBit: 0)
			case .data(let byteIndex, let bitMask, let pulseInBit):
				guard let currentBlock else {
					phase = .idle
					return
				}

				let bytes = currentBlock.encodedPayloadBytes()
				if byteIndex >= bytes.count {
					phase = .pause(remainingCycles: Self.pauseCycles)
					return
				}

				if pulseInBit == 0 {
					phase = .data(byteIndex: byteIndex, bitMask: bitMask, pulseInBit: 1)
					return
				}

				let nextMask = bitMask >> 1
				if nextMask == 0 {
					let nextByteIndex = byteIndex + 1
					if nextByteIndex >= bytes.count {
						phase = .pause(remainingCycles: Self.pauseCycles)
					}
					else {
						phase = .data(byteIndex: nextByteIndex, bitMask: 0x80, pulseInBit: 0)
					}
				}
				else {
					phase = .data(byteIndex: byteIndex, bitMask: nextMask, pulseInBit: 0)
				}
			case .pause:
				phase = initialPhase(for: currentBlock)
		}
	}
}
