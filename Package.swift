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
		)
	],
	dependencies: [
		.package(
			url: "https://github.com/mattcox/EmulatorKit",
			branch: "main"
		),
		.package(
			url: "https://github.com/apple/swift-argument-parser",
			from: Version(1, 4, 0)
		),
		.package(
			url: "https://github.com/mattcox/Z80",
			branch: "main"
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
		.testTarget(
			name: "ZXSwiftTests",
			dependencies: [
				"ZXSwift"
			]
		),
    ]
)
