//
//  BitSetTests.swift
//  ZXSwiftTests
//
//  Created by Matt Cox on 09/06/2024.
//  Copyright © 2024 Matt Cox. All rights reserved.
//

import XCTest
@testable import ZXSwift

final class BitSetTests: XCTestCase {
	func testSubscriptGetter() async throws {
		let bitSet0 = BitSet<UInt8>(0b00000000)
		for i in 0..<8 {
			XCTAssertEqual(bitSet0[i], false)
		}
		
		let bitSet1 = BitSet<UInt8>(0b00000001)
		for i in 0..<8 {
			XCTAssertEqual(bitSet1[i], i == 0 ? true : false)
		}
		
		let bitSet2 = BitSet<UInt8>(0b00000010)
		for i in 0..<8 {
			XCTAssertEqual(bitSet2[i], i == 1 ? true : false)
		}
		
		let bitSet4 = BitSet<UInt8>(0b00000100)
		for i in 0..<8 {
			XCTAssertEqual(bitSet4[i], i == 2 ? true : false)
		}
		
		let bitSet8 = BitSet<UInt8>(0b00001000)
		for i in 0..<8 {
			XCTAssertEqual(bitSet8[i], i == 3 ? true : false)
		}
		
		let bitSet16 = BitSet<UInt8>(0b00010000)
		for i in 0..<8 {
			XCTAssertEqual(bitSet16[i], i == 4 ? true : false)
		}
		
		let bitSet32 = BitSet<UInt8>(0b00100000)
		for i in 0..<8 {
			XCTAssertEqual(bitSet32[i], i == 5 ? true : false)
		}
		
		let bitSet64 = BitSet<UInt8>(0b01000000)
		for i in 0..<8 {
			XCTAssertEqual(bitSet64[i], i == 6 ? true : false)
		}
		
		let bitSet128 = BitSet<UInt8>(0b10000000)
		for i in 0..<8 {
			XCTAssertEqual(bitSet128[i], i == 7 ? true : false)
		}
		
		let bitSet255 = BitSet<UInt8>(0b11111111)
		for i in 0..<8 {
			XCTAssertEqual(bitSet255[i], true)
		}
	}
	
	func testSubscriptSetter() async throws {
		var bitSet1 = BitSet<UInt8>(0b00000000)
		bitSet1[0] = true
		XCTAssertEqual(bitSet1, 0b00000001)
		bitSet1[0] = false
		XCTAssertEqual(bitSet1, 0b00000000)
		
		var bitSet2 = BitSet<UInt8>(0b00000000)
		bitSet2[1] = true
		XCTAssertEqual(bitSet2, 0b00000010)
		bitSet2[1] = false
		XCTAssertEqual(bitSet2, 0b00000000)
		
		var bitSet4 = BitSet<UInt8>(0b00000000)
		bitSet4[2] = true
		XCTAssertEqual(bitSet4, 0b00000100)
		bitSet4[2] = false
		XCTAssertEqual(bitSet4, 0b00000000)
		
		var bitSet8 = BitSet<UInt8>(0b00000000)
		bitSet8[3] = true
		XCTAssertEqual(bitSet8, 0b00001000)
		bitSet8[3] = false
		XCTAssertEqual(bitSet8, 0b00000000)
		
		var bitSet16 = BitSet<UInt8>(0b00000000)
		bitSet16[4] = true
		XCTAssertEqual(bitSet16, 0b00010000)
		bitSet16[4] = false
		XCTAssertEqual(bitSet16, 0b00000000)
		
		var bitSet32 = BitSet<UInt8>(0b00000000)
		bitSet32[5] = true
		XCTAssertEqual(bitSet32, 0b00100000)
		bitSet32[5] = false
		XCTAssertEqual(bitSet32, 0b00000000)
		
		var bitSet64 = BitSet<UInt8>(0b00000000)
		bitSet64[6] = true
		XCTAssertEqual(bitSet64, 0b01000000)
		bitSet64[6] = false
		XCTAssertEqual(bitSet64, 0b00000000)
		
		var bitSet128 = BitSet<UInt8>(0b00000000)
		bitSet128[7] = true
		XCTAssertEqual(bitSet128, 0b10000000)
		bitSet128[7] = false
		XCTAssertEqual(bitSet128, 0b00000000)
		
		var bitSet255 = BitSet<UInt8>(0b00000000)
		bitSet255[0] = true
		bitSet255[1] = true
		bitSet255[2] = true
		bitSet255[3] = true
		bitSet255[4] = true
		bitSet255[5] = true
		bitSet255[6] = true
		bitSet255[7] = true
		XCTAssertEqual(bitSet255, 0b11111111)
		bitSet255[0] = false
		bitSet255[1] = false
		bitSet255[2] = false
		bitSet255[3] = false
		bitSet255[4] = false
		bitSet255[5] = false
		bitSet255[6] = false
		bitSet255[7] = false
		XCTAssertEqual(bitSet255, 0b00000000)
	}
	
