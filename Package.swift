// Defines Woozy Mail: shared core types, the Gmail, Outlook and IMAP providers, the Claude and on-device engines, the calendar bridge, the event page reader, the Woozy Todo bridge, the mail service, and the SwiftUI app (which updates itself with Sparkle).
// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "WoozyMail",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "WoozyMail", targets: ["WoozyMail"]),
    ],
    dependencies: [
        // Automatic updates. Pinned exactly: a new Sparkle is taken on purpose, not by a resolve.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "WoozyMailCore"),
        .target(name: "WoozyMailGmail", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailOutlook", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailIMAP", dependencies: ["WoozyMailCore", "WoozyMailGmail"]),
        .target(name: "WoozyMailClaude", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailLocal", dependencies: ["WoozyMailCore", "WoozyMailClaude"]),
        .target(name: "WoozyMailCalendar", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailEvents", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailTodo", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailService", dependencies: ["WoozyMailCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(
            name: "WoozyMail",
            dependencies: ["WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailIMAP", "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar",
                           "WoozyMailEvents", "WoozyMailTodo", "WoozyMailService",
                           .product(name: "Sparkle", package: "Sparkle")]
        ),
        .testTarget(name: "WoozyMailCoreTests", dependencies: ["WoozyMailCore"]),
        .testTarget(name: "WoozyMailGmailTests", dependencies: ["WoozyMailGmail"]),
        .testTarget(name: "WoozyMailOutlookTests", dependencies: ["WoozyMailOutlook"]),
        .testTarget(name: "WoozyMailIMAPTests", dependencies: ["WoozyMailIMAP"]),
        .testTarget(name: "WoozyMailClaudeTests", dependencies: ["WoozyMailClaude"]),
        .testTarget(name: "WoozyMailLocalTests", dependencies: ["WoozyMailLocal", "WoozyMailClaude", "WoozyMailCore"]),
        .testTarget(name: "WoozyMailCalendarTests", dependencies: ["WoozyMailCalendar"]),
        .testTarget(name: "WoozyMailEventsTests", dependencies: ["WoozyMailEvents"]),
        .testTarget(name: "WoozyMailTodoTests", dependencies: ["WoozyMailTodo"]),
        .testTarget(name: "WoozyMailServiceTests", dependencies: ["WoozyMailService"]),
        .testTarget(name: "WoozyMailAppTests", dependencies: ["WoozyMail"]),
    ],
    swiftLanguageModes: [.v5]
)
