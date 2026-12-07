//
//  ZXKey.swift
//  ZXCore
//
//  Copyright © 2024–2026 Matt Cox. All rights reserved.
//

/// A key on the Spectrum's 40-key keyboard, listed in matrix order: five keys
/// to each half-row, eight half-rows.
public enum ZXKey: CaseIterable, Hashable, Sendable {
	case capsShift
	case z
	case x
	case c
	case v

	case a
	case s
	case d
	case f
	case g

	case q
	case w
	case e
	case r
	case t

	case num1
	case num2
	case num3
	case num4
	case num5

	case num0
	case num9
	case num8
	case num7
	case num6

	case p
	case o
	case i
	case u
	case y

	case enter
	case l
	case k
	case j
	case h

	case space
	case symbolShift
	case m
	case n
	case b

	/// Where the key sits in the keyboard matrix: its half-row, selected by
	/// a clear bit in the high byte of the port address, and its bit in the
	/// byte read back.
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
extension ZXKey: Codable {
}
#endif
