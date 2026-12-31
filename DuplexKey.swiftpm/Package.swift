// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "DuplexKey",
    platforms: [.iOS("16.0")],
    products: [
        .iOSApplication(
            name: "DuplexKey",
            targets: ["AppModule"],
            bundleIdentifier: "com.hugelton.DuplexKeyLab",
            displayVersion: "0.1",
            bundleVersion: "1",
            accentColor: .presetColor(.blue),
            supportedDeviceFamilies: [.pad, .phone],
            supportedInterfaceOrientations: [
                .portrait, .landscapeRight, .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ]
        )
    ],
    targets: [
        .executableTarget(name: "AppModule", path: ".", resources: [.copy("Lab")])
    ]
)
