// swift-tools-version: 5.10

import PackageDescription

let package = Package(
	name: "ZXSwift",
	platforms: [
		.macOS(.v14),
		.iOS(.v17),
		.tvOS(.v17),
		.macCatalyst(.v17),
		.visionOS(.v1)
	],
	products: [
		.library(
			name: "ZXSwift",
			targets: [
				"ZXSwift"
			]
		),
		.executable(
			name: "ZXDisassemble",
			targets: [
				"ZXDisassemble"
			]
		),
		.executable(
			name: "ZXRun",
			targets: [
				"ZXRun"
			]
		),
		.executable(
			name: "ZXBench",
			targets: [
				"ZXBench"
			]
		)
	],
	dependencies: [
		.package(
			path: "../AY38910"
		),
		.package(
			path: "../EmulatorKit"
		),
		.package(
			url: "https://github.com/apple/swift-argument-parser",
			from: Version(1, 4, 0)
		),
		.package(
			path: "../UPD765"
		),
		.package(
			path: "../Z80"
		)
	],
	targets: [
		// The Spectrum itself, kept free of Foundation so it builds in
		// Embedded Swift, for microcontrollers. Grows as parts become clean.
		.target(
			name: "ZXCore",
			dependencies: [
				"AY38910",
				"EmulatorKit",
				"UPD765",
				.product(name: "Z80Core", package: "Z80")
			]
		),
		.target(
			name: "ZXSwift",
			dependencies: [
				"AY38910",
				"ZXCore",
				"EmulatorKit",
				"UPD765",
				.product(name: "Z80Core", package: "Z80")
			],
			resources: [
				.process("ROMs")
			]
		),
		.executableTarget(
			name: "ZXDisassemble",
			dependencies: [
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				.product(name: "Z80Disassembly", package: "Z80")
			]
		),
		.executableTarget(
			name: "ZXRun",
			dependencies: [
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				"ZXSwift"
			]
		),
		// Scripted, deterministic workloads shared by the benchmark and the
		// golden regression tests. Not shipped in the apps.
		.target(
			name: "ZXScenarios",
			dependencies: [
				"EmulatorKit",
				.product(name: "EmulatorTesting", package: "EmulatorKit"),
				"ZXSwift",
				.product(name: "Z80Core", package: "Z80")
			]
		),
		.executableTarget(
			name: "ZXBench",
			dependencies: [
				.product(name: "EmulatorTesting", package: "EmulatorKit"),
				"ZXScenarios"
			]
		),
		.testTarget(
			name: "ZXSwiftTests",
			dependencies: [
				.product(name: "EmulatorTesting", package: "EmulatorKit"),
				"ZXSwift",
				"ZXScenarios",
				.product(name: "Z80Core", package: "Z80")
			]
		),
		.testTarget(
			name: "ZXCoreTests",
			dependencies: [
				"ZXCore",
				.product(name: "Z80Core", package: "Z80")
			]
		),
    ]
)
