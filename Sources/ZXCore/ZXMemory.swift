//
//  ZXMemory.swift
//  ZXCore
//
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit

/// A Spectrum's ROM and RAM, as the CPU and the ULA see them.
///
/// Everything is 16 KiB pages in a ``PagedMemory``, mapped into the four
/// 16 KiB slots of the address space:
///
/// | Slot | Addresses     | 16K        | 48K        | 128K                     |
/// |------|---------------|------------|------------|--------------------------|
/// | 0    | `0000`–`3FFF` | ROM        | ROM        | ROM 0 or 1               |
/// | 1    | `4000`–`7FFF` | RAM        | RAM        | RAM bank 5               |
/// | 2    | `8000`–`BFFF` | (nothing)  | RAM        | RAM bank 2               |
/// | 3    | `C000`–`FFFF` | (nothing)  | RAM        | RAM bank 0–7, selectable |
///
/// RAM banks are pages 0 up, and the ROMs follow them. On the 128K, port
/// `7FFD` picks the bank in slot 3, the ROM, and which of banks 5 and 7 the
/// ULA shows; its bit 5 locks the paging until the next reset.
public struct ZXMemory: Sendable {
	public let model: Model

	/// The pages and the current mapping.
	public var pages: PagedMemory

	/// One bit per slot, set when the ULA contends that slot.
	@usableFromInline
	var contendedSlots: UInt8

	/// The last value written to port `7FFD` (128K only).
	public private(set) var pagingRegister: UInt8 = 0

	/// Whether bit 5 of `7FFD` has locked the paging.
	public private(set) var isPagingLocked = false

	public static let pageSize = 16 * 1024

	/// The number of RAM banks: 1, 3 or 8.
	public var ramBankCount: Int {
		model.ramSize / Self.pageSize
	}

	/// Creates the memory with the ROM in place, RAM cleared, and the paging
	/// as at power-on.
	public init(model: Model, rom: [UInt8]) {
		precondition(rom.count == model.romSize, "A \(model.displayName) ROM is \(model.romSize) bytes, not \(rom.count)")
		self.model = model
		let ramBanks = model.ramSize / Self.pageSize
		pages = PagedMemory(pageSize: Self.pageSize, pageCount: ramBanks + model.romSize / Self.pageSize)
		for romPage in 0..<(model.romSize / Self.pageSize) {
			let start = romPage * Self.pageSize
			pages.load(rom[start..<(start + Self.pageSize)], intoPage: ramBanks + romPage)
		}
		contendedSlots = 0
		applyPaging()
	}

	/// Clears the RAM and resets the paging, as at power-on. The ROM stays.
	public mutating func reset() {
		pages.clear(pages: 0..<ramBankCount)
		pagingRegister = 0
		isPagingLocked = false
		applyPaging()
	}

	// MARK: - CPU access

	@inlinable
	@inline(__always)
	public func read(_ address: UInt16) -> UInt8 {
		pages.read(address)
	}

	@inlinable
	@inline(__always)
	public mutating func write(_ address: UInt16, _ value: UInt8) {
		pages.write(address, value)
	}

	/// Whether the ULA contends `address`. Also asked for I/O ports, whose
	/// high byte the ULA mistakes for a memory address.
	@inlinable
	@inline(__always)
	public func isContended(_ address: UInt16) -> Bool {
		contendedSlots & (1 << UInt8(truncatingIfNeeded: address >> 14)) != 0
	}

	// MARK: - Paging

	/// A write to the 128K's paging port. Ignored once the paging is locked,
	/// and on other models.
	public mutating func writePagingRegister(_ value: UInt8) {
		guard model == .spectrum128k, !isPagingLocked else {
			return
		}
		pagingRegister = value
		isPagingLocked = value & 0x20 != 0
		applyPaging()
	}

	/// Puts back paging from a snapshot.
	public mutating func restorePaging(register: UInt8, locked: Bool) {
		pagingRegister = model == .spectrum128k ? register : 0
		isPagingLocked = model == .spectrum128k && locked
		applyPaging()
	}

	/// The RAM bank in slot 3 on the 128K.
	public var highBank: Int {
		Int(pagingRegister & 0x07)
	}

	/// The ROM in slot 0: always 0, except ROM 1 (48K BASIC) on the 128K.
	public var selectedROM: Int {
		model == .spectrum128k && pagingRegister & 0x10 != 0 ? 1 : 0
	}

	/// Whether the ROM paged in is the 48K BASIC ROM, whose tape routines
	/// the tape traps replace.
	public var isBASICROMPaged: Bool {
		model != .spectrum128k || selectedROM == 1
	}

	/// The page the ULA draws the screen from: bank 5, or on the 128K bank 7
	/// when bit 3 of `7FFD` is set.
	public var screenPage: Int {
		switch model {
			case .spectrum16K, .spectrum48K:
				0
			case .spectrum128k:
				pagingRegister & 0x08 != 0 ? 7 : 5
		}
	}

	private func romPage(_ rom: Int) -> Int {
		ramBankCount + rom
	}

	private mutating func applyPaging() {
		pages.map(page: romPage(selectedROM), toSlot: 0, readOnly: true)
		switch model {
			case .spectrum16K:
				pages.map(page: 0, toSlot: 1)
				pages.unmap(slot: 2)
				pages.unmap(slot: 3)
				contendedSlots = 0b0010
			case .spectrum48K:
				pages.map(page: 0, toSlot: 1)
				pages.map(page: 1, toSlot: 2)
				pages.map(page: 2, toSlot: 3)
				contendedSlots = 0b0010
			case .spectrum128k:
				pages.map(page: 5, toSlot: 1)
				pages.map(page: 2, toSlot: 2)
				pages.map(page: highBank, toSlot: 3)
				// The odd banks share the ULA's bus on the 128K and +2.
				contendedSlots = highBank & 1 != 0 ? 0b1010 : 0b0010
		}
	}
}
