// Defines Woozy Mail (on Windows, only the mail core, Gmail, calendar and cache, with a check program): shared core types, the Gmail and Outlook providers, the Claude and on-device engines, the calendar bridge, the event page reader, the Woozy Todo bridge, the mail service, and the SwiftUI app (which updates itself with Sparkle).
// swift-tools-version: 6.2

import PackageDescription

// On a Mac: the whole app. On Windows: the parts with no Mac-only code (the core, Gmail, the calendar through gog, and the cache),
// their tests, and a small check program. The interface, the on-device model, Claude, Outlook, Woozy Todo and event pages stay Mac-only for now.
#if os(macOS)
let macOnly = true
#else
let macOnly = false
#endif

// The cache uses the system's SQLite on a Mac. Windows has none, so it uses the copy Swift's own tools are built with.
let sqliteDependencies: [Package.Dependency] = macOnly ? [] : [.package(url: "https://github.com/swiftlang/swift-toolchain-sqlite", exact: "1.0.13")]
let serviceTarget: Target = macOnly
    ? .target(name: "WoozyMailService", dependencies: ["WoozyMailCore"], linkerSettings: [.linkedLibrary("sqlite3")])
    : .target(name: "WoozyMailService", dependencies: ["WoozyMailCore", .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite")])

let sharedTargets: [Target] = [
    .target(name: "WoozyMailCore"),
    .target(name: "WoozyMailGmail", dependencies: ["WoozyMailCore"]),
    .target(name: "WoozyMailCalendar", dependencies: ["WoozyMailCore"]),
    serviceTarget,
    // Runs the Gmail provider against a stand-in gog and writes and reads the cache, so a machine with no Mac on it can show the core works.
    .executableTarget(name: "WoozyMailCheck", dependencies: ["WoozyMailCore", "WoozyMailGmail", "WoozyMailService"]),
    .testTarget(name: "WoozyMailCoreTests", dependencies: ["WoozyMailCore"]),
    .testTarget(name: "WoozyMailGmailTests", dependencies: ["WoozyMailGmail"]),
    .testTarget(name: "WoozyMailCalendarTests", dependencies: ["WoozyMailCalendar"]),
    .testTarget(name: "WoozyMailServiceTests", dependencies: ["WoozyMailService"]),
]

let macTargets: [Target] = [
    .target(name: "WoozyMailOutlook", dependencies: ["WoozyMailCore"]),
    .target(name: "WoozyMailClaude", dependencies: ["WoozyMailCore"]),
    .target(name: "WoozyMailLocal", dependencies: ["WoozyMailCore", "WoozyMailClaude"]),
    .target(name: "WoozyMailEvents", dependencies: ["WoozyMailCore"]),
    .target(name: "WoozyMailTodo", dependencies: ["WoozyMailCore"]),
    .executableTarget(
        name: "WoozyMail",
        dependencies: ["WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar",
                       "WoozyMailEvents", "WoozyMailTodo", "WoozyMailService",
                       .product(name: "Sparkle", package: "Sparkle")]
    ),
    .testTarget(name: "WoozyMailOutlookTests", dependencies: ["WoozyMailOutlook"]),
    .testTarget(name: "WoozyMailClaudeTests", dependencies: ["WoozyMailClaude"]),
    .testTarget(name: "WoozyMailLocalTests", dependencies: ["WoozyMailLocal", "WoozyMailClaude", "WoozyMailCore"]),
    .testTarget(name: "WoozyMailEventsTests", dependencies: ["WoozyMailEvents"]),
    .testTarget(name: "WoozyMailTodoTests", dependencies: ["WoozyMailTodo"]),
    .testTarget(name: "WoozyMailAppTests", dependencies: ["WoozyMail"]),
]

let package = Package(
    name: "WoozyMail",
    platforms: [.macOS(.v26)],
    products: macOnly ? [.executable(name: "WoozyMail", targets: ["WoozyMail"])] : [.executable(name: "WoozyMailCheck", targets: ["WoozyMailCheck"])],
    dependencies: macOnly
        // Automatic updates. Pinned exactly: a new Sparkle is taken on purpose, not by a resolve.
        ? [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")]
        : sqliteDependencies,
    targets: sharedTargets + (macOnly ? macTargets : []),
    swiftLanguageModes: [.v5]
)
