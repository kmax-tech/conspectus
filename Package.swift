// swift-tools-version:5.9
import PackageDescription

// The compiler checks which code may run on which thread (Swift 6's data-race
// checks) and reports a violation as a warning; the repo's bar is a
// warning-free build, so a violation fails CI. The language mode itself
// stays 5 until SwiftTerm is raised to its Swift 6 release.
let threadChecks: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "conspectus",
    platforms: [.macOS(.v13)],
    dependencies: [
        // 1.99.x is SwiftTerm's preview of 2.0 (its own release title), with
        // breaking API changes (`getTerminal()` is gone); the upper bound keeps
        // `swift package update` on the maintained 1.x line.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", "1.21.0"..<"1.99.0"),
        // Apple's Markdown parser → AST; the executable walks it into a themed
        // NSAttributedString (document-quality markdown render, no WebKit).
        .package(url: "https://github.com/apple/swift-markdown", from: "0.9.0"),
    ],
    targets: [
        // Pure, unit-testable helpers (start-dir resolution, palettes, icon
        // mapping, listing order) — no SwiftTerm dependency.
        .target(name: "ConspectusCore", swiftSettings: threadChecks),
        // ObjC-only shield: Swift cannot catch ObjC exceptions, and QuickLook's
        // QLScrollController throws one from its scroller teardown during
        // scroller-style switches (crashes the app mid wheel-scroll). This
        // target swizzles a @try/@catch around exactly that method.
        .target(name: "ConspectusShield", publicHeadersPath: "include"),
        .executableTarget(
            name: "conspectus",
            dependencies: [
                "SwiftTerm", "ConspectusCore", "ConspectusShield",
                .product(name: "Markdown", package: "swift-markdown"),
            ],
            swiftSettings: threadChecks
        ),
        .testTarget(
            name: "ConspectusCoreTests",
            dependencies: ["ConspectusCore"]
        ),
    ]
)
