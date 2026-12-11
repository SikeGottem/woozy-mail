// The to-do bar inside Woozy Mail: its bundle id, when Mail starts it, when a stand-alone Woozy Todo install means it stands down, and when a running copy is replaced after an update.
import Foundation

public enum TodoBar {
    /// The embedded helper's bundle id. Its preferences live in this domain, apart from any stand-alone install's.
    public static let bundleID = "com.woozy.todo-panel"
    /// The helper's executable name, the same in every build of Woozy Todo, embedded or stand-alone.
    #if os(Windows)
    public static let executableName = "WoozyTodo.exe"
    #else
    public static let executableName = "WoozyTodo"
    #endif
    /// The launch agent a stand-alone install (its own repo's install.sh) puts in ~/Library/LaunchAgents. Its label happens to equal
    /// `bundleID`, but a launchd label and a bundle id are separate names and never meet.
    public static let standaloneAgentLabel = "com.woozy.todo-panel"
    /// Mail's own setting for the View menu switch, in Mail's defaults.
    public static let enabledKey = "todoBarEnabled"
    /// Which helper Mail last started: "<pid>|<build>|<path>", in Mail's defaults.
    public static let launchRecordKey = "todoBarLaunched"

    /// The stand-alone agent's plist, if a stand-alone Woozy Todo is installed for this user.
    public static func standaloneAgentURL(homeDirectory: String = TodoPlatformPaths.homeDirectory()) -> URL {
        URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent("Library")
            .appendingPathComponent("LaunchAgents")
            .appendingPathComponent("\(standaloneAgentLabel).plist")
    }
}

/// One running app, as much as the rules need of it.
public struct RunningApp: Equatable, Sendable {
    public let pid: Int32
    public let bundleID: String?
    public let executableName: String?
    public let bundlePath: String?

    public init(pid: Int32, bundleID: String?, executableName: String?, bundlePath: String?) {
        self.pid = pid
        self.bundleID = bundleID
        self.executableName = executableName
        self.bundlePath = bundlePath
    }

    /// A Woozy Todo panel that isn't the embedded one: the stand-alone app, under whatever bundle id it was built with.
    public var isStandalonePanel: Bool {
        #if os(Windows)
        guard let name = executableName?.lowercased(), bundleID != TodoBar.bundleID else { return false }
        return name == "woozytodo.exe" || name == "woozytodo"
        #else
        return executableName == TodoBar.executableName && bundleID != TodoBar.bundleID
        #endif
    }
    public var isEmbeddedPanel: Bool { bundleID == TodoBar.bundleID }
}

/// True when a stand-alone Woozy Todo is running, or installed to start at login. Either way it owns the pill, the hot key and the
/// database, and the embedded copy keeps out of its way. Installed counts even while it isn't running: it quits with status 0, which its
/// agent doesn't restart, and the owner would expect it, not a second copy, at the next login.
public func standaloneTodoPresent(running: [RunningApp], agentInstalled: Bool) -> Bool {
    agentInstalled || running.contains(where: \.isStandalonePanel)
}

/// What Mail does about the to-do bar as it opens or the switch changes.
public enum TodoBarAction: Equatable, Sendable {
    /// Nothing to start: the demo, a snapshot, tests, or no helper in this build.
    case none
    /// Off: a running embedded copy is quit.
    case stop
    /// A stand-alone Woozy Todo owns the pill, so the embedded one doesn't start (and a running one is quit).
    case standDown
    case start
    /// An older copy is running: quit it, then start this one.
    case replace(pid: Int32)
    /// This build's copy is already running.
    case keep
}

/// Everything the decision depends on, gathered by the caller.
public struct TodoBarSituation: Equatable, Sendable {
    /// --demo, --snapshot, --liveshot, a windowless mode, or a test run.
    public var isDemoOrTest: Bool
    public var switchOn: Bool
    public var standalonePresent: Bool
    /// The helper is inside this build of the app (not so when run from the build folder).
    public var helperPresent: Bool
    /// The embedded copy that is running now, if any.
    public var running: RunningApp?
    /// What Mail recorded when it last started one.
    public var record: TodoBarLaunchRecord?
    /// The build and place of the helper in this bundle.
    public var current: TodoBarLaunchRecord.Identity

    public init(isDemoOrTest: Bool, switchOn: Bool, standalonePresent: Bool, helperPresent: Bool, running: RunningApp?,
                record: TodoBarLaunchRecord?, current: TodoBarLaunchRecord.Identity) {
        self.isDemoOrTest = isDemoOrTest
        self.switchOn = switchOn
        self.standalonePresent = standalonePresent
        self.helperPresent = helperPresent
        self.running = running
        self.record = record
        self.current = current
    }
}

/// Which helper Mail started last: its process, its build and where it came from.
public struct TodoBarLaunchRecord: Equatable, Sendable {
    public struct Identity: Equatable, Sendable {
        public var build: String
        public var path: String
        public init(build: String, path: String) {
            self.build = build
            self.path = path
        }
    }

    public var pid: Int32
    public var identity: Identity

    public init(pid: Int32, identity: Identity) {
        self.pid = pid
        self.identity = identity
    }

    public var stored: String { "\(pid)|\(identity.build)|\(identity.path)" }

    public init?(stored: String?) {
        guard let parts = stored?.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false), parts.count == 3,
              let pid = Int32(parts[0]) else { return nil }
        self.init(pid: pid, identity: Identity(build: String(parts[1]), path: String(parts[2])))
    }
}

/// The demo and tests never start it; off never; a stand-alone install never; otherwise it runs, and an older copy is replaced.
public func todoBarAction(_ situation: TodoBarSituation) -> TodoBarAction {
    guard !situation.isDemoOrTest, situation.helperPresent else { return .none }
    guard situation.switchOn else { return situation.running == nil ? .none : .stop }
    guard !situation.standalonePresent else { return .standDown }
    guard let running = situation.running else { return .start }
    return todoBarNeedsReplacing(running: running, record: situation.record, current: situation.current) ? .replace(pid: running.pid) : .keep
}

/// A running embedded copy is this build's only when Mail started that very process from this bundle at this build. After a Sparkle
/// update the bundle path is the same but the build differs; a copy from another place (an older download, a build folder) differs in
/// path; a process Mail has no record of can't vouch for its build. Any of these is quit and started again from here.
public func todoBarNeedsReplacing(running: RunningApp, record: TodoBarLaunchRecord?, current: TodoBarLaunchRecord.Identity) -> Bool {
    guard let record, record.pid == running.pid else { return true }
    if record.identity != current { return true }
    if let path = running.bundlePath, !samePlace(path, current.path) { return true }
    return false
}

private func samePlace(_ a: String, _ b: String) -> Bool {
    TodoPlatformPaths.samePath(a, b)
}
