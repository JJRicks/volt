// swift-tools-version:5.9
// Volt for iPhone, phase 0 (ios/README.md): the scooter core, its Bluetooth transport and the Mac probe tool.
import PackageDescription
import Foundation

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "Volt",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "VoltKit", targets: ["VoltKit"]),
        .library(name: "VoltBLE", targets: ["VoltBLE"]),
        .executable(name: "volt-probe", targets: ["volt-probe"]),
        .executable(name: "volt-digest", targets: ["volt-digest"]),
    ],
    targets: [
        // Pure Swift, no Bluetooth: frames, the owner check's crypto, readings, the session state machine.
        .target(name: "VoltKit", path: "VoltKit/Sources/VoltKit",
                // The text catalog (Text/TextCatalog.swift), generated from Android's strings and read as is.
                resources: [.copy("Text/Volt.xcstrings.json")]),
        // The CoreBluetooth transport behind VoltKit's ScooterLink (iPhone and Mac).
        .target(name: "VoltBLE", dependencies: ["VoltKit"], path: "VoltKit/Sources/VoltBLE"),
        .testTarget(name: "VoltKitTests", dependencies: ["VoltKit"], path: "VoltKit/Tests/VoltKitTests"),

        // volt-probe: a read-only Mac command-line session for hardware checks (ios/README.md, "volt-probe").
        .target(name: "ProbeCore", dependencies: ["VoltKit"], path: "Tools/volt-probe/Sources/ProbeCore"),
        .executableTarget(
            name: "volt-probe",
            dependencies: ["ProbeCore", "VoltKit", "VoltBLE"],
            path: "Tools/volt-probe/Sources/volt-probe",
            // macOS asks for Bluetooth permission by the usage text embedded in the binary.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", here + "/Tools/volt-probe/Info.plist"])]),
        // volt-digest: the replay kit's Swift side (tools/ios/replay-compare.sh); reads files, no Bluetooth.
        .executableTarget(name: "volt-digest", dependencies: ["VoltKit"], path: "Tools/volt-digest/Sources/volt-digest"),
        .testTarget(name: "ProbeCoreTests", dependencies: ["ProbeCore", "VoltKit"], path: "Tools/volt-probe/Tests/ProbeCoreTests"),
    ]
)
