//
//  ZXAY38912.swift
//  ZXSwift
//
//  Created by Codex on 2026-04-02.
//

import Foundation

/// Minimal AY-3-8912 PSG model used by Spectrum 128K machines.
///
/// This implementation focuses on deterministic emulation of the tone/noise/
/// envelope generators and exposes a mixed mono sample in the range -1...1.
struct ZXAY38912 {
	private static let registerCount = 16
	private static let clockDivider = 2 // 128K AY clock is CPU/2.
	private static let toneClockDivider = 8
	private static let noiseClockDivider = 16
	private static let envelopeClockDivider = 256
	private static let amplitudeTable: [Double] = [
		0.0000, 0.0040, 0.0080, 0.0110,
		0.0160, 0.0230, 0.0330, 0.0470,
		0.0670, 0.0950, 0.1350, 0.1900,
		0.2700, 0.3800, 0.5400, 0.7600
	]

	private var registers: [UInt8]
	private var selectedRegister: UInt8
	private var cpuDividerCounter: Int
	private var toneClockCounter: Int
	private var noiseClockCounter: Int
	private var envelopeClockCounter: Int
	private var toneCounters: [Int]
	private var toneOutputs: [Bool]
	private var noiseCounter: Int
	private var noiseLFSR: UInt32
	private var noiseOutputHigh: Bool
	private var envelopeCounter: Int
	private var envelopeVolume: Int
	private var envelopeDirection: Int
	private var envelopeHolding: Bool
	private var envelopeAlternatePhase: Bool

	init() {
		registers = Array(repeating: 0, count: Self.registerCount)
		selectedRegister = 0
		cpuDividerCounter = 0
		toneClockCounter = 0
		noiseClockCounter = 0
		envelopeClockCounter = 0
		toneCounters = [1, 1, 1]
		toneOutputs = [false, false, false]
		noiseCounter = 1
		noiseLFSR = 0x1_FFFF
		noiseOutputHigh = false
		envelopeCounter = 1
		envelopeVolume = 0
		envelopeDirection = 1
		envelopeHolding = false
		envelopeAlternatePhase = false
		restartEnvelope()
	}

	mutating func selectRegister(_ index: UInt8) {
		selectedRegister = index & 0x0F
	}

	mutating func writeSelectedRegister(_ value: UInt8) {
		let index = Int(selectedRegister & 0x0F)
		writeRegister(index, value: value)
	}

	func readSelectedRegister() -> UInt8 {
		readRegister(Int(selectedRegister & 0x0F))
	}

	mutating func advance(cpuCycles: Int) {
		guard cpuCycles > 0 else {
			return
		}
		for _ in 0..<cpuCycles {
			cpuDividerCounter += 1
			if cpuDividerCounter >= Self.clockDivider {
				cpuDividerCounter -= Self.clockDivider
				stepAYClock()
			}
		}
	}

	func mixedSample() -> Double {
		let channelA = channelSample(channel: 0)
		let channelB = channelSample(channel: 1)
		let channelC = channelSample(channel: 2)
		return max(-1.0, min(1.0, (channelA + channelB + channelC) / 3.0))
	}

	mutating func reset() {
		self = Self()
	}

	private mutating func writeRegister(_ index: Int, value: UInt8) {
		switch index {
			case 0, 2, 4:
				registers[index] = value
			case 1, 3, 5:
				registers[index] = value & 0x0F
			case 6:
				registers[index] = value & 0x1F
			case 7:
				registers[index] = value
			case 8, 9, 10:
				registers[index] = value & 0x1F
			case 11, 12:
				registers[index] = value
			case 13:
				registers[index] = value & 0x0F
				restartEnvelope()
			case 14, 15:
				// 8912 IO ports are not wired on Spectrum.
				registers[index] = value
			default:
				break
		}
	}

	private func readRegister(_ index: Int) -> UInt8 {
		switch index {
			case 1, 3, 5:
				return registers[index] & 0x0F
			case 6:
				return registers[index] & 0x1F
			case 8, 9, 10:
				return registers[index] & 0x1F
			case 13:
				return registers[index] & 0x0F
			default:
				return registers[index]
		}
	}

	private mutating func stepAYClock() {
		toneClockCounter += 1
		if toneClockCounter >= Self.toneClockDivider {
			toneClockCounter -= Self.toneClockDivider
			stepTone(channel: 0)
			stepTone(channel: 1)
			stepTone(channel: 2)
		}

		noiseClockCounter += 1
		if noiseClockCounter >= Self.noiseClockDivider {
			noiseClockCounter -= Self.noiseClockDivider
			stepNoise()
		}

		envelopeClockCounter += 1
		if envelopeClockCounter >= Self.envelopeClockDivider {
			envelopeClockCounter -= Self.envelopeClockDivider
			stepEnvelope()
		}
	}

	private mutating func stepTone(channel: Int) {
		let period = tonePeriod(channel: channel)
		toneCounters[channel] -= 1
		if toneCounters[channel] <= 0 {
			toneCounters[channel] = period
			toneOutputs[channel].toggle()
		}
	}

	private mutating func stepNoise() {
		let period = max(1, Int(registers[6] & 0x1F))
		noiseCounter -= 1
		if noiseCounter > 0 {
			return
		}
		noiseCounter = period

		let bit0 = noiseLFSR & 0x0001
		let bit3 = (noiseLFSR >> 3) & 0x0001
		let feedback = bit0 ^ bit3
		noiseLFSR = (noiseLFSR >> 1) | (feedback << 16)
		noiseOutputHigh = (noiseLFSR & 0x0001) != 0
	}

