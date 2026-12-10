//
//  ZXMemory.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import EmulatorKit

/// A Spectrum's ROM and RAM, as the CPU and the ULA see them.
///
/// Everything is 16 KiB pages in a ``PagedMemory``, mapped into the four
/// 16 KiB slots of the address space:
///
/// | Slot | Addresses     | 16K        | 48K        | 128K, +2, +2A, +3        |
/// |------|---------------|------------|------------|--------------------------|
/// | 0    | `0000`–`3FFF` | ROM        | ROM        | ROM 0 or 1 (0 to 3)      |
/// | 1    | `4000`–`7FFF` | RAM        | RAM        | RAM bank 5               |
/// | 2    | `8000`–`BFFF` | (nothing)  | RAM        | RAM bank 2               |
/// | 3    | `C000`–`FFFF` | (nothing)  | RAM        | RAM bank 0–7, selectable |
///
/// RAM banks are pages 0 up, and the ROMs follow them. On the 128K and
/// later, port `7FFD` picks the bank in slot 3, the ROM, and which of banks
/// 5 and 7 the ULA shows; its bit 5 locks the paging until the next reset.
///
/// The +2A and +3 have four ROMs, and a second port, `1FFD`. With its bit 0
/// clear, its bit 2 is the high bit of the ROM's number. With bit 0 set,
/// all four slots hold RAM, in one of four layouts its bits 1 and 2 pick:
/// banks 0, 1, 2, 3; 4, 5, 6, 7; 4, 5, 6, 3; or 4, 7, 6, 3.
///
public struct ZXMemory: Sendable {
/// The Spectrum the memory belongs to.
///
	public let model: Model

/// The pages and the current mapping.
///
	public var pages: PagedMemory

/// One bit per slot, set when the ULA contends that slot.
///
	@usableFromInline
	var contendedSlots: UInt8

/// One bit per slot, set when the ULA contends that slot for cycles
/// without a memory request: the same as ``contendedSlots``, except on
/// the +2A and +3, whose gate array contends none.
///
	@usableFromInline
	var contendedSlotsWithoutMemoryRequest: UInt8

/// The last value written to port `7FFD` (128K and later only).
///
	public private(set) var pagingRegister: UInt8 = 0

/// The last value written to port `1FFD` (+2A and +3 only).
///
	public private(set) var plus3PagingRegister: UInt8 = 0

/// Whether bit 5 of `7FFD` has locked the paging.
///
	public private(set) var isPagingLocked = false

/// The size of a RAM bank or ROM: 16 KiB.
///
	public static let pageSize = 16 * 1024

/// The power of two of ``pageSize``, given to every read and write so the
/// slot and offset come from constants.
///
	@usableFromInline
	static let pageShift: UInt16 = 14

/// The number of RAM banks: 1, 3 or 8.
///
	public var ramBankCount: Int {
		model.ramSize / Self.pageSize
	}

/// Creates the memory with the ROM in place, RAM cleared, and the paging
/// as at power-on.
///
/// - Parameters:
///   - model: The Spectrum the memory belongs to.
///   - rom: The ROM, ``Model/romSize`` bytes.
///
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
		contendedSlotsWithoutMemoryRequest = 0
		applyPaging()
	}

/// Clears the RAM and resets the paging, as at power-on. The ROM stays.
///
	public mutating func reset() {
		pages.clear(pages: 0..<ramBankCount)
		pagingRegister = 0
		plus3PagingRegister = 0
		isPagingLocked = false
		applyPaging()
	}

/// Reads a byte through the current paging.
///
/// - Parameters:
///   - address: The CPU address.
///
/// - Returns: The byte.
///
	@inlinable
	@inline(__always)
	public func read(_ address: UInt16) -> UInt8 {
		pages.read(address, slotShift: Self.pageShift)
	}

/// Writes a byte through the current paging. Writes to ROM are discarded.
///
/// - Parameters:
///   - address: The CPU address.
///   - value: The byte to write.
///
	@inlinable
	@inline(__always)
	public mutating func write(_ address: UInt16, _ value: UInt8) {
		pages.write(address, value, slotShift: Self.pageShift)
	}

/// Whether the ULA contends `address`. Also asked for I/O ports, whose
/// high byte the ULA mistakes for a memory address.
///
/// - Parameters:
///   - address: The address, or port.
///
/// - Returns: Whether it is contended.
///
	@inlinable
	@inline(__always)
	public func isContended(_ address: UInt16) -> Bool {
		contendedSlots & (1 << UInt8(truncatingIfNeeded: address >> 14)) != 0
	}

/// Whether the ULA contends `address` in a cycle without a memory request:
/// an instruction's internal cycles, or an I/O cycle with the port's high
/// byte on the address bus. Never on the +2A and +3.
///
/// - Parameters:
///   - address: The address, or port.
///
/// - Returns: Whether it is contended.
///
	@inlinable
	@inline(__always)
	public func isContendedWithoutMemoryRequest(_ address: UInt16) -> Bool {
		contendedSlotsWithoutMemoryRequest & (1 << UInt8(truncatingIfNeeded: address >> 14)) != 0
	}

