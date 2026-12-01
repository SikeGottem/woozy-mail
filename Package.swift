// Defines Woozy Mail: shared core types, the Gmail and Outlook providers, the Claude and on-device engines, the calendar bridge, the event page reader, the Woozy Todo bridge, the mail service, and the SwiftUI app.
// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "WoozyMail",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "WoozyMail", targets: ["WoozyMail"]),
    ],
    targets: [
        .target(name: "WoozyMailCore"),
        .target(name: "WoozyMailGmail", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailOutlook", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailClaude", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailLocal", dependencies: ["WoozyMailCore", "WoozyMailClaude"]),
        .target(name: "WoozyMailCalendar", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailEvents", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailTodo", dependencies: ["WoozyMailCore"]),
        .target(name: "WoozyMailService", dependencies: ["WoozyMailCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(
            name: "WoozyMail",
            dependencies: ["WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar",
                           "WoozyMailEvents", "WoozyMailTodo", "WoozyMailService"]
        ),
        .testTarget(name: "WoozyMailCoreTests", dependencies: ["WoozyMailCore"]),
        .testTarget(name: "WoozyMailGmailTests", dependencies: ["WoozyMailGmail"]),
        .testTarget(name: "WoozyMailOutlookTests", dependencies: ["WoozyMailOutlook"]),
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
