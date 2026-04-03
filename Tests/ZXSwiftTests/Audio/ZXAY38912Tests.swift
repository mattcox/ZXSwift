//
//  ZXAY38912Tests.swift
//  ZXSwiftTests
//
//  Created by Codex on 2026-04-02.
//

import XCTest
@testable import ZXSwift

final class ZXAY38912Tests: XCTestCase {
	func testToneGeneratorUsesEightCyclePrescaler() {
		var ay = ZXAY38912()
		configureToneAOnly(period: 1, volume: 0x0F, ay: &ay)

		var toggles = 0
		var previousHigh = ay.mixedSample() > 0
		for _ in 0..<64 {
			ay.advance(cpuCycles: 2) // one AY master clock
			let high = ay.mixedSample() > 0
			if high != previousHigh {
				toggles += 1
				previousHigh = high
			}
		}

		XCTAssertEqual(toggles, 8)
	}

	func testNoiseGeneratorUsesSixteenCyclePrescaler() {
		var ay = ZXAY38912()
		configureNoiseAOnly(period: 1, volume: 0x0F, ay: &ay)

		let initial = ay.mixedSample()
		for _ in 0..<15 {
			ay.advance(cpuCycles: 2)
		}
		let beforeTransition = ay.mixedSample()
		ay.advance(cpuCycles: 2)
		let afterTransition = ay.mixedSample()

		XCTAssertEqual(beforeTransition, initial, accuracy: 1e-12)
		XCTAssertLessThan(initial, 0)
		XCTAssertLessThan(beforeTransition, 0)
		XCTAssertGreaterThan(afterTransition, 0)
	}

	func testEnvelopeUses256CyclePrescaler() {
		var ay = ZXAY38912()
		configureEnvelopeAOnly(shape: 0x0C, period: 1, ay: &ay)

		let initial = ay.mixedSample()
		for _ in 0..<255 {
			ay.advance(cpuCycles: 2)
		}
		let beforeStep = ay.mixedSample()
		ay.advance(cpuCycles: 2)
		let afterStep = ay.mixedSample()

		XCTAssertEqual(beforeStep, initial, accuracy: 1e-12)
		XCTAssertGreaterThan(afterStep, beforeStep)
	}

	private func configureToneAOnly(period: Int, volume: UInt8, ay: inout ZXAY38912) {
		ay.selectRegister(0)
		ay.writeSelectedRegister(UInt8(period & 0xFF))
		ay.selectRegister(1)
		ay.writeSelectedRegister(UInt8((period >> 8) & 0x0F))
		ay.selectRegister(7)
		ay.writeSelectedRegister(0x3E) // enable tone A path only
		ay.selectRegister(8)
		ay.writeSelectedRegister(volume & 0x1F)
	}

	private func configureNoiseAOnly(period: Int, volume: UInt8, ay: inout ZXAY38912) {
		ay.selectRegister(6)
		ay.writeSelectedRegister(UInt8(period & 0x1F))
		ay.selectRegister(7)
		ay.writeSelectedRegister(0x37) // enable noise A path only
		ay.selectRegister(8)
		ay.writeSelectedRegister(volume & 0x1F)
	}

	private func configureEnvelopeAOnly(shape: UInt8, period: Int, ay: inout ZXAY38912) {
		ay.selectRegister(7)
		ay.writeSelectedRegister(0x3F) // disable tone/noise gating for all channels
		ay.selectRegister(8)
		ay.writeSelectedRegister(0x10) // channel A uses envelope
		ay.selectRegister(11)
		ay.writeSelectedRegister(UInt8(period & 0xFF))
		ay.selectRegister(12)
		ay.writeSelectedRegister(UInt8((period >> 8) & 0xFF))
		ay.selectRegister(13)
		ay.writeSelectedRegister(shape & 0x0F)
	}
}
