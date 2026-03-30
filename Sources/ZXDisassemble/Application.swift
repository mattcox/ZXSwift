//
//  Application.swift
//  ZXDisassemble
//
//  Created by Matt Cox on 07/06/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import ArgumentParser
import Foundation
import Z80
import ZXSwift

@main
struct Command: AsyncParsableCommand {
	@Option(help: "The input assembly code to disassemble", transform: {
		URL(fileURLWithPath: $0)
	})
	var input: URL
	
	@Option(help: "The output file to write the disassembled instructions to", transform: {
		URL(fileURLWithPath: $0)
	})
	var output: URL?

	mutating func validate() throws {
		guard FileManager.default.fileExists(atPath: input.path()) else {
			throw ValidationError("Input file does not exist")
		}
		
		if let output {
			if FileManager.default.fileExists(atPath: output.path()) {
				guard FileManager.default.isWritableFile(atPath: output.path()) else {
					throw ValidationError("The provided output file is not writeable")
				}
			}
		}
		else {
			let output = input.deletingPathExtension().appendingPathExtension("instructions")
			if FileManager.default.fileExists(atPath: output.path()) {
				guard FileManager.default.isWritableFile(atPath: output.path()) else {
					throw ValidationError("The output file is not writeable")
				}
			}
		}
	}
	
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
