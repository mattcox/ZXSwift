//
//  ZXMemoryBus128.swift
//  ZXSwift
//
//  Created by Matt Cox on 02/10/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import EmulatorKit
import Foundation
import Z80

struct ZXMemoryBus128: Z80CompatibleMemoryBus {
	typealias Address = UInt16
	typealias Value = UInt8

	var contentionTraceSink: (any ZXContentionTraceSink)?

	private let rom0: Data
	private let rom1: Data
	private var ramBanks: [Data]

	private var selectedROM: Int
	private var selectedHighBank: Int
	private var shadowScreenBank: Int
	private var pagingLocked: Bool

	init(rom: Data) throws {
		guard rom.count == (32 * 1024) else {
			throw ZXError.invalidROMSize(model: .spectrum128k, expected: 32 * 1024, actual: rom.count)
		}

		self.contentionTraceSink = nil
		self.rom0 = rom.subdata(in: 0..<(16 * 1024))
		self.rom1 = rom.subdata(in: (16 * 1024)..<(32 * 1024))
		self.ramBanks = Array(repeating: Data(repeating: 0x00, count: 16 * 1024), count: 8)
		self.selectedROM = 0
		self.selectedHighBank = 0
		self.shadowScreenBank = 5
		self.pagingLocked = false
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		contentionTraceSink?.recordMemoryWrite(address: address)
		switch address {
			case 0x0000...0x3FFF:
				// ROM is read-only.
				return
			case 0x4000...0x7FFF:
				ramBanks[5][Int(address - 0x4000)] = value
			case 0x8000...0xBFFF:
				ramBanks[2][Int(address - 0x8000)] = value
			case 0xC000...0xFFFF:
				ramBanks[selectedHighBank][Int(address - 0xC000)] = value
			default:
				return
		}
	}

	func read(_ address: UInt16) -> UInt8 {
		contentionTraceSink?.recordMemoryRead(address: address)
		switch address {
			case 0x0000...0x3FFF:
				return (selectedROM == 0 ? rom0 : rom1)[Int(address)]
			case 0x4000...0x7FFF:
				return ramBanks[5][Int(address - 0x4000)]
			case 0x8000...0xBFFF:
				return ramBanks[2][Int(address - 0x8000)]
			case 0xC000...0xFFFF:
				return ramBanks[selectedHighBank][Int(address - 0xC000)]
			default:
				return 0xFF
		}
	}

	mutating func applyPaging(value: UInt8) {
		guard !pagingLocked else {
			return
		}

		selectedHighBank = Int(value & 0x07)
		shadowScreenBank = (value & 0x08) == 0 ? 5 : 7
		selectedROM = (value & 0x10) == 0 ? 0 : 1
		if (value & 0x20) != 0 {
			pagingLocked = true
		}
	}

	func currentBorderScreenBank() -> Int {
		shadowScreenBank
	}

	func currentHighRAMBank() -> Int {
		selectedHighBank
	}

	func isCurrentHighRAMBankContended() -> Bool {
		Self.isContendedRAMBank(selectedHighBank)
	}

	func readDisplayByte(at address: UInt16) -> UInt8 {
		guard address >= 0x4000 && address <= 0x5AFF else {
			return read(address)
		}

		return ramBanks[shadowScreenBank][Int(address - 0x4000)]
	}

	private static func isContendedRAMBank(_ bank: Int) -> Bool {
		// Spectrum 128/+2 models contend odd-numbered banks.
		(bank & 0x01) == 1
	}
}

extension ZXMemoryBus128: Resettable {
	mutating func reset() {
		ramBanks = Array(repeating: Data(repeating: 0x00, count: 16 * 1024), count: 8)
		selectedROM = 0
		selectedHighBank = 0
		shadowScreenBank = 5
		pagingLocked = false
	}
}

extension ZXMemoryBus128 {
	struct Snapshot: Sendable, Codable {
		let ramBanks: [Data]
		let selectedROM: Int
		let selectedHighBank: Int
		let shadowScreenBank: Int
		let pagingLocked: Bool
	}

	func makeSnapshot() -> Snapshot {
		Snapshot(
			ramBanks: ramBanks,
			selectedROM: selectedROM,
			selectedHighBank: selectedHighBank,
			shadowScreenBank: shadowScreenBank,
			pagingLocked: pagingLocked
		)
	}

	mutating func restore(snapshot: Snapshot) throws {
		guard snapshot.ramBanks.count == ramBanks.count else {
			throw ZXError.invalidSnapshot(
				reason: "ZXMemoryBus128 RAM bank count mismatch. Expected \(ramBanks.count), got \(snapshot.ramBanks.count)."
			)
		}
		for (index, bank) in snapshot.ramBanks.enumerated() {
			guard bank.count == ramBanks[index].count else {
				throw ZXError.invalidSnapshot(
					reason: "ZXMemoryBus128 RAM bank \(index) size mismatch. Expected \(ramBanks[index].count) bytes, got \(bank.count)."
				)
			}
		}
		guard (0...1).contains(snapshot.selectedROM) else {
			throw ZXError.invalidSnapshot(reason: "ZXMemoryBus128 selected ROM out of range: \(snapshot.selectedROM).")
		}
		guard (0..<ramBanks.count).contains(snapshot.selectedHighBank) else {
			throw ZXError.invalidSnapshot(reason: "ZXMemoryBus128 selected high bank out of range: \(snapshot.selectedHighBank).")
		}
		guard (0..<ramBanks.count).contains(snapshot.shadowScreenBank) else {
			throw ZXError.invalidSnapshot(reason: "ZXMemoryBus128 shadow screen bank out of range: \(snapshot.shadowScreenBank).")
		}

		ramBanks = snapshot.ramBanks
		selectedROM = snapshot.selectedROM
		selectedHighBank = snapshot.selectedHighBank
		shadowScreenBank = snapshot.shadowScreenBank
		pagingLocked = snapshot.pagingLocked
	}
}
