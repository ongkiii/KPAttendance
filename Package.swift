// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KPAttendance",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "KPAttendanceCore",
            targets: ["KPAttendanceCore"]
        ),
        .executable(
            name: "KPAttendanceApp",
            targets: ["KPAttendanceApp"]
        )
    ],
    targets: [
        .target(
            name: "KPAttendanceCore",
            path: "Sources/KPAttendanceCore"
        ),
        .executableTarget(
            name: "KPAttendanceApp",
            dependencies: ["KPAttendanceCore"],
            path: "Sources/KPAttendanceApp"
        ),
        .testTarget(
            name: "KPAttendanceCoreTests",
            dependencies: ["KPAttendanceCore"],
            path: "Tests/KPAttendanceCoreTests"
        )
    ]
)
