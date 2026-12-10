//
//  ZXSnapshotFile.swift
//  ZXCore
//
//  Created by Matt Cox on 09/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import Z80Core

/// A machine's state read from a snapshot file in one of the formats other
/// emulators save: `.sna`, `.z80` or `.szx`.
///
/// Each format holds the Z80's registers, the RAM, the border, and the paging
/// and AY of the 128K and later. Version 3 `.z80` files and `.szx` files also hold the
/// T-state in the frame the snapshot was taken at; the others start at
/// T-state 69664, a little before the frame interrupt, as they do in Fuse.
/// Peripherals a file describes, such as disk interfaces, are left out.
///
public struct ZXSnapshotFile: Sendable {
/// A snapshot file format.
///
	public enum Format: Sendable, Equatable {
/// The `.sna` format: 27 bytes of registers, then the RAM.
///
		case sna

/// The `.z80` format, in any of its three versions.
///
		case z80

/// The `.szx` format: blocks of state, the RAM pages perhaps compressed.
///
		case szx
	}

/// The file's format.
///
	public let format: Format

/// The Spectrum the snapshot was taken on.
///
	public let model: Model

/// The Z80, with ``Z80CPU/cycles`` the T-state in the frame.
///
	public var cpu = Z80CPU()

/// The RAM, one array of ``ZXMemory/pageSize`` bytes for each of the model's
/// RAM pages, in ``ZXMemory``'s order: the 48K's from `4000` up, the 128K
/// and later's by bank.
///
	public var ramPages: [[UInt8]]

/// The last value written to the paging port of the 128K and later, `7FFD`.
///
	public var pagingRegister: UInt8 = 0

/// The last value written to the +2A and +3's second paging port, `1FFD`.
///
	public var plus3PagingRegister: UInt8 = 0

/// The border colour, 0 to 7.
///
	public var borderColor: UInt8 = 0

/// The AY's register values, or empty for a model without one.
///
	public var ayRegisters: [UInt8] = []

/// The AY register selected by the last write to `FFFD`.
///
	public var aySelectedRegister: UInt8 = 0

/// Reads a snapshot file, working out its format from its contents.
///
/// - Parameters:
///   - bytes: The whole file.
///   - inflate: Decompresses zlib data, for `.szx` files with compressed
///     RAM pages.
///
/// - Throws: ``ZXSnapshotFileError`` if the file is malformed, or is from a
///   model or in a form this emulator doesn't support.
///
	public init(bytes: [UInt8], inflate: ZXTapeImage.Inflate? = nil) throws(ZXSnapshotFileError) {
		try self.init(bytes: bytes, format: Self.format(of: bytes), inflate: inflate)
	}

/// Reads a snapshot file in a known format.
///
/// - Parameters:
///   - bytes: The whole file.
///   - format: The file's format.
///   - inflate: Decompresses zlib data, for `.szx` files with compressed
///     RAM pages.
///
/// - Throws: ``ZXSnapshotFileError`` if the file is malformed, or is from a
///   model or in a form this emulator doesn't support.
///
	public init(bytes: [UInt8], format: Format, inflate: ZXTapeImage.Inflate? = nil) throws(ZXSnapshotFileError) {
		switch format {
			case .sna:
				self = try Self.readSNA(bytes)
			case .z80:
				self = try Self.readZ80(bytes)
			case .szx:
				self = try Self.readSZX(bytes, inflate: inflate)
		}
	}

/// Works out a snapshot file's format from its contents: an `.szx` file
/// starts with `ZXST`, and a `.sna` file is one of three exact sizes.
/// Anything else is taken to be a `.z80` file.
///
/// - Parameters:
///   - bytes: The whole file.
///
/// - Returns: The format.
///
	public static func format(of bytes: [UInt8]) -> Format {
		if bytes.count >= 4 && bytes[0] == 0x5A && bytes[1] == 0x58 && bytes[2] == 0x53 && bytes[3] == 0x54 {
			return .szx
		}
		switch bytes.count {
			case snaHeaderLength + 3 * pageSize, sna128ShortLength, sna128LongLength:
				return .sna
			default:
				return .z80
		}
	}

/// Puts the snapshot into `machine`, which must be the same model. The
/// machine is reset first; its tape is stopped and emptied.
///
/// - Parameters:
///   - machine: The machine.
///
	public func apply(to machine: inout ZXMachine) {
		precondition(machine.model == model, "A \(model.displayName) snapshot can't go into a \(machine.model.displayName) machine")
		machine.reset()
		for (page, bytes) in ramPages.enumerated() {
			machine.bus.memory.pages.load(bytes, intoPage: page)
		}
		machine.bus.memory.restorePaging(register: pagingRegister, plus3Register: plus3PagingRegister, locked: pagingRegister & 0x20 != 0)
		machine.bus.borderColor = borderColor & 0x07
		if !ayRegisters.isEmpty {
			for (index, value) in ayRegisters.enumerated() {
				machine.bus.sound.ay?.selectRegister(UInt8(truncatingIfNeeded: index))
				machine.bus.sound.ay?.writeSelectedRegister(value)
			}
			machine.bus.sound.ay?.selectRegister(aySelectedRegister)
		}
		var cpu = cpu
		let cycle = cpu.cycles
		cpu.cycles = machine.cpu.cycles
		machine.cpu = cpu
		machine.move(toFrameCycle: cycle)
	}

// The size of a RAM page, and of the parts of the file formats.
//
	private static let pageSize = ZXMemory.pageSize
	private static let snaHeaderLength = 27
	private static let sna128ShortLength = snaHeaderLength + 3 * pageSize + 4 + 5 * pageSize
	private static let sna128LongLength = sna128ShortLength + pageSize
	private static let z80HeaderLength = 30

// The frame T-state a snapshot without one starts at, as in Fuse.
//
	private static let defaultCycle = 69_664

// A snapshot of `model` with its RAM cleared, for the readers to fill in.
//
// - Parameters:
//   - format: The file's format.
//   - model: The Spectrum the snapshot was taken on.
//
	private init(format: Format, model: Model) {
		self.format = format
		self.model = model
		cpu.cycles = Self.defaultCycle
		ramPages = [[UInt8]](repeating: [UInt8](repeating: 0, count: Self.pageSize), count: model.ramSize / Self.pageSize)
		if model.hasAY {
			ayRegisters = [UInt8](repeating: 0, count: 16)
		}
	}

// The page in ``ramPages`` that holds a 128K RAM bank, on `model`, or
// `nil` if the model doesn't have it. The 16K and 48K have banks 5, 2
// and 0 at `4000`, `8000` and `C000`.
//
// - Parameters:
//   - bank: The 128K bank, 0 to 7.
//   - model: The Spectrum.
//
// - Returns: The page.
//
	private static func page(ofBank bank: Int, on model: Model) -> Int? {
		switch model {
			case .spectrum16K:
				bank == 5 ? 0 : nil
			case .spectrum48K:
				switch bank {
					case 5: 0
					case 2: 1
					case 0: 2
					default: nil
				}
			case .spectrum128k, .spectrumPlus2, .spectrumPlus2A, .spectrumPlus3:
				(0..<8).contains(bank) ? bank : nil
		}
	}

// Reads a little-endian word.
//
// - Parameters:
//   - bytes: The file.
//   - offset: Where the word is.
//
// - Returns: The word.
//
	private static func word(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
		UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
	}

// Reads a `.sna` file: the registers, the 48K's RAM, and for the 128K,
// PC, the paging port and the other five or six banks.
//
// - Parameters:
//   - bytes: The file.
//
// - Returns: The snapshot.
//
// - Throws: ``ZXSnapshotFileError`` if the file is the wrong size.
//
	private static func readSNA(_ bytes: [UInt8]) throws(ZXSnapshotFileError) -> ZXSnapshotFile {
		let is128K: Bool
		switch bytes.count {
			case snaHeaderLength + 3 * pageSize:
				is128K = false
			case sna128ShortLength, sna128LongLength:
				is128K = true
			default:
				throw ZXSnapshotFileError(reason: "A .sna file is 49179, 131103 or 147487 bytes; this one is \(bytes.count).")
		}

		var snapshot = ZXSnapshotFile(format: .sna, model: is128K ? .spectrum128k : .spectrum48K)
		snapshot.cpu.i = bytes[0]
		snapshot.cpu.hlAlternate = word(bytes, 1)
		snapshot.cpu.deAlternate = word(bytes, 3)
		snapshot.cpu.bcAlternate = word(bytes, 5)
		snapshot.cpu.afAlternate = word(bytes, 7)
		snapshot.cpu.hl = word(bytes, 9)
		snapshot.cpu.de = word(bytes, 11)
		snapshot.cpu.bc = word(bytes, 13)
		snapshot.cpu.iy = word(bytes, 15)
		snapshot.cpu.ix = word(bytes, 17)
		snapshot.cpu.iff1 = bytes[19] & 0x04 != 0
		snapshot.cpu.iff2 = snapshot.cpu.iff1
		snapshot.cpu.r = bytes[20]
		snapshot.cpu.af = word(bytes, 21)
		snapshot.cpu.sp = word(bytes, 23)
		snapshot.cpu.interruptMode = bytes[25] & 0x03
		snapshot.borderColor = bytes[26] & 0x07

		// The RAM from 4000 is banks 5, 2, and the bank paged at C000.
		//
		let ram = snaHeaderLength
		let pagingOffset = ram + 3 * pageSize
		let pagedBank = is128K ? Int(bytes[pagingOffset + 2] & 0x07) : 0
		for (index, bank) in [5, 2, pagedBank].enumerated() {
			let start = ram + index * pageSize
			snapshot.ramPages[page(ofBank: bank, on: snapshot.model)!] = Array(bytes[start..<(start + pageSize)])
		}

		guard is128K else {
			// The 48K format keeps PC on the stack, as if an interrupt had
			// just pushed it: RETN takes it off.
			//
			let sp = snapshot.cpu.sp
			snapshot.cpu.pc = UInt16(snapshot.read(sp)) | UInt16(snapshot.read(sp &+ 1)) << 8
			snapshot.cpu.sp = sp &+ 2
			return snapshot
		}

		snapshot.cpu.pc = word(bytes, pagingOffset)
		snapshot.pagingRegister = bytes[pagingOffset + 2]
		var start = pagingOffset + 4
		for bank in 0..<8 where bank != 5 && bank != 2 && bank != pagedBank {
			guard start + pageSize <= bytes.count else {
				throw ZXSnapshotFileError(reason: "The .sna file ends before bank \(bank).")
			}
			snapshot.ramPages[bank] = Array(bytes[start..<(start + pageSize)])
			start += pageSize
		}
		return snapshot
	}

// Reads a byte of the snapshot's RAM as the Z80 sees it, with the 48K's
// memory map.
//
// - Parameters:
//   - address: The address, from `4000`.
//
// - Returns: The byte, or `FF` in the ROM.
//
	private func read(_ address: UInt16) -> UInt8 {
		guard address >= 0x4000 else {
			return 0xFF
		}
		let slot = Int(address >> 14) - 1
		guard slot < ramPages.count else {
			return 0xFF
		}
		return ramPages[slot][Int(address & 0x3FFF)]
	}

// Reads a `.z80` file. Version 1 holds a 48K's RAM after a 30-byte
// header; versions 2 and 3 add a second header with the model, the
// paging ports and the frame T-state, then hold the RAM as numbered
// pages. Either may compress runs of bytes.
//
// - Parameters:
//   - bytes: The file.
//
// - Returns: The snapshot.
//
// - Throws: ``ZXSnapshotFileError`` if the file is malformed, or is from
//   a model this emulator doesn't support.
//
	private static func readZ80(_ bytes: [UInt8]) throws(ZXSnapshotFileError) -> ZXSnapshotFile {
		guard bytes.count >= z80HeaderLength else {
			throw ZXSnapshotFileError(reason: "The .z80 file is too short for its header.")
		}
		// Old programs wrote FF for 1 here.
		//
		let flags = bytes[12] == 0xFF ? 0x01 : bytes[12]
		let pc = word(bytes, 6)
		let isVersion1 = pc != 0

		var model = Model.spectrum48K
		var extraLength = 0
		if !isVersion1 {
			guard bytes.count >= z80HeaderLength + 2 else {
				throw ZXSnapshotFileError(reason: "The .z80 file ends before its second header.")
			}
			extraLength = Int(word(bytes, z80HeaderLength))
			guard extraLength == 23 || extraLength == 54 || extraLength == 55 else {
				throw ZXSnapshotFileError(reason: "A .z80 file's second header is 23, 54 or 55 bytes; this one is \(extraLength).")
			}
			guard bytes.count >= z80HeaderLength + 2 + extraLength else {
				throw ZXSnapshotFileError(reason: "The .z80 file ends inside its second header.")
			}
			model = try z80Model(
				hardware: bytes[34],
				isVersion2: extraLength == 23,
				modified: bytes[37] & 0x80 != 0
			)
		}

		var snapshot = ZXSnapshotFile(format: .z80, model: model)
		snapshot.cpu.a = bytes[0]
		snapshot.cpu.f = bytes[1]
		snapshot.cpu.bc = word(bytes, 2)
		snapshot.cpu.hl = word(bytes, 4)
		snapshot.cpu.pc = pc
		snapshot.cpu.sp = word(bytes, 8)
		snapshot.cpu.i = bytes[10]
		snapshot.cpu.r = bytes[11] & 0x7F | (flags & 0x01) << 7
		snapshot.borderColor = (flags >> 1) & 0x07
		snapshot.cpu.de = word(bytes, 13)
		snapshot.cpu.bcAlternate = word(bytes, 15)
		snapshot.cpu.deAlternate = word(bytes, 17)
		snapshot.cpu.hlAlternate = word(bytes, 19)
		snapshot.cpu.afAlternate = UInt16(bytes[21]) << 8 | UInt16(bytes[22])
		snapshot.cpu.iy = word(bytes, 23)
		snapshot.cpu.ix = word(bytes, 25)
		snapshot.cpu.iff1 = bytes[27] != 0
		snapshot.cpu.iff2 = bytes[28] != 0
		snapshot.cpu.interruptMode = bytes[29] & 0x03

		if isVersion1 {
			let data = bytes[z80HeaderLength...]
			let ram: [UInt8]
			if flags & 0x20 != 0 {
				// Compressed, then the end marker 00 ED ED 00.
				//
				ram = try decompressZ80(data, count: 3 * pageSize)
			}
			else {
				guard data.count >= 3 * pageSize else {
					throw ZXSnapshotFileError(reason: "The .z80 file ends inside its RAM.")
				}
				ram = Array(data.prefix(3 * pageSize))
			}
			for page in 0..<3 {
				snapshot.ramPages[page] = Array(ram[(page * pageSize)..<((page + 1) * pageSize)])
			}
			return snapshot
		}

		snapshot.cpu.pc = word(bytes, 32)
		if model.paging != .none {
			snapshot.pagingRegister = bytes[35]
			snapshot.aySelectedRegister = bytes[38] & 0x0F
			snapshot.ayRegisters = Array(bytes[39..<55])
		}
		if extraLength >= 54 {
			// The T-state is given as a count down within a quarter of the
			// frame, and which quarter.
			//
			let quarter = model.cyclesPerFrame / 4
			let countDown = Int(word(bytes, 55))
			let quarterIndex = Int(bytes[57])
			let cycle = ((quarterIndex + 1) % 4 + 1) * quarter - (countDown + 1)
			snapshot.cpu.cycles = (0..<model.cyclesPerFrame).contains(cycle) ? cycle : 0
		}
		if extraLength == 55 && model.paging == .plus3 {
			snapshot.plus3PagingRegister = bytes[z80HeaderLength + 2 + 54]
		}

		var offset = z80HeaderLength + 2 + extraLength
		while offset < bytes.count {
			guard offset + 3 <= bytes.count else {
				throw ZXSnapshotFileError(reason: "The .z80 file ends inside a page header at byte \(offset).")
			}
			let length = Int(word(bytes, offset))
			let number = Int(bytes[offset + 2])
			offset += 3
			let stored = length == 0xFFFF ? pageSize : length
			guard offset + stored <= bytes.count else {
				throw ZXSnapshotFileError(reason: "The .z80 file ends inside page \(number).")
			}
			let data = bytes[offset..<(offset + stored)]
			offset += stored

			// Pages 3 to 10 are the 128K's banks; on the 16K and 48K, pages
			// 8, 4 and 5 are 4000, 8000 and C000. Others are ROMs, kept by
			// some emulators: they are skipped.
			//
			let bank: Int?
			if model.paging != .none {
				bank = (3...10).contains(number) ? number - 3 : nil
			}
			else {
				switch number {
					case 8: bank = 5
					case 4: bank = 2
					case 5: bank = 0
					default: bank = nil
				}
			}
			guard let bank, let page = page(ofBank: bank, on: model) else {
				continue
			}
			snapshot.ramPages[page] = length == 0xFFFF ? Array(data) : try decompressZ80(data, count: pageSize)
		}
		return snapshot
	}

// The model a version 2 or 3 `.z80` file's hardware byte names.
//
// - Parameters:
//   - hardware: The hardware byte.
//   - isVersion2: Whether the file is version 2, which numbers the
//     128K models differently.
//   - modified: The flag that makes a 48K a 16K, a 128K a +2, and a +3 a
//     +2A.
//
// - Returns: The model.
//
// - Throws: ``ZXSnapshotFileError`` for a model this emulator doesn't
//   support.
//
	private static func z80Model(hardware: UInt8, isVersion2: Bool, modified: Bool) throws(ZXSnapshotFileError) -> Model {
		switch (hardware, isVersion2) {
			case (0, _), (1, _), (3, false):
				// A 48K, perhaps with an Interface 1 or a +D.
				//
				return modified ? .spectrum16K : .spectrum48K
			case (3, true), (4, _), (5, false), (6, false):
				// A 128K, perhaps with an Interface 1 or a +D; or a +2.
				//
				return modified ? .spectrumPlus2 : .spectrum128k
			case (12, false):
				return .spectrumPlus2
			case (7, _), (8, _):
				// A +3, or a +2A.
				//
				return modified ? .spectrumPlus2A : .spectrumPlus3
			case (13, false):
				return .spectrumPlus2A
			default:
				throw ZXSnapshotFileError(reason: "The .z80 file is from hardware type \(hardware), which isn't supported.")
		}
	}

// Expands a `.z80` file's compressed data: `ED ED n b` is `n` copies of
// `b`, and every other byte is itself. Version 1 files end the data
// with `00 ED ED 00`.
//
// - Parameters:
//   - data: The compressed data.
//   - count: The bytes it expands to.
//
// - Returns: The bytes.
//
// - Throws: ``ZXSnapshotFileError`` if they don't come to `count`.
//
	private static func decompressZ80(_ data: ArraySlice<UInt8>, count: Int) throws(ZXSnapshotFileError) -> [UInt8] {
		var output = [UInt8]()
		output.reserveCapacity(count)
		var index = data.startIndex
		while index < data.endIndex && output.count < count {
			let byte = data[index]
			if byte == 0xED && index + 3 < data.endIndex && data[index + 1] == 0xED {
				let run = Int(data[index + 2])
				guard output.count + run <= count else {
					break
				}
				for _ in 0..<run {
					output.append(data[index + 3])
				}
				index += 4
			}
			else {
				output.append(byte)
				index += 1
			}
		}
		guard output.count == count else {
			throw ZXSnapshotFileError(reason: "A compressed .z80 page expands to \(output.count) bytes, not \(count).")
		}
		return output
	}

// Reads an `.szx` file: an 8-byte header naming the model, then blocks,
// each a 4-character ID, a length, and data. Blocks for hardware this
// emulator doesn't have are skipped.
//
// - Parameters:
//   - bytes: The file.
//   - inflate: Decompresses zlib data, for compressed RAM pages.
//
// - Returns: The snapshot.
//
// - Throws: ``ZXSnapshotFileError`` if the file is malformed, or is from
//   a model this emulator doesn't support.
//
	private static func readSZX(_ bytes: [UInt8], inflate: ZXTapeImage.Inflate?) throws(ZXSnapshotFileError) -> ZXSnapshotFile {
		guard bytes.count >= 8, format(of: bytes) == .szx else {
			throw ZXSnapshotFileError(reason: "An .szx file starts with ZXST and an 8-byte header.")
		}
		let version = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
		let model: Model
		switch bytes[6] {
			case 0:
				model = .spectrum16K
			case 1:
				model = .spectrum48K
			case 2:
				model = .spectrum128k
			case 3:
				model = .spectrumPlus2
			case 4:
				model = .spectrumPlus2A
			case 5:
				model = .spectrumPlus3
			default:
				throw ZXSnapshotFileError(reason: "The .szx file is from machine type \(bytes[6]), which isn't supported.")
		}

		var snapshot = ZXSnapshotFile(format: .szx, model: model)
		var offset = 8
		while offset + 8 <= bytes.count {
			let id = (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
			let length = Int(word(bytes, offset + 4)) | Int(word(bytes, offset + 6)) << 16
			offset += 8
			guard length <= bytes.count - offset else {
				throw ZXSnapshotFileError(reason: "The .szx file ends inside a block at byte \(offset - 8).")
			}
			let data = Array(bytes[offset..<(offset + length)])
			offset += length

			switch id {
				case (0x5A, 0x38, 0x30, 0x52):
					// Z80R: the registers.
					//
					try snapshot.readSZXRegisters(data, version: version)
				case (0x53, 0x50, 0x43, 0x52):
					// SPCR: the border and the paging port.
					//
					guard data.count >= 2 else {
						throw ZXSnapshotFileError(reason: "The .szx file's SPCR block is too short.")
					}
					snapshot.borderColor = data[0] & 0x07
					if model.paging != .none {
						snapshot.pagingRegister = data[1]
					}
					if model.paging == .plus3 && data.count >= 3 {
						snapshot.plus3PagingRegister = data[2]
					}
				case (0x52, 0x41, 0x4D, 0x50):
					// RAMP: a RAM page.
					//
					try snapshot.readSZXPage(data, inflate: inflate)
				case (0x41, 0x59, 0x00, 0x00):
					// AY: the sound chip.
					//
					guard data.count >= 18 else {
						throw ZXSnapshotFileError(reason: "The .szx file's AY block is too short.")
					}
					if model.hasAY {
						snapshot.aySelectedRegister = data[1] & 0x0F
						snapshot.ayRegisters = Array(data[2..<18])
					}
				default:
					break
			}
		}
		return snapshot
	}

// Reads an `.szx` file's Z80R block: the registers, the interrupt state
// and the frame T-state.
//
// - Parameters:
//   - data: The block's data.
//   - version: The file's version, major then minor.
//
// - Throws: ``ZXSnapshotFileError`` if the block is the wrong size.
//
	private mutating func readSZXRegisters(_ data: [UInt8], version: UInt16) throws(ZXSnapshotFileError) {
		guard data.count >= 37 else {
			throw ZXSnapshotFileError(reason: "The .szx file's Z80R block is too short.")
		}
		cpu.af = UInt16(data[1]) << 8 | UInt16(data[0])
		cpu.bc = Self.word(data, 2)
		cpu.de = Self.word(data, 4)
		cpu.hl = Self.word(data, 6)
		cpu.afAlternate = UInt16(data[9]) << 8 | UInt16(data[8])
		cpu.bcAlternate = Self.word(data, 10)
		cpu.deAlternate = Self.word(data, 12)
		cpu.hlAlternate = Self.word(data, 14)
		cpu.ix = Self.word(data, 16)
		cpu.iy = Self.word(data, 18)
		cpu.sp = Self.word(data, 20)
		cpu.pc = Self.word(data, 22)
		cpu.i = data[24]
		cpu.r = data[25]
		cpu.iff1 = data[26] != 0
		cpu.iff2 = data[27] != 0
		cpu.interruptMode = data[28] & 0x03
		let cycle = Int(Self.word(data, 29)) | Int(Self.word(data, 31)) << 16
		cpu.cycles = cycle < model.cyclesPerFrame ? cycle : 0
		if version >= 0x0101 {
			let flags = data[34]
			cpu.isAfterEI = flags & 0x01 != 0
			cpu.isHalted = flags & 0x02 != 0
			if flags & 0x04 != 0 {
				// The last instruction set the flags.
				//
				cpu.q = cpu.f
			}
			if version >= 0x0104 {
				cpu.wz = Self.word(data, 35)
			}
		}
	}

// Reads an `.szx` file's RAMP block: a flags word (bit 0 set if the page
// is zlib-compressed), the 128K bank number, then the page.
//
// - Parameters:
//   - data: The block's data.
//   - inflate: Decompresses zlib data.
//
// - Throws: ``ZXSnapshotFileError`` if the page is malformed, or is
//   compressed and can't be decompressed.
//
	private mutating func readSZXPage(_ data: [UInt8], inflate: ZXTapeImage.Inflate?) throws(ZXSnapshotFileError) {
		guard data.count >= 3 else {
			throw ZXSnapshotFileError(reason: "The .szx file's RAMP block is too short.")
		}
		let bank = Int(data[2])
		guard let page = Self.page(ofBank: bank, on: model) else {
			return
		}
		let stored = Array(data[3...])
		let bytes: [UInt8]
		if data[0] & 0x01 != 0 {
			guard let inflate else {
				throw ZXSnapshotFileError(reason: "The .szx file's RAM is compressed with zlib, which this host doesn't provide.")
			}
			guard let inflated = inflate(stored) else {
				throw ZXSnapshotFileError(reason: "The .szx file's RAM bank \(bank) can't be decompressed.")
			}
			bytes = inflated
		}
		else {
			bytes = stored
		}
		guard bytes.count == Self.pageSize else {
			throw ZXSnapshotFileError(reason: "The .szx file's RAM bank \(bank) is \(bytes.count) bytes, not \(Self.pageSize).")
		}
		ramPages[page] = bytes
	}
}

/// Why a snapshot file couldn't be read.
///
public struct ZXSnapshotFileError: Error, Equatable, Sendable {
/// What is wrong.
///
	public let reason: String

/// Initialize a new error.
///
/// - Parameters:
///   - reason: What is wrong.
///
	public init(reason: String) {
		self.reason = reason
	}
}
