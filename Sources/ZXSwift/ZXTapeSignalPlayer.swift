//
//  ZXTapeSignalPlayer.swift
//  ZXSwift
//
//  Created by Codex on 2026-04-01.
//

import Foundation

struct ZXTapeSignalPlayer {
	enum Phase: Sendable, Codable {
		case idle
		case dataPilot(remainingPulses: Int)
		case dataSyncFirst
		case dataSyncSecond
		case dataBit(byteIndex: Int, bitIndexInByte: Int, pulseInBit: Int)
		case directSample(sampleIndex: Int, totalSamples: Int)
		case tone(remainingPulses: Int)
		case pulseSequence(index: Int)
		case signalEvent(index: Int)
		case pause(remainingCycles: Int)
		case completed
	}

	struct AdvanceResult: Sendable, Codable, Equatable {
		let earHigh: Bool
		let cyclesConsumed: Int
		let blockCompleted: Bool
	}

	private var phase: Phase = .idle
	private var currentBlock: ZXTapeBlock?
	private var cyclesUntilTransition: Int = 0
	private var earHigh: Bool = false
	private var phaseOutputPrepared: Bool = false

	mutating func reset() {
		phase = .idle
		currentBlock = nil
		cyclesUntilTransition = 0
		earHigh = false
		phaseOutputPrepared = false
	}

	mutating func advance(cycles: Int, currentBlock: ZXTapeBlock?) -> AdvanceResult {
		synchronize(to: currentBlock)

		var remainingCycles = max(0, cycles)
		var consumedCycles = 0

		while true {
			if case .completed = phase {
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: true)
			}

			if case .idle = phase {
				consumedCycles += remainingCycles
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: false)
			}

			if !phaseOutputPrepared {
				applyOutputLevelForCurrentPhase()
				phaseOutputPrepared = true
			}
			primeNextTransitionIfNeeded()