	func testContains() async throws {
		XCTAssertFalse(BitSet<UInt8>(0b00000001).contains(0b00000010))
		XCTAssertFalse(BitSet<UInt8>(0b00001111).contains(0b11110000))
		XCTAssertFalse(BitSet<UInt8>(0b10101010).contains(0b01010101))
		XCTAssertTrue(BitSet<UInt8>(0b00000001).contains(0b00000011))
		XCTAssertTrue(BitSet<UInt8>(0b11111111).contains(0b00000001))
		XCTAssertTrue(BitSet<UInt8>(0b11111111).contains(0b10000000))
	}
	
	func testUnion() async throws {
		XCTAssertEqual(BitSet<UInt8>(0b00000001).union(0b00000010), 0b00000011)
		XCTAssertEqual(BitSet<UInt8>(0b00000001).union(0b00000001), 0b00000001)
		XCTAssertEqual(BitSet<UInt8>(0b00001111).union(0b11110000), 0b11111111)
		XCTAssertEqual(BitSet<UInt8>(0b10101010).union(0b11111111), 0b11111111)
	}
	
	func testIntersection() async throws {
		XCTAssertEqual(BitSet<UInt8>(0b00000001).intersection(0b00000010), 0b00000000)
		XCTAssertEqual(BitSet<UInt8>(0b00000001).intersection(0b00000001), 0b00000001)
		XCTAssertEqual(BitSet<UInt8>(0b00011111).intersection(0b11111000), 0b00011000)
	}
	
	func testSymmetricDifference() async throws {
		XCTAssertEqual(BitSet<UInt8>(0b00000001).symmetricDifference(0b00000010), 0b00000011)
		XCTAssertEqual(BitSet<UInt8>(0b00000001).symmetricDifference(0b00000001), 0b00000000)
		XCTAssertEqual(BitSet<UInt8>(0b01010101).symmetricDifference(0b10101010), 0b11111111)
	}
	
	func testInsert() async throws {
		var bitSet0 = BitSet<UInt8>(0b00000000)
		let result0 = bitSet0.insert(0b00000001)
		XCTAssertTrue(result0.inserted)
		XCTAssertEqual(result0.memberAfterInsert, 0b00000001)
		
		var bitSet1 = BitSet<UInt8>(0b00000001)
		let result1 = bitSet1.insert(0b00000001)
		XCTAssertFalse(result1.inserted)
		XCTAssertEqual(result1.memberAfterInsert, 0b00000001)
		
		var bitSet128 = BitSet<UInt8>(0b10000000)
		let result128 = bitSet128.insert(0b00000001)
		XCTAssertTrue(result128.inserted)
		XCTAssertEqual(result128.memberAfterInsert, 0b00000001)
		
		var bitSet129 = BitSet<UInt8>(0b10000001)
		let result129 = bitSet129.insert(0b00000001)
		XCTAssertFalse(result129.inserted)
		XCTAssertEqual(result129.memberAfterInsert, 0b00000001)
	}
	
