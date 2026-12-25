// Entry point: --snapshot <directory> renders the key screens to PNG, --liveshot <directory> captures the same screens from real windows, --feel <file> measures how smoothly the window draws on a large made-up inbox, --smoke runs the read-only account check, --compare-local compares the on-device model with Claude on cached mail, --outlook-signin signs in to Outlook; otherwise starts the SwiftUI app (--demo for sample mail).
import AppKit
import WoozyMailCore

// A write to a child that has already exited must fail with EPIPE, never kill the app. ProcessRunner also sets this per pipe.
signal(SIGPIPE, SIG_IGN)

let arguments = CommandLine.arguments

/// Runs a windowless mode on the main actor and exits with its status. The main thread keeps its run loop going meanwhile.
func runAndExit(_ work: @escaping @MainActor () async -> Int32) -> Never {
    Task { @MainActor in
        let status = await work()
        fflush(stdout)
        exit(status)
    }
    RunLoop.main.run()
    exit(0)
}

if let index = arguments.firstIndex(of: "--snapshot") {
    guard arguments.indices.contains(index + 1) else {
        FileHandle.standardError.write(Data("usage: WoozyMail --snapshot <directory>\n".utf8))
        exit(2)
    }
    let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    _ = NSApplication.shared
    // The real main thread has to keep running: dispatchMain() would park it and SwiftUI's renderer waits on it forever.
    runAndExit { await runSnapshots(to: directory) }
} else if let index = arguments.firstIndex(of: "--liveshot") {
    guard arguments.indices.contains(index + 1) else {
        FileHandle.standardError.write(Data("usage: WoozyMail --liveshot <directory>\n".utf8))
        exit(2)
    }
    let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    _ = NSApplication.shared
    runAndExit { await runLiveShots(to: directory) }
} else if let index = arguments.firstIndex(of: "--feel") {
    guard arguments.indices.contains(index + 1) else {
        FileHandle.standardError.write(Data("usage: WoozyMail --feel <file.json>\n".utf8))
        exit(2)
    }
    let file = URL(fileURLWithPath: arguments[index + 1])
    _ = NSApplication.shared
    runAndExit { await runFeelCheck(to: file) }
} else if arguments.contains("--smoke") {
    runAndExit { await CommandModes.smoke() }
} else if arguments.contains("--calendar-check") {
    runAndExit { await CommandModes.calendarCheck() }
} else if arguments.contains("--read-page") {
    runAndExit { await CommandModes.readPage(arguments: arguments) }
} else if arguments.contains("--compare-local") {
    runAndExit { await CommandModes.compareLocal(arguments: arguments) }
} else if arguments.contains("--outlook-signin") {
    runAndExit { await CommandModes.outlookSignIn(arguments: arguments) }
} else {
    WoozyMailApp.main()
}
