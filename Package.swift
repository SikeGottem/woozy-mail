// Defines Woozy Mail: shared core types, the Gmail, Outlook and IMAP providers, the Claude and on-device engines, the calendar bridge, the event page reader, the Woozy Todo bridge, the mail service, the SwiftUI app (which updates itself with Sparkle), and the to-do bar (Woozy Todo's floating panel, shipped inside the app as a helper).
// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "WoozyMail",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "WoozyMail", targets: ["WoozyMail"]),
        // The to-do bar: built separately and placed inside the Mail bundle by Scripts/package-app.sh.
        .executable(name: "WoozyTodo", targets: ["WoozyTodo"]),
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
        .target(name: "WoozyMailCalendar", dependencies: ["WoozyMailCore", "WoozyMailGmail"]),
        .target(name: "WoozyMailEvents", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailTodo", dependencies: ["WoozyMailCore", "WoozyTodoCore"]),
        .target(name: "WoozyMailService", dependencies: ["WoozyMailCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(
            name: "WoozyMail",
            dependencies: ["WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailIMAP", "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar",
                           "WoozyMailEvents", "WoozyMailTodo", "WoozyMailService", "WoozyTodoCore",
                           .product(name: "Sparkle", package: "Sparkle")]
        ),
        // The to-do bar's SQLite-backed core, and the floating panel app itself (Carbon for the Option-Space hot key).
        .target(name: "WoozyTodoCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "WoozyTodo", dependencies: ["WoozyTodoCore"], linkerSettings: [.linkedFramework("Carbon")]),
        .testTarget(name: "WoozyMailCoreTests", dependencies: ["WoozyMailCore"]),
        .testTarget(name: "WoozyMailGmailTests", dependencies: ["WoozyMailGmail"]),
        .testTarget(name: "WoozyMailOutlookTests", dependencies: ["WoozyMailOutlook"]),
        .testTarget(name: "WoozyMailIMAPTests", dependencies: ["WoozyMailIMAP"]),
        .testTarget(name: "WoozyMailClaudeTests", dependencies: ["WoozyMailClaude"]),
        .testTarget(name: "WoozyMailLocalTests", dependencies: ["WoozyMailLocal", "WoozyMailClaude", "WoozyMailCore"]),
        .testTarget(name: "WoozyMailCalendarTests", dependencies: ["WoozyMailCalendar", "WoozyMailGmail"]),
        .testTarget(name: "WoozyMailEventsTests", dependencies: ["WoozyMailEvents"]),
        .testTarget(name: "WoozyMailTodoTests", dependencies: ["WoozyMailTodo", "WoozyMailCore", "WoozyTodoCore"]),
        .testTarget(name: "WoozyMailServiceTests", dependencies: ["WoozyMailService"]),
        .testTarget(name: "WoozyMailAppTests", dependencies: ["WoozyMail"]),
        .testTarget(name: "WoozyTodoCoreTests", dependencies: ["WoozyTodoCore"]),
        .testTarget(name: "WoozyTodoAppTests", dependencies: ["WoozyTodo", "WoozyTodoCore"]),
    ],
    swiftLanguageModes: [.v5]
)