	func testRemove() async throws {
		var bitSet0 = BitSet<UInt8>(0b00000000)
		let result0 = bitSet0.remove(0b00000001)
		XCTAssertNil(result0)
		XCTAssertEqual(bitSet0, 0b00000000)
		
		var bitSet1 = BitSet<UInt8>(0b00000001)
		let result1 = bitSet1.remove(0b00000001)
		XCTAssertEqual(result1, 0b00000001)
		XCTAssertEqual(bitSet1, 0b00000000)
		
		var bitSet129 = BitSet<UInt8>(0b10000001)
		let result129 = bitSet129.remove(0b01000001)
		XCTAssertEqual(result129, 0b00000001)
		XCTAssertEqual(bitSet129, 0b10000000)
	}
	
	func testUpdate() async throws {
		var bitSet0 = BitSet<UInt8>(0b00000000)
		let bitSetResult0 = bitSet0.update(with: 0b00000001)
		XCTAssertNil(bitSetResult0)
		XCTAssertEqual(bitSet0.rawValue, 0b00000001)
		
		var bitSet129 = BitSet<UInt8>(0b10000001)
		let bitSetResult129 = bitSet129.update(with: 0b00000001)
		XCTAssertEqual(bitSetResult129, 0b00000001)
		XCTAssertEqual(bitSet129.rawValue, 0b10000001)
		
		var bitSet131 = BitSet<UInt8>(0b10000011)
		let bitSetResult131 = bitSet131.update(with: 0b00001001)
		XCTAssertEqual(bitSetResult131, 0b00000001)
		XCTAssertEqual(bitSet131.rawValue, 0b10001011)
	}
	
	func testFormUnion() async throws {
		var bitSet1 = BitSet<UInt8>(0b00000001)
		bitSet1.formUnion(0b00000010)
		XCTAssertEqual(bitSet1, 0b00000011)
		
		var bitSet2 = BitSet<UInt8>(0b00000010)
		bitSet2.formUnion(0b00000010)
		XCTAssertEqual(bitSet2, 0b00000010)
		
		var bitSet15 = BitSet<UInt8>(0b00001111)
		bitSet15.formUnion(0b11110000)
		XCTAssertEqual(bitSet15, 0b11111111)
		
		var bitSet256 = BitSet<UInt8>(0b11111111)
		bitSet256.formUnion(0b11111111)
		XCTAssertEqual(bitSet256, 0b11111111)
	}
	
	func testFormIntersection() async throws {
		var bitSet1 = BitSet<UInt8>(0b00000001)
		bitSet1.formIntersection(0b00000010)
		XCTAssertEqual(bitSet1, 0b00000000)
		
		var bitSet2 = BitSet<UInt8>(0b00000010)
		bitSet2.formIntersection(0b00000010)
		XCTAssertEqual(bitSet2, 0b00000010)
		
		var bitSet31 = BitSet<UInt8>(0b00011111)
		bitSet31.formIntersection(0b11111000)
		XCTAssertEqual(bitSet31, 0b00011000)
	}
	
	func testFormSymmetricDifference() async throws {
		var bitSet1 = BitSet<UInt8>(0b00000001)
		bitSet1.formSymmetricDifference(0b00000010)
		XCTAssertEqual(bitSet1, 0b00000011)
		
		var bitSet2 = BitSet<UInt8>(0b00000010)
		bitSet2.formSymmetricDifference(0b00000010)
		XCTAssertEqual(bitSet2, 0b00000000)
		
		var bitSet85 = BitSet<UInt8>(0b01010101)
		bitSet85.formSymmetricDifference(0b10101010)
		XCTAssertEqual(bitSet85, 0b11111111)
	}
}
