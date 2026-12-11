// Home's side of the app model: what Home shows read live from mail, calendar and tasks, where a launch lands, Home's keys (J, K, Return through the cards, Esc out), its command bar items, opening what a card or row names, and setting or removing the Home picture.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    // MARK: What Home shows

    /// Emails that need him and he hasn't answered, in the list's order: the cards, the count and the sentence all read this.
    var homeNeed: [InboxRow] { allGroups.need.filter { !$0.thread.isReplied } }

    /// Active projects with the step in progress and the steps that can start, read from what the Tasks side has loaded.
    var homeProjects: [HomeContent.ProjectInput] {
        projects.projects.filter { $0.status == .active }.map { project in
            let steps = (projects.shown.details[project.id]?.steps ?? []).filter { !$0.isIdea }
            let doing = steps.first { $0.status == .inProgress }?.title ?? project.nowTitle
            let canStart = steps.filter { projects.standing($0) == .canStart }.sorted(by: ProjectsModel.treeOrder).map(\.title)
            return HomeContent.ProjectInput(project: project, doing: doing, canStart: canStart)
        }
    }

    /// Loose to-dos from today's list that are due today and not just ticked.
    var homeTodos: [TodoItem] {
        let today = LocalTime.dayString(calendar.now)
        return tasks.items.filter { $0.project == nil && $0.dueDate == today && !tasks.ticked.contains($0.id) }
    }

    /// Read through the calendar's clock, which ticks each minute, so "Now", the running event and the date move on their own.
    var homeContent: HomeContent {
        let now = calendar.now
        let day = LocalTime.calendar.startOfDay(for: now)
        return HomeContent.make(now: now, need: homeNeed, reading: allGroups.fyi,
                                drafted: { [self] row in hasKeptDraft(row.id) || predraft(for: row) != nil },
                                allDay: calendar.allDay(on: day), coming: calendar.comingToday(),
                                projects: homeProjects, todos: homeTodos)
    }

    // MARK: Launch

    /// Where a launch lands: what it was asked for (`--calendar`, `--tasks`, `--open-first`), else what Settings' "Opens on" says.
    /// That is Home by default (Mail while Home is off, as `show` sees to); "Where you left off" is the side saved at the last quit,
    /// which is the only time remembered state decides it.
    static func launchMode(arguments: [String], opensOn: OpensOn = .home, lastMode: Mode? = nil) -> Mode {
        if arguments.contains("--calendar") { return .calendar }
        if arguments.contains("--tasks") { return .tasks }
        if arguments.contains("--open-first") { return .mail }
        switch opensOn {
        case .home: return .home
        case .mail: return .mail
        case .calendar: return .calendar
        case .tasks: return .tasks
        case .lastUsed: return lastMode ?? .home
        }
    }

    func startOnLaunch(arguments: [String]) {
        var mode = Self.launchMode(arguments: arguments, opensOn: preferences.opensOn, lastMode: savedMode)
        // Tasks from Settings with no projects to show: Mail. Asked for by name, it opens as it always did.
        if mode == .tasks, !projects.isOn, !arguments.contains("--tasks") { mode = .mail }
        show(mode)
    }

    // MARK: Keys

    /// Keys on Home: J, K and the arrows move through the Needs you cards, Return opens the one picked, Esc lets go of it and
    /// then goes to Mail. Letter keys that act on mail do nothing here: no email out of sight is ever archived or starred.
    func handleHome(_ key: Key, typing: Bool) -> Bool {
        switch key {
        case .commandK: toggleCommandBar(); return true
        case .commandR: Task { await refreshHome() }; return true
        case .commandZ:
            guard !typing, canRunToast else { return false }
            runToastAction()
            return true
        case .escape:
            guard !typing else { return false }
            if homeCursor != nil { homeCursor = nil } else { show(.mail) }
            return true
        default: break
        }
        if typing { return false }
        switch key {
        case .down, .j: moveHomeCursor(by: 1)
        case .up, .k: moveHomeCursor(by: -1)
        case .returnKey:
            guard let key = homeCursor else { return false }
            openHomeEmail(key)
        default: return false
        }
        return true
    }

    /// Steps through the cards on show; from nothing picked, down picks the first and up the last.
    func moveHomeCursor(by step: Int) {
        let keys = homeContent.cards.map(\.id)
        guard !keys.isEmpty else { homeCursor = nil; return }
        guard let current = homeCursor, let index = keys.firstIndex(of: current) else {
            homeCursor = step > 0 ? keys.first : keys.last
            return
        }
        homeCursor = keys[min(max(index + step, 0), keys.count - 1)]
    }

    // MARK: Opening

    func openHomeEmail(_ key: String) {
        homeCursor = nil
        filter = .all
        showEmail(key)
    }

    func openHome(_ opens: HomeContent.Row.Opens) {
        switch opens {
        case .email(let key): openHomeEmail(key)
        case .event(let id): openEvent(id)
        case .project(let id): openProject(id)
        case .tasks: show(.tasks)
        }
    }

    /// "2 more": Mail, with every email in sight.
    func openMoreNeeding() {
        filter = .all
        show(.mail)
    }

    /// ⌘R on Home: mail, the calendar and the projects, side by side.
    func refreshHome() async {
        async let mail: Void = refresh()
        async let events: Void = calendar.refresh()
        async let steps: Void = projects.refresh()
        _ = await (mail, events, steps)
    }

    // MARK: Command bar

    /// The command bar's "Show calendar", offered while Calendar is one of the places.
    var showCalendarItem: CommandItem {
        CommandItem(id: "show-calendar", label: "Show calendar", hint: "⌘2", action: .showCalendar, search: "calendar events week switch")
    }

    var showHomeItem: CommandItem {
        CommandItem(id: "show-home", label: "Show home", hint: "⌘0", action: .showHome, search: "home dashboard today overview switch")
    }

    /// On Home the bar opens what needs him, then switches side.
    var homeCommandItems: [CommandItem] {
        var items: [CommandItem] = homeNeed.map { row in
            CommandItem(id: "open-\(row.id)", label: freshBrief(row)?.ask ?? "\(row.senderName): \(row.thread.subject)", hint: row.senderName,
                        action: .open(row.id), search: "\(row.senderName) \(row.thread.subject) \(row.account.label)")
        }
        items.append(CommandItem(id: "refresh-home", label: "Refresh", hint: "⌘R", action: .refresh, search: "sync fetch"))
        items.append(CommandItem(id: "show-mail", label: "Show mail", hint: "⌘1", action: .showMail, search: "inbox email switch"))
        if calendarIsOn { items.append(showCalendarItem) }
        if tasksIsOn { items.append(showTasksItem) }
        items.append(CommandItem(id: "keys", label: "Keys", hint: "?", action: .keys, search: "keyboard shortcuts help"))
        let words = commandQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return items }
        return items.filter { "\($0.label) \($0.hint) \($0.search)".lowercased().contains(words) }
    }

    // MARK: The Home picture

    /// Reads the kept picture, if any, synchronously (used by tests and stills).
    func loadHomePicture() {
        homePicture = homePictures?.current.flatMap { HomePicture(url: $0) }
    }

    /// Reads and downsamples the kept Home picture off the main actor.
    func loadHomePictureAsync() {
        guard let store = homePictures else { return }
        Task { [weak self] in
            let picture = await Task.detached { store.current.flatMap { HomePicture(url: $0) } }.value
            guard let self, self.homePicture == nil else { return }
            self.homePicture = picture
        }
    }

    /// Copies a picked image in and lays Home on it. Returns false, with a note, for a file that isn't an image.
    @discardableResult
    func setHomePicture(from url: URL) -> Bool {
        guard let store = homePictures else { return false }
        do {
            let kept = try store.set(from: url)
            homePicture = HomePicture(url: kept)
            return homePicture != nil
        } catch {
            showToast("Couldn't use that file: it isn't a picture.")
            return false
        }
    }

    /// Copies a picked image in and decodes it off the main actor.
    func setHomePictureAsync(from url: URL) async {
        guard let store = homePictures else { return }
        let result: HomePicture? = await Task.detached {
            guard let kept = try? store.set(from: url) else { return nil }
            return HomePicture(url: kept)
        }.value
        if let result {
            homePicture = result
        } else {
            showToast("Couldn't use that file: it isn't a picture.")
        }
    }

    /// What Home lies on: his own picture first, else the desktop wallpaper when that is wanted, else nothing (its colours).
    var homeBackdrop: HomePicture? { homePicture ?? (usesWallpaper ? homeWallpaper : nil) }

    /// Reads the desktop picture again when it has changed, skipping entirely when Home or wallpaper mirroring is off,
    /// and running `Index.plist` parsing + image decoding off `@MainActor`.
    func loadWallpaper() {
        guard showsHome, usesWallpaper else {
            wallpaperTask?.cancel()
            wallpaperTask = nil
            if !usesWallpaper, homeWallpaper != nil { homeWallpaper = nil }
            return
        }
        let reported = DesktopWallpaper.reportedDesktopURL()
        let dark = (NSApp as NSApplication?)?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let currentURL = homeWallpaper?.url
        let currentHalf = wallpaperHalf
        wallpaperTask?.cancel()
        wallpaperTask = Task { [weak self] in
            let resolved: (url: URL?, half: HomePicture.Half?, picture: HomePicture?)? = await Task.detached {
                let url = DesktopWallpaper.picture(reported: reported)
                let half: HomePicture.Half? = url.map(DesktopWallpaper.isAerialStill) == true ? (dark ? .trailing : .leading) : nil
                if url == currentURL && half == currentHalf { return nil }
                let picture = url.flatMap { HomePicture(url: $0, half: half) }
                return (url, half, picture)
            }.value
            guard !Task.isCancelled, let self, self.showsHome, self.usesWallpaper, let resolved else { return }
            self.wallpaperHalf = resolved.half
            self.homeWallpaper = resolved.picture
        }
    }

    func loadWallpaper(_ url: URL?) {
        guard usesWallpaper else { if homeWallpaper != nil { homeWallpaper = nil }; return }
        guard showsHome else { return }
        // An Aerial's still holds both looks: take the half for the appearance the Mac is in now.
        let dark = (NSApp as NSApplication?)?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let half: HomePicture.Half? = url.map(DesktopWallpaper.isAerialStill) == true ? (dark ? .trailing : .leading) : nil
        guard url != homeWallpaper?.url || half != wallpaperHalf else { return }
        wallpaperHalf = half
        if let url {
            wallpaperTask?.cancel()
            wallpaperTask = Task { [weak self] in
                let picture = await Task.detached { HomePicture(url: url, half: half) }.value
                guard !Task.isCancelled, let self, self.usesWallpaper else { return }
                self.homeWallpaper = picture
            }
        } else {
            homeWallpaper = nil
        }
    }

    /// Home on or off. Switched off while it is on show, the app goes to Mail. Switched on, loads picture/wallpaper lazily.
    func setShowsHome(_ on: Bool) {
        showsHome = on
        stateDefaults?.set(on, forKey: "home.shown")
        if !on, mode == .home { show(.mail) }
        if on {
            if homePicture == nil { loadHomePictureAsync() }
            if usesWallpaper && homeWallpaper == nil { loadWallpaper() }
        }
    }

    func setUsesWallpaper(_ on: Bool) {
        usesWallpaper = on
        stateDefaults?.set(on, forKey: "home.wallpaper")
        loadWallpaper()
    }

    func removeHomePicture() {
        try? homePictures?.remove()
        homePicture = nil
    }
}
