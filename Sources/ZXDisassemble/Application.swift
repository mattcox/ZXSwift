//
//  Application.swift
//  ZXDisassemble
//
//  Created by Matt Cox on 07/06/2024.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

import ArgumentParser
import Foundation
import Z80Disassembly

/// Disassembles a file of Z80 machine code into a text file of instructions.
///
@main
struct Command: AsyncParsableCommand {
	@Option(help: "The input assembly code to disassemble", transform: {
		URL(fileURLWithPath: $0)
	})

/// The machine code.
///
	var input: URL
	
	@Option(help: "The output file to write the disassembled instructions to", transform: {
		URL(fileURLWithPath: $0)
	})

/// Where the instructions go. Defaults to the input with the extension
/// `instructions`.
///
	var output: URL?

/// Checks the input exists and the output can be written.
///
/// - Throws: `ValidationError` if not.
///
	mutating func validate() throws {
		guard FileManager.default.fileExists(atPath: input.path(percentEncoded: false)) else {
			throw ValidationError("Input file does not exist")
		}
		
		if let output {
			if FileManager.default.fileExists(atPath: output.path(percentEncoded: false)) {
				guard FileManager.default.isWritableFile(atPath: output.path(percentEncoded: false)) else {
					throw ValidationError("The provided output file is not writeable")
				}
			}
		}
		else {
			let output = input.deletingPathExtension().appendingPathExtension("instructions")
			if FileManager.default.fileExists(atPath: output.path(percentEncoded: false)) {
				guard FileManager.default.isWritableFile(atPath: output.path(percentEncoded: false)) else {
					throw ValidationError("The output file is not writeable")
				}
			}
		}
	}
	
/// Disassembles the input and writes the instructions.
///
/// - Throws: An error if the input can't be read or disassembled, or the
/// output can't be written.
///
	mutating func run() async throws {
		// Read the program from the input URL.
		//
		let program = try Program(contentsOf: input)
		
		// Try to write the disassembled code as a string to the output file.
		//
		let output: URL = {
			if let output = self.output {
				return output
			}
			
			return self.input.deletingPathExtension().appendingPathExtension("instructions")
		}()
		
		try program.disassembled.write(to: output, atomically: true, encoding: .utf8)
	}
}