			if remainingCycles <= 0 {
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: false)
			}

			guard cyclesUntilTransition > 0 else {
				phase = .completed
				phaseOutputPrepared = false
				continue
			}

			if remainingCycles < cyclesUntilTransition {
				cyclesUntilTransition -= remainingCycles
				consumedCycles += remainingCycles
				remainingCycles = 0
				return AdvanceResult(earHigh: earHigh, cyclesConsumed: consumedCycles, blockCompleted: false)
			}

			remainingCycles -= cyclesUntilTransition
			consumedCycles += cyclesUntilTransition
			cyclesUntilTransition = 0

			if phaseTogglesEar(phase) {
				earHigh.toggle()
			}
			advancePhaseAfterTransition()
		}
	}

	mutating func cyclesUntilNextTransition(currentBlock: ZXTapeBlock?) -> Int? {
		synchronize(to: currentBlock)

		switch phase {
			case .idle, .completed:
				return nil
			default:
				break
		}

		if !phaseOutputPrepared {
			applyOutputLevelForCurrentPhase()
			phaseOutputPrepared = true
		}
		primeNextTransitionIfNeeded()

		guard cyclesUntilTransition > 0 else {
			return nil
		}
		return cyclesUntilTransition
	}

	struct Snapshot: Sendable, Codable {
		let phase: Phase
		let currentBlock: ZXTapeBlock?
		let cyclesUntilTransition: Int
		let earHigh: Bool
		let phaseOutputPrepared: Bool

		private enum CodingKeys: String, CodingKey {
			case phase
			case currentBlock
			case cyclesUntilTransition
			case earHigh
			case phaseOutputPrepared
		}

		init(
			phase: Phase,
			currentBlock: ZXTapeBlock?,
			cyclesUntilTransition: Int,
			earHigh: Bool,
			phaseOutputPrepared: Bool
		) {
			self.phase = phase
			self.currentBlock = currentBlock
			self.cyclesUntilTransition = cyclesUntilTransition
			self.earHigh = earHigh
			self.phaseOutputPrepared = phaseOutputPrepared
		}

		init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.phase = try container.decode(Phase.self, forKey: .phase)
			self.currentBlock = try container.decodeIfPresent(ZXTapeBlock.self, forKey: .currentBlock)
			self.cyclesUntilTransition = try container.decode(Int.self, forKey: .cyclesUntilTransition)
			self.earHigh = try container.decode(Bool.self, forKey: .earHigh)
			self.phaseOutputPrepared = try container.decodeIfPresent(Bool.self, forKey: .phaseOutputPrepared) ?? false
		}
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(
			phase: phase,
			currentBlock: currentBlock,
			cyclesUntilTransition: cyclesUntilTransition,
			earHigh: earHigh,
			phaseOutputPrepared: phaseOutputPrepared
		)
	}

	mutating func restore(snapshot: Snapshot) {
		phase = snapshot.phase
		currentBlock = snapshot.currentBlock
		cyclesUntilTransition = max(0, snapshot.cyclesUntilTransition)
		earHigh = snapshot.earHigh
		phaseOutputPrepared = snapshot.phaseOutputPrepared
	}

	private mutating func synchronize(to nextBlock: ZXTapeBlock?) {
		guard nextBlock != currentBlock else {
			return
		}

		currentBlock = nextBlock
		if let initialEarHigh = nextBlock?.initialEarHigh {
			earHigh = initialEarHigh
		}
		phase = initialPhase(for: nextBlock)
		cyclesUntilTransition = 0
		phaseOutputPrepared = false
		primeNextTransitionIfNeeded()
	}

	private mutating func primeNextTransitionIfNeeded() {
		guard cyclesUntilTransition <= 0 else {
			return
		}

		var iterationGuard = 0
		while cyclesUntilTransition <= 0 {
			iterationGuard += 1
			if iterationGuard > 64 {
				phase = .completed
				phaseOutputPrepared = false
				return
			}

			let nextDuration = duration(for: phase)
			if nextDuration > 0 {
				cyclesUntilTransition = nextDuration
				return
			}

			switch phase {
				case .idle, .completed:
					return
				default:
					advancePhaseAfterTransition()
			}
		}
	}

	private func duration(for phase: Phase) -> Int {
		guard let currentBlock else {
			return 0
		}

		switch phase {
			case .idle, .completed:
				return 0
			case .dataPilot:
				return currentBlock.dataTimings?.pilotPulseCycles ?? 0
			case .dataSyncFirst:
				return currentBlock.dataTimings?.syncFirstPulseCycles ?? 0
			case .dataSyncSecond:
				return currentBlock.dataTimings?.syncSecondPulseCycles ?? 0
			case .dataBit(let byteIndex, let bitIndexInByte, _):
				guard let timings = currentBlock.dataTimings else {
					return 0
				}
				let bytes = currentBlock.signalBytes
				guard byteIndex >= 0 && byteIndex < bytes.count else {
					return 0
				}
				guard bitIndexInByte >= 0 && bitIndexInByte < 8 else {
					return 0
				}
				let mask = UInt8(0x80 >> bitIndexInByte)
				let bitSet = (bytes[bytes.startIndex + byteIndex] & mask) != 0
				return bitSet ? timings.oneBitPulseCycles : timings.zeroBitPulseCycles
			case .directSample:
				return currentBlock.directSampleCycles
			case .tone:
				return currentBlock.tonePulseCycles
			case .pulseSequence(let index):
				guard index >= 0 && index < currentBlock.pulseSequence.count else {
					return 0
				}
				return currentBlock.pulseSequence[index]
			case .signalEvent(let index):
				guard index >= 0 && index < currentBlock.signalEvents.count else {
					return 0
				}
				return currentBlock.signalEvents[index].cycles
			case .pause(let remainingCycles):
				return max(remainingCycles, 0)
		}
	}

	private func initialPhase(for block: ZXTapeBlock?) -> Phase {
		guard let block else {
			return .idle
		}

		switch block.signalKind {
				case .data:
				guard let timings = block.dataTimings, !block.signalBytes.isEmpty else {
					return phaseAfterSignalBody(for: block)
				}

				if timings.pilotPulseCount > 0 {
					return .dataPilot(remainingPulses: timings.pilotPulseCount)
				}
				if timings.syncFirstPulseCycles > 0 {
					return .dataSyncFirst
				}
					if timings.syncSecondPulseCycles > 0 {
						return .dataSyncSecond
					}
					return .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)

				case .directRecording:
					let sampleCount = block.directSampleCount
					if sampleCount > 0 && block.directSampleCycles > 0 {
						return .directSample(sampleIndex: 0, totalSamples: sampleCount)
					}
					return phaseAfterSignalBody(for: block)

				case .tone:
				if block.tonePulseCount > 0 {
					return .tone(remainingPulses: block.tonePulseCount)
				}
				return phaseAfterSignalBody(for: block)

			case .pulseSequence:
				if !block.pulseSequence.isEmpty {
					return .pulseSequence(index: 0)
				}
				return phaseAfterSignalBody(for: block)

			case .eventSequence:
				if !block.signalEvents.isEmpty {
					return .signalEvent(index: 0)
				}
				return phaseAfterSignalBody(for: block)

			case .pause:
				return phaseAfterSignalBody(for: block)
		}
	}

	private mutating func advancePhaseAfterTransition() {
		phaseOutputPrepared = false
		guard let currentBlock else {
			phase = .idle
			return
		}

		switch phase {
			case .idle, .completed:
				break

			case .dataPilot(let remainingPulses):
				if remainingPulses > 1 {
					phase = .dataPilot(remainingPulses: remainingPulses - 1)
				}
				else if (currentBlock.dataTimings?.syncFirstPulseCycles ?? 0) > 0 {
					phase = .dataSyncFirst
				}
				else if (currentBlock.dataTimings?.syncSecondPulseCycles ?? 0) > 0 {
					phase = .dataSyncSecond
				}
				else {
					phase = .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)
				}

			case .dataSyncFirst:
				if (currentBlock.dataTimings?.syncSecondPulseCycles ?? 0) > 0 {
					phase = .dataSyncSecond
				}
				else {
					phase = .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)
				}

			case .dataSyncSecond:
				phase = .dataBit(byteIndex: 0, bitIndexInByte: 0, pulseInBit: 0)

				case .dataBit(let byteIndex, let bitIndexInByte, let pulseInBit):
				guard let timings = currentBlock.dataTimings else {
					phase = phaseAfterSignalBody(for: currentBlock)
					return
				}

				let bytes = currentBlock.signalBytes
				guard !bytes.isEmpty else {
					phase = phaseAfterSignalBody(for: currentBlock)
					return
				}

				if pulseInBit == 0 {
					phase = .dataBit(byteIndex: byteIndex, bitIndexInByte: bitIndexInByte, pulseInBit: 1)
					return
				}

				let lastByteIndex = bytes.count - 1
				let bitsInCurrentByte = byteIndex == lastByteIndex ? timings.usedBitsInLastByte : 8
				let nextBitIndex = bitIndexInByte + 1

				if nextBitIndex < bitsInCurrentByte {
					phase = .dataBit(byteIndex: byteIndex, bitIndexInByte: nextBitIndex, pulseInBit: 0)
					return
				}

				let nextByteIndex = byteIndex + 1
					if nextByteIndex >= bytes.count {
						phase = phaseAfterSignalBody(for: currentBlock)
					}
					else {
						phase = .dataBit(byteIndex: nextByteIndex, bitIndexInByte: 0, pulseInBit: 0)
					}

				case .directSample(let sampleIndex, let totalSamples):
					let nextSample = sampleIndex + 1
					if nextSample < totalSamples {
						phase = .directSample(sampleIndex: nextSample, totalSamples: totalSamples)
					}
					else {
						phase = phaseAfterSignalBody(for: currentBlock)
					}

				case .tone(let remainingPulses):
				if remainingPulses > 1 {
					phase = .tone(remainingPulses: remainingPulses - 1)
				}
				else {
					phase = phaseAfterSignalBody(for: currentBlock)
				}

			case .pulseSequence(let index):
				let nextIndex = index + 1
				if nextIndex < currentBlock.pulseSequence.count {
					phase = .pulseSequence(index: nextIndex)
				}
				else {
					phase = phaseAfterSignalBody(for: currentBlock)
				}

			case .signalEvent(let index):
				let nextIndex = index + 1
				if nextIndex < currentBlock.signalEvents.count {
					phase = .signalEvent(index: nextIndex)
				}
				else {
					phase = phaseAfterSignalBody(for: currentBlock)
				}

			case .pause:
				phase = .completed
		}
	}

	private func phaseAfterSignalBody(for block: ZXTapeBlock) -> Phase {
		if block.pauseAfterBlockCycles > 0 {
			return .pause(remainingCycles: block.pauseAfterBlockCycles)
		}
		return .completed
	}

	private func phaseTogglesEar(_ phase: Phase) -> Bool {
		switch phase {
			case .dataPilot, .dataSyncFirst, .dataSyncSecond, .dataBit, .tone, .pulseSequence:
				return true
			case .idle, .pause, .completed, .directSample, .signalEvent:
				return false
		}
	}

	private mutating func applyOutputLevelForCurrentPhase() {
		switch phase {
			case .directSample(let sampleIndex, _):
				guard let block = currentBlock else {
					return
				}
				if let level = block.directSampleLevel(at: sampleIndex) {
					earHigh = level
				}
			case .signalEvent(let index):
				guard let block = currentBlock else {
					return
				}
				guard index >= 0 && index < block.signalEvents.count else {
					return
				}
				let event = block.signalEvents[index]
				switch event.action {
					case .keep:
						break
					case .toggle:
						earHigh.toggle()
					case .forceLow:
						earHigh = false
					case .forceHigh:
						earHigh = true
				}
			case .pause:
				// A non-zero pause drives the line low for its whole duration.
				earHigh = false
			default:
				return
		}
	}
}