/// A write to the paging port `7FFD`. Ignored once the paging is locked,
/// and on models without paging.
///
/// - Parameters:
///   - value: The value written to port `7FFD`.
///
	public mutating func writePagingRegister(_ value: UInt8) {
		guard model.paging != .none, !isPagingLocked else {
			return
		}
		pagingRegister = value
		isPagingLocked = value & 0x20 != 0
		applyPaging()
	}

/// A write to the +2A and +3's second paging port, `1FFD`. Ignored once
/// the paging is locked, and on other models. Bits 3 and 4, the disk motor
/// and the printer strobe, don't affect the memory.
///
/// - Parameters:
///   - value: The value written to port `1FFD`.
///
	public mutating func writePlus3PagingRegister(_ value: UInt8) {
		guard model.paging == .plus3, !isPagingLocked else {
			return
		}
		plus3PagingRegister = value
		applyPaging()
	}

/// Puts back paging from a snapshot.
///
/// - Parameters:
///   - register: The last value written to port `7FFD`.
///   - plus3Register: The last value written to port `1FFD`.
///   - locked: Whether paging is locked.
///
	public mutating func restorePaging(register: UInt8, plus3Register: UInt8 = 0, locked: Bool) {
		pagingRegister = model.paging != .none ? register : 0
		plus3PagingRegister = model.paging == .plus3 ? plus3Register : 0
		isPagingLocked = model.paging != .none && locked
		applyPaging()
	}

/// The RAM bank in slot 3 on the 128K and later, unless the +2A or +3 has
/// all-RAM paging.
///
	public var highBank: Int {
		Int(pagingRegister & 0x07)
	}

/// Whether the +2A or +3 has RAM in all four slots.
///
	public var isAllRAM: Bool {
		model.paging == .plus3 && plus3PagingRegister & 0x01 != 0
	}

/// The ROM in slot 0: always 0 on the 16K and 48K, 0 or 1 on the 128K and
/// +2, and 0 to 3 on the +2A and +3. The last is the 48K BASIC ROM.
///
	public var selectedROM: Int {
		switch model.paging {
			case .none:
				0
			case .spectrum128:
				Int(pagingRegister >> 4) & 1
			case .plus3:
				Int(pagingRegister >> 4) & 1 | Int(plus3PagingRegister >> 1) & 2
		}
	}

/// Whether the ROM paged in is the 48K BASIC ROM, whose tape routines
/// the tape traps replace.
///
	public var isBASICROMPaged: Bool {
		switch model.paging {
			case .none:
				true
			case .spectrum128:
				selectedROM == 1
			case .plus3:
				!isAllRAM && selectedROM == 3
		}
	}

/// The page the ULA draws the screen from: bank 5, or on the 128K and
/// later bank 7 when bit 3 of `7FFD` is set.
///
	public var screenPage: Int {
		model.paging == .none ? 0 : (pagingRegister & 0x08 != 0 ? 7 : 5)
	}

// The page that holds a ROM: the ROMs follow the RAM banks.
//
// - Parameters:
//   - rom: The ROM, 0 to 3.
//
// - Returns: The page.
//
	private func romPage(_ rom: Int) -> Int {
		ramBankCount + rom
	}

// Maps the pages into the slots for the model and the paging register, and
// works out which slots the ULA contends.
//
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
			case .spectrum128k, .spectrumPlus2:
				pages.map(page: 5, toSlot: 1)
				pages.map(page: 2, toSlot: 2)
				pages.map(page: highBank, toSlot: 3)
				// The odd banks share the ULA's bus on the 128K and +2.
				//
				contendedSlots = highBank & 1 != 0 ? 0b1010 : 0b0010
			case .spectrumPlus2A, .spectrumPlus3:
				let banks: (Int, Int, Int, Int)
				if isAllRAM {
					switch (plus3PagingRegister >> 1) & 0x03 {
						case 0:
							banks = (0, 1, 2, 3)
						case 1:
							banks = (4, 5, 6, 7)
						case 2:
							banks = (4, 5, 6, 3)
						default:
							banks = (4, 7, 6, 3)
					}
					pages.map(page: banks.0, toSlot: 0)
				}
				else {
					banks = (romPage(selectedROM), 5, 2, highBank)
				}
				pages.map(page: banks.1, toSlot: 1)
				pages.map(page: banks.2, toSlot: 2)
				pages.map(page: banks.3, toSlot: 3)

				// Banks 4 to 7 share the gate array's bus on the +2A and +3.
				//
				let isContended = { (page: Int) -> Bool in (4...7).contains(page) }
				contendedSlots = (isContended(banks.0) ? 0b0001 : 0) | (isContended(banks.1) ? 0b0010 : 0)
					| (isContended(banks.2) ? 0b0100 : 0) | (isContended(banks.3) ? 0b1000 : 0)
		}
		contendedSlotsWithoutMemoryRequest = model.hasGateArray ? 0 : contendedSlots
	}
}
