// Defines Woozy Mail: shared core types, the Gmail, Outlook and IMAP providers, the Claude and local engines, the calendar bridge, the event page reader, the Woozy Todo bridge, the mail service, the cross-platform JSON-RPC bridge and verification binary, and (on macOS) the SwiftUI app and floating to-do bar.
// swift-tools-version: 6.2

import PackageDescription

#if os(macOS)
let packageDependencies: [Package.Dependency] = [
    // Automatic updates. Pinned exactly: a new Sparkle is taken on purpose, not by a resolve.
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
]

let packageProducts: [Product] = [
    .executable(name: "WoozyMail", targets: ["WoozyMail"]),
    // The to-do bar: built separately and placed inside the Mail bundle by Scripts/package-app.sh.
    .executable(name: "WoozyTodo", targets: ["WoozyTodo"]),
    .executable(name: "WoozyMailBridge", targets: ["WoozyMailBridge"]),
    .executable(name: "WoozyMailCheck", targets: ["WoozyMailCheck"]),
]

let sqliteTargetDependencies: [Target.Dependency] = []
let sqliteLinkerSettings: [LinkerSetting] = [.linkedLibrary("sqlite3")]
#else
let packageDependencies: [Package.Dependency] = []

let packageProducts: [Product] = [
    .executable(name: "WoozyMailBridge", targets: ["WoozyMailBridge"]),
    .executable(name: "WoozyMailCheck", targets: ["WoozyMailCheck"]),
]

let sqliteTargetDependencies: [Target.Dependency] = ["CSQLite"]
let sqliteLinkerSettings: [LinkerSetting] = []
#endif