	private mutating func stepEnvelope() {
		let period = envelopePeriod()
		envelopeCounter -= 1
		if envelopeCounter > 0 {
			return
		}
		envelopeCounter = period

		guard !envelopeHolding else {
			return
		}

		envelopeVolume += envelopeDirection
		if (0...15).contains(envelopeVolume) {
			return
		}

		let shape = registers[13] & 0x0F
		let continueBit = (shape & 0b1000) != 0
		let alternateBit = (shape & 0b0010) != 0
		let holdBit = (shape & 0b0001) != 0

		if !continueBit {
			envelopeVolume = 0
			envelopeHolding = true
			return
		}

		if alternateBit {
			envelopeAlternatePhase.toggle()
			envelopeDirection = -envelopeDirection
		}

		if holdBit {
			envelopeHolding = true
			envelopeVolume = envelopeDirection > 0 ? 15 : 0
		}
		else {
			envelopeVolume = envelopeDirection > 0 ? 0 : 15
		}
	}

	private mutating func restartEnvelope() {
		let shape = registers[13] & 0x0F
		let attack = (shape & 0b0100) != 0
		envelopeDirection = attack ? 1 : -1
		envelopeVolume = attack ? 0 : 15
		envelopeHolding = false
		envelopeAlternatePhase = false
		envelopeCounter = envelopePeriod()
	}

	private func tonePeriod(channel: Int) -> Int {
		let low = Int(registers[channel * 2])
		let high = Int(registers[(channel * 2) + 1] & 0x0F)
		return max(1, (high << 8) | low)
	}

	private func envelopePeriod() -> Int {
		let low = Int(registers[11])
		let high = Int(registers[12])
		return max(1, (high << 8) | low)
	}

	private func channelSample(channel: Int) -> Double {
		let mixer = registers[7]
		let toneDisabled = ((mixer >> channel) & 0x01) != 0
		let noiseDisabled = ((mixer >> (channel + 3)) & 0x01) != 0

		let toneGate = toneDisabled || toneOutputs[channel]
		let noiseGate = noiseDisabled || noiseOutputHigh
		let signalHigh = toneGate && noiseGate

		let volumeRegister = registers[8 + channel]
		let useEnvelope = (volumeRegister & 0x10) != 0
		let volumeIndex = max(0, min(15, useEnvelope ? envelopeVolume : Int(volumeRegister & 0x0F)))
		let amplitude = Self.amplitudeTable[volumeIndex]

		// Return a centered waveform so mixed output does not carry a large DC offset.
		return signalHigh ? amplitude : -amplitude
	}
}

extension ZXAY38912 {
	struct Snapshot: Sendable, Codable {
		let registers: [UInt8]
		let selectedRegister: UInt8
		let cpuDividerCounter: Int
		let toneClockCounter: Int
		let noiseClockCounter: Int
		let envelopeClockCounter: Int
		let toneCounters: [Int]
		let toneOutputs: [Bool]
		let noiseCounter: Int
		let noiseLFSR: UInt32
		let noiseOutputHigh: Bool
		let envelopeCounter: Int
		let envelopeVolume: Int
		let envelopeDirection: Int
		let envelopeHolding: Bool
		let envelopeAlternatePhase: Bool
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(
			registers: registers,
			selectedRegister: selectedRegister,
			cpuDividerCounter: cpuDividerCounter,
			toneClockCounter: toneClockCounter,
			noiseClockCounter: noiseClockCounter,
			envelopeClockCounter: envelopeClockCounter,
			toneCounters: toneCounters,
			toneOutputs: toneOutputs,
			noiseCounter: noiseCounter,
			noiseLFSR: noiseLFSR,
			noiseOutputHigh: noiseOutputHigh,
			envelopeCounter: envelopeCounter,
			envelopeVolume: envelopeVolume,
			envelopeDirection: envelopeDirection,
			envelopeHolding: envelopeHolding,
			envelopeAlternatePhase: envelopeAlternatePhase
		)
	}

	mutating func restore(snapshot: Snapshot) {
		guard snapshot.registers.count == Self.registerCount,
			snapshot.toneCounters.count == 3,
			snapshot.toneOutputs.count == 3
		else {
			self = Self()
			return
		}

		registers = snapshot.registers
		selectedRegister = snapshot.selectedRegister & 0x0F
		cpuDividerCounter = max(0, snapshot.cpuDividerCounter % Self.clockDivider)
		toneClockCounter = max(0, snapshot.toneClockCounter % Self.toneClockDivider)
		noiseClockCounter = max(0, snapshot.noiseClockCounter % Self.noiseClockDivider)
		envelopeClockCounter = max(0, snapshot.envelopeClockCounter % Self.envelopeClockDivider)
		toneCounters = snapshot.toneCounters.map { max(1, $0) }
		toneOutputs = snapshot.toneOutputs
		noiseCounter = max(1, snapshot.noiseCounter)
		noiseLFSR = snapshot.noiseLFSR == 0 ? 0x1_FFFF : snapshot.noiseLFSR
		noiseOutputHigh = snapshot.noiseOutputHigh
		envelopeCounter = max(1, snapshot.envelopeCounter)
		envelopeVolume = max(0, min(15, snapshot.envelopeVolume))
		envelopeDirection = snapshot.envelopeDirection >= 0 ? 1 : -1
		envelopeHolding = snapshot.envelopeHolding
		envelopeAlternatePhase = snapshot.envelopeAlternatePhase
	}
}
