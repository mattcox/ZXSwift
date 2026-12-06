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
			path: "../EmulatorKit"
		),
		.package(
			url: "https://github.com/apple/swift-argument-parser",
			from: Version(1, 4, 0)
		),
		.package(
			path: "../Z80"
		),
		
	],
	targets: [
		.target(
			name: "ZXSwift",
			dependencies: [
				"EmulatorKit",
				"Z80"
			],
			resources: [
				.process("ROMs")
			]
		),
		.executableTarget(
			name: "ZXDisassemble",
			dependencies: [
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				"ZXSwift"
			]
		),
		.executableTarget(
			name: "ZXRun",
			dependencies: [
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				"ZXSwift",
				"Z80"
			]
		),
		// Scripted, deterministic workloads shared by the benchmark and the
		// golden regression tests. Not shipped in the apps.
		.target(
			name: "ZXScenarios",
			dependencies: [
				"EmulatorKit",
				"ZXSwift",
				"Z80"
			]
		),
		.executableTarget(
			name: "ZXBench",
			dependencies: [
				"ZXScenarios"
			]
		),
		.testTarget(
			name: "ZXSwiftTests",
			dependencies: [
				"ZXSwift",
				"ZXScenarios"
			]
		),
    ]
)
