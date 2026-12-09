//
//  ZXKey.swift
//  ZXCore
//
//  Created by Matt Cox on 07/12/2026.
//  Copyright © 2026 Matt Cox. All rights reserved.
//

/// A key on the Spectrum's 40-key keyboard, listed in matrix order: five keys
/// to each half-row, eight half-rows.
///
public enum ZXKey: CaseIterable, Hashable, Sendable {
/// CAPS SHIFT.
///
	case capsShift

/// The Z key.
///
	case z

/// The X key.
///
	case x

/// The C key.
///
	case c

/// The V key.
///
	case v

/// The A key.
///
	case a

/// The S key.
///
	case s

/// The D key.
///
	case d

/// The F key.
///
	case f

/// The G key.
///
	case g

/// The Q key.
///
	case q

/// The W key.
///
	case w

/// The E key.
///
	case e

/// The R key.
///
	case r

/// The T key.
///
	case t

/// The 1 key.
///
	case num1

/// The 2 key.
///
	case num2

/// The 3 key.
///
	case num3

/// The 4 key.
///
	case num4

/// The 5 key.
///
	case num5

/// The 0 key.
///
	case num0

/// The 9 key.
///
	case num9

/// The 8 key.
///
	case num8

/// The 7 key.
///
	case num7

/// The 6 key.
///
	case num6

/// The P key.
///
	case p

/// The O key.
///
	case o

/// The I key.
///
	case i

/// The U key.
///
	case u

/// The Y key.
///
	case y

/// ENTER.
///
	case enter

/// The L key.
///
	case l

/// The K key.
///
	case k

/// The J key.
///
	case j

/// The H key.
///
	case h

/// SPACE, which is BREAK with CAPS SHIFT.
///
	case space

/// SYMBOL SHIFT.
///
	case symbolShift

/// The M key.
///
	case m

/// The N key.
///
	case n

/// The B key.
///
	case b

/// Where the key sits in the keyboard matrix: its half-row, selected by
/// a clear bit in the high byte of the port address, and its bit in the
/// byte read back.
///
	public var matrixAddress: (row: Int, bit: UInt8) {
		switch self {
			case .capsShift: return (0, 0)
			case .z: return (0, 1)
			case .x: return (0, 2)
			case .c: return (0, 3)
			case .v: return (0, 4)

			case .a: return (1, 0)
			case .s: return (1, 1)
			case .d: return (1, 2)
			case .f: return (1, 3)
			case .g: return (1, 4)

			case .q: return (2, 0)
			case .w: return (2, 1)
			case .e: return (2, 2)
			case .r: return (2, 3)
			case .t: return (2, 4)

			case .num1: return (3, 0)
			case .num2: return (3, 1)
			case .num3: return (3, 2)
			case .num4: return (3, 3)
			case .num5: return (3, 4)

			case .num0: return (4, 0)
			case .num9: return (4, 1)
			case .num8: return (4, 2)
			case .num7: return (4, 3)
			case .num6: return (4, 4)

			case .p: return (5, 0)
			case .o: return (5, 1)
			case .i: return (5, 2)
			case .u: return (5, 3)
			case .y: return (5, 4)

			case .enter: return (6, 0)
			case .l: return (6, 1)
			case .k: return (6, 2)
			case .j: return (6, 3)
			case .h: return (6, 4)

			case .space: return (7, 0)
			case .symbolShift: return (7, 1)
			case .m: return (7, 2)
			case .n: return (7, 3)
			case .b: return (7, 4)
		}
	}
}

#if !hasFeature(Embedded)
// Codable isn't available in Embedded Swift; desktop builds save it in snapshots.
//
extension ZXKey: Codable {
}
#endif
