// swift-tools-version: 6.0
// Desktop Friends: builds with the Command Line Tools only (no Xcode). See CLAUDE.md.
import PackageDescription

let package = Package(
    name: "DesktopFriends",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "DesktopFriends",
            path: "Sources/DesktopFriends"
        ),
        .testTarget(
            name: "DesktopFriendsTests",
            dependencies: ["DesktopFriends"],
            path: "Tests/DesktopFriendsTests"
        ),
    ]
)
