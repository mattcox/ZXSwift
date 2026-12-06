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

/// The memory of a Spectrum 128K: two 16 KiB ROMs and eight 16 KiB RAM banks,
/// paged into the Z80's 64 KiB address space through port `0x7FFD`.
///
/// The address space is four 16 KiB slots:
///
/// | Slot | Addresses     | Contains                       |
/// |------|---------------|--------------------------------|
/// | 0    | `0000`–`3FFF` | ROM 0 or ROM 1 (selectable)    |
/// | 1    | `4000`–`7FFF` | RAM bank 5 (always)            |
/// | 2    | `8000`–`BFFF` | RAM bank 2 (always)            |
/// | 3    | `C000`–`FFFF` | RAM bank 0–7 (selectable)      |
///
/// All ROM and RAM lives in one flat array of 16 KiB pages, so an access is a
/// single array index: the page's offset plus the address within the slot.
struct ZXMemoryBus128: Z80CompatibleMemoryBus {
	typealias Address = UInt16
	typealias Value = UInt8

	var contentionTraceSink: ZXInstructionContentionTracer?

	private static let pageSize = 16 * 1024
	private static let romPageCount = 2
	private static let ramBankCount = 8

	/// ROM 0, ROM 1, then RAM banks 0 to 7, each `pageSize` bytes.
	private var pages: [UInt8]

	private var selectedROM: Int
	private var selectedHighBank: Int
	private var shadowScreenBank: Int
	private var pagingLocked: Bool

	/// Where the ROM paged into slot 0 starts in `pages`.
	private var romOffset: Int

	/// Where the RAM bank paged into slot 3 starts in `pages`.
	private var highBankOffset: Int

	init(rom: Data) throws {
		guard rom.count == (32 * 1024) else {
			throw ZXError.invalidROMSize(model: .spectrum128k, expected: 32 * 1024, actual: rom.count)
		}

		self.contentionTraceSink = nil
		self.pages = [UInt8](rom) + [UInt8](repeating: 0x00, count: Self.ramBankCount * Self.pageSize)
		self.selectedROM = 0
		self.selectedHighBank = 0
		self.shadowScreenBank = 5
		self.pagingLocked = false
		self.romOffset = Self.romOffset(0)
		self.highBankOffset = Self.ramOffset(0)
	}

	private static func romOffset(_ rom: Int) -> Int {
		rom * pageSize
	}

	private static func ramOffset(_ bank: Int) -> Int {
		(romPageCount + bank) * pageSize
	}

	mutating func write(_ address: UInt16, _ value: UInt8) {
		contentionTraceSink?.recordMemoryWrite(address: address)
		let offsetInSlot = Int(address & 0x3FFF)
		switch address >> 14 {
			case 0:
				return // ROM is read-only.
			case 1:
				pages[Self.ramOffset(5) + offsetInSlot] = value
			case 2:
				pages[Self.ramOffset(2) + offsetInSlot] = value
			default:
				pages[highBankOffset + offsetInSlot] = value
		}
	}

	func read(_ address: UInt16) -> UInt8 {
		contentionTraceSink?.recordMemoryRead(address: address)
		let offsetInSlot = Int(address & 0x3FFF)
		switch address >> 14 {
			case 0:
				return pages[romOffset + offsetInSlot]
			case 1:
				return pages[Self.ramOffset(5) + offsetInSlot]
			case 2:
				return pages[Self.ramOffset(2) + offsetInSlot]
			default:
				return pages[highBankOffset + offsetInSlot]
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
		updateOffsets()
	}

	private mutating func updateOffsets() {
		romOffset = Self.romOffset(selectedROM)
		highBankOffset = Self.ramOffset(selectedHighBank)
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

	/// Reads a byte the ULA sees when drawing the screen, which comes from
	/// bank 5 or 7 (the shadow screen) regardless of what the CPU has paged in.
	func readDisplayByte(at address: UInt16) -> UInt8 {
		guard address >= 0x4000 && address <= 0x5AFF else {
			return read(address)
		}

		return pages[Self.ramOffset(shadowScreenBank) + Int(address - 0x4000)]
	}

	private static func isContendedRAMBank(_ bank: Int) -> Bool {
		// Spectrum 128/+2 models contend odd-numbered banks.
		(bank & 0x01) == 1
	}
}

extension ZXMemoryBus128: Resettable {
	mutating func reset() {
		let ramStart = Self.ramOffset(0)
		pages.replaceSubrange(ramStart..<pages.count, with: repeatElement(0x00, count: pages.count - ramStart))
		selectedROM = 0
		selectedHighBank = 0
		shadowScreenBank = 5
		pagingLocked = false
		updateOffsets()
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
			ramBanks: (0..<Self.ramBankCount).map { bank in
				let start = Self.ramOffset(bank)
				return Data(pages[start..<(start + Self.pageSize)])
			},
			selectedROM: selectedROM,
			selectedHighBank: selectedHighBank,
			shadowScreenBank: shadowScreenBank,
			pagingLocked: pagingLocked
		)
	}

	mutating func restore(snapshot: Snapshot) throws {
		guard snapshot.ramBanks.count == Self.ramBankCount else {
			throw ZXError.invalidSnapshot(
				reason: "ZXMemoryBus128 RAM bank count mismatch. Expected \(Self.ramBankCount), got \(snapshot.ramBanks.count)."
			)
		}
		for (index, bank) in snapshot.ramBanks.enumerated() {
			guard bank.count == Self.pageSize else {
				throw ZXError.invalidSnapshot(
					reason: "ZXMemoryBus128 RAM bank \(index) size mismatch. Expected \(Self.pageSize) bytes, got \(bank.count)."
				)
			}
		}
		guard (0...1).contains(snapshot.selectedROM) else {
			throw ZXError.invalidSnapshot(reason: "ZXMemoryBus128 selected ROM out of range: \(snapshot.selectedROM).")
		}
		guard (0..<Self.ramBankCount).contains(snapshot.selectedHighBank) else {
			throw ZXError.invalidSnapshot(reason: "ZXMemoryBus128 selected high bank out of range: \(snapshot.selectedHighBank).")
		}
		guard (0..<Self.ramBankCount).contains(snapshot.shadowScreenBank) else {
			throw ZXError.invalidSnapshot(reason: "ZXMemoryBus128 shadow screen bank out of range: \(snapshot.shadowScreenBank).")
		}

		for (bank, bytes) in snapshot.ramBanks.enumerated() {
			let start = Self.ramOffset(bank)
			pages.replaceSubrange(start..<(start + Self.pageSize), with: bytes)
		}
		selectedROM = snapshot.selectedROM
		selectedHighBank = snapshot.selectedHighBank
		shadowScreenBank = snapshot.shadowScreenBank
		pagingLocked = snapshot.pagingLocked
		updateOffsets()
	}
}