var packageTargets: [Target] = [
    // Thin C umbrella exposing Windows SSPI/SChannel, CryptoAPI, WinCred, SDDL, and WinSock2 headers on Windows (empty anchor on macOS/Linux).
    .target(
        name: "CWinSecurity",
        path: "Sources/CWinSecurity",
        publicHeadersPath: "include",
        cSettings: [
            .define("SECURITY_WIN32", to: "1", .when(platforms: [.windows])),
            .define("_WIN32_WINNT", to: "0x0A00", .when(platforms: [.windows])),
            .define("NTDDI_VERSION", to: "0x0A00000C", .when(platforms: [.windows])),
            .define("SCHANNEL_USE_BLACKLISTS", to: "1", .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Secur32", .when(platforms: [.windows])),
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
            .linkedLibrary("Crypt32", .when(platforms: [.windows])),
        ]
    ),
    // Shared zero-dependency geometry shims so WoozyMailCore and WoozyTodoCore share one CG* identity when CoreGraphics is unavailable.
    .target(name: "WoozyGeometry"),
    .target(name: "WoozyMailCore", dependencies: ["WoozyGeometry"]),
    .target(
        name: "WoozyMailGmail",
        dependencies: [
            "WoozyMailCore",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
            .linkedLibrary("Crypt32", .when(platforms: [.windows])),
        ]
    ),
    .target(
        name: "WoozyMailOutlook",
        dependencies: [
            "WoozyMailCore",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
        ]
    ),
    .target(
        name: "WoozyMailIMAP",
        dependencies: [
            "WoozyMailCore",
            "WoozyMailGmail",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
            .linkedLibrary("Secur32", .when(platforms: [.windows])),
            .linkedLibrary("Crypt32", .when(platforms: [.windows])),
        ]
    ),
    .target(name: "WoozyMailClaude", dependencies: ["WoozyMailCore"]),
    .target(
        name: "WoozyMailLocal",
        dependencies: [
            "WoozyMailCore",
            "WoozyMailClaude",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
            .linkedLibrary("Crypt32", .when(platforms: [.windows])),
        ]
    ),
    .target(
        name: "WoozyMailCalendar",
        dependencies: [
            "WoozyMailCore",
            "WoozyMailGmail",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
            .linkedLibrary("Crypt32", .when(platforms: [.windows])),
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
            .linkedLibrary("Secur32", .when(platforms: [.windows])),
        ]
    ),
    .target(
        name: "WoozyMailEvents",
        dependencies: ["WoozyMailCore"],
        linkerSettings: [
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
        ]
    ),
    .target(name: "WoozyMailTodo", dependencies: ["WoozyMailCore", "WoozyTodoCore"]),
    .target(
        name: "WoozyMailService",
        dependencies: ["WoozyMailCore"] + sqliteTargetDependencies,
        linkerSettings: sqliteLinkerSettings
    ),
    // The to-do bar's SQLite-backed core.
    .target(
        name: "WoozyTodoCore",
        dependencies: ["WoozyGeometry"] + sqliteTargetDependencies,
        linkerSettings: sqliteLinkerSettings
    ),
    // Cross-platform headless JSON-RPC 2.0 backend daemon for the Windows desktop shell (and macOS testing).
    .executableTarget(
        name: "WoozyMailBridge",
        dependencies: [
            "WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailIMAP",
            "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar", "WoozyMailEvents",
            "WoozyMailTodo", "WoozyMailService", "WoozyTodoCore",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Advapi32", .when(platforms: [.windows])),
            .linkedLibrary("Crypt32", .when(platforms: [.windows])),
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
            .linkedLibrary("Secur32", .when(platforms: [.windows])),
        ]
    ),
    // Cross-platform end-to-end verification binary exercising Core, Service, TodoCore, IMAP, and Bridge.
    .executableTarget(
        name: "WoozyMailCheck",
        dependencies: [
            "WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailIMAP",
            "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar", "WoozyMailEvents",
            "WoozyMailTodo", "WoozyMailService", "WoozyTodoCore",
        ]
    ),
    // All 12 cross-platform backend test targets.
    .testTarget(name: "WoozyMailCoreTests", dependencies: ["WoozyMailCore"]),
    .testTarget(
        name: "WoozyMailGmailTests",
        dependencies: [
            "WoozyMailGmail",
            "WoozyMailCore",
            .target(name: "CWinSecurity", condition: .when(platforms: [.windows])),
        ],
        linkerSettings: [
            .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
        ]
    ),
    .testTarget(name: "WoozyMailOutlookTests", dependencies: ["WoozyMailOutlook"]),
    .testTarget(name: "WoozyMailIMAPTests", dependencies: ["WoozyMailIMAP"]),
    .testTarget(name: "WoozyMailClaudeTests", dependencies: ["WoozyMailClaude"]),
    .testTarget(name: "WoozyMailLocalTests", dependencies: ["WoozyMailLocal", "WoozyMailClaude", "WoozyMailCore"]),
    .testTarget(name: "WoozyMailCalendarTests", dependencies: ["WoozyMailCalendar", "WoozyMailGmail"]),
    .testTarget(name: "WoozyMailEventsTests", dependencies: ["WoozyMailEvents"]),
    .testTarget(name: "WoozyMailTodoTests", dependencies: ["WoozyMailTodo", "WoozyMailCore", "WoozyTodoCore"]),
    .testTarget(name: "WoozyMailServiceTests", dependencies: ["WoozyMailService"]),
    .testTarget(name: "WoozyTodoCoreTests", dependencies: ["WoozyTodoCore"] + sqliteTargetDependencies),
    .testTarget(name: "WoozyMailBridgeTests", dependencies: ["WoozyMailBridge", "WoozyMailCore", "WoozyMailCalendar", "WoozyTodoCore"]),
]

#if !os(macOS)
packageTargets += [
    // Bundled SQLite3 amalgamation compiled with FTS5 for Windows and Linux (macOS links system libsqlite3).
    .target(
        name: "CSQLite",
        path: "Sources/CSQLite",
        publicHeadersPath: "include",
        cSettings: [
            .define("SQLITE_ENABLE_FTS5"),
            .define("SQLITE_THREADSAFE", to: "1"),
            .define("SQLITE_DQS", to: "0"),
            .define("SQLITE_DEFAULT_MEMSTATUS", to: "0"),
            .define("SQLITE_USE_URI", to: "1"),
        ],
        linkerSettings: [
            .linkedLibrary("swiftCore", .when(platforms: [.windows, .wasi])),
            .linkedLibrary("dl", .when(platforms: [.linux])),
            .linkedLibrary("m", .when(platforms: [.linux])),
            .linkedLibrary("pthread", .when(platforms: [.linux])),
        ]
    ),
]
#endif

#if os(macOS)
packageTargets += [
    .executableTarget(
        name: "WoozyMail",
        dependencies: [
            "WoozyMailCore", "WoozyMailGmail", "WoozyMailOutlook", "WoozyMailIMAP",
            "WoozyMailClaude", "WoozyMailLocal", "WoozyMailCalendar", "WoozyMailEvents",
            "WoozyMailTodo", "WoozyMailService", "WoozyTodoCore",
            .product(name: "Sparkle", package: "Sparkle"),
        ]
    ),
    // The floating panel app itself (Carbon for the Option-Space hot key).
    .executableTarget(name: "WoozyTodo", dependencies: ["WoozyTodoCore"], linkerSettings: [.linkedFramework("Carbon")]),
    .testTarget(name: "WoozyMailAppTests", dependencies: ["WoozyMail"]),
    .testTarget(name: "WoozyTodoAppTests", dependencies: ["WoozyTodo", "WoozyTodoCore"]),
]
#endif

let package = Package(
    name: "WoozyMail",
    platforms: [.macOS(.v26)],
    products: packageProducts,
    dependencies: packageDependencies,
    targets: packageTargets,
    swiftLanguageModes: [.v5]
)
