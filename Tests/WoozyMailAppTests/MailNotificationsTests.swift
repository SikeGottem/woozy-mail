// Tests new-mail banners with the fake notifier: the first pass only records, new mail that needs you posts once (also when its brief comes a pass later), what never posts, grouping, quiet hours, off, banners taken back once read, the permission asked once after the first sync, the packaged-app gate, and a click opening the email.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

private let launch = Date(timeIntervalSince1970: 1_800_000_000)
private let account = MailAccount(email: "me@example.com", kind: .gmail, label: "Personal", colorIndex: 0)

private func row(_ id: String, from name: String = "Nadia Field", subject: String = "Draft posts", at date: Date = launch.addingTimeInterval(60),
                 message: String? = nil, unread: Bool = true, bulk: Bool = false, kind: BriefKind? = .needsYou, replied: Bool = false) -> InboxRow {
    let messageID = message ?? "\(id)-m1"
    var messages = [MailMessage(id: messageID, threadID: id, from: MailAddress(name: name, email: "\(id)@example.org"), subject: subject,
                                date: date, bodyText: "Private words that never go in a banner.")]
    if replied {
        messages.append(MailMessage(id: "\(id)-mine", threadID: id, from: MailAddress(email: "me@example.com"), subject: subject,
                                    date: date.addingTimeInterval(30), bodyText: "Thanks.", isFromMe: true))
    }
    let thread = MailThread(id: id, accountID: account.id, subject: subject, messages: messages, isUnread: unread, isBulk: bulk)
    let brief = kind.map { Brief(threadKey: thread.key, messageID: messageID, kind: $0, ask: "Asks something", want: "Wants something",
                                 task: SuggestedTask(title: "Do it"), generatedAt: date) }
    return InboxRow(thread: thread, account: account, brief: brief)
}

@MainActor
private func watch(_ scope: NotifyScope = .needsYou, quiet: QuietHours? = nil) -> (NewMailWatch, FakeNotifier) {
    let fake = FakeNotifier()
    let watch = NewMailWatch(launchedAt: launch)
    watch.notifier = fake
    watch.scope = scope
    watch.quietHours = quiet
    return (watch, fake)
}

/// Noon on the day of `launch`, Sydney time, plus `hours`.
private func sydney(hour: Int) -> Date {
    LocalTime.calendar.date(bySettingHour: hour, minute: 15, second: 0, of: launch)!
}

@MainActor
@Suite struct NewMailBanners {
    @Test func theFirstPassOnlyRecords() {
        let (watch, fake) = watch()
        let rows = (1...5).map { row("t\($0)") }
        #expect(watch.pass(rows: rows, engineReady: true, lastSync: launch, now: launch).isEmpty)
        #expect(watch.pass(rows: rows, engineReady: true, lastSync: launch, now: launch).isEmpty, "what was there at launch never posts")
        #expect(fake.posted.isEmpty)
    }

    @Test func newMailThatNeedsYouPostsOnceWithNoBodyText() {
        let (watch, fake) = watch()
        let old = row("old")
        watch.pass(rows: [old], engineReady: true, lastSync: launch, now: launch)
        let new = row("nadia", from: "Nadia Field", subject: "Draft posts for December")
        watch.pass(rows: [new, old], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(90))
        #expect(fake.posted.count == 1)
        let banner = fake.posted[0]
        #expect(banner.title == "Nadia Field")
        #expect(banner.subtitle == "Draft posts for December")
        #expect(banner.body.isEmpty, "no words from the email")
        #expect(banner.threadKeys == [new.id])
        watch.pass(rows: [new, old], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(120))
        watch.pass(rows: [new, old], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(150))
        #expect(fake.posted.count == 1, "the same email never posts twice")
    }

    @Test func aBriefThatComesAPassLaterStillPosts() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        watch.pass(rows: [row("jonah", kind: nil)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        #expect(fake.posted.isEmpty, "waits for the brief")
        watch.pass(rows: [row("jonah", kind: .needsYou)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(80))
        #expect(fake.posted.map(\.threadKeys) == [[row("jonah").id]])
    }

    @Test func mailJustForReadingIsLetGo() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        watch.pass(rows: [row("maren", kind: nil)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        watch.pass(rows: [row("maren", kind: .fyi)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(80))
        watch.pass(rows: [row("maren", kind: .needsYou)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(100))
        #expect(fake.posted.isEmpty)
    }

    @Test func mailThatIsNeverAnnounced() {
        let (watch, fake) = watch(.allUnread)
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        var handled = row("handled")
        handled.handled = handled.thread.lastIncoming?.id
        var snoozed = row("snoozed")
        snoozed.snooze = Snooze(threadKey: snoozed.id, until: launch, snoozedAt: launch, woke: true)
        var starredBulk = row("starredBulk", bulk: true)
        starredBulk.thread.isStarred = true
        let rows = [row("bulk", bulk: true), row("read", unread: false), row("replied", replied: true), handled, snoozed,
                    row("beforeLaunch", at: launch.addingTimeInterval(-600))]
        watch.pass(rows: rows, snoozed: [row("asleep")], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        #expect(fake.posted.isEmpty, "folded, read, answered, handled, snoozed and mail from before launch never post")
        watch.pass(rows: rows + [starredBulk], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(90))
        #expect(fake.posted.map(\.threadKeys) == [[starredBulk.id]], "a starred one is not folded, so it posts")
    }

    @Test func allUnreadDoesNotWaitForABrief() {
        let (watch, fake) = watch(.allUnread)
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        watch.pass(rows: [row("a", kind: nil), row("b", kind: .fyi)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        #expect(fake.posted.count == 2)
    }

    @Test func withTheReaderDownUnsortedMailIsToldRatherThanKeptQuiet() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: false, lastSync: launch, now: launch)
        watch.pass(rows: [row("a", kind: nil)], engineReady: false, lastSync: launch, now: launch.addingTimeInterval(60))
        #expect(fake.posted.count == 1)
    }

    @Test func aBriefThatNeverComesIsLetGoQuietly() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        watch.pass(rows: [row("a", kind: nil)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        watch.pass(rows: [row("a", kind: nil)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60 + 31 * 60))
        watch.pass(rows: [row("a", kind: .needsYou)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60 + 32 * 60))
        #expect(fake.posted.isEmpty, "a banner half an hour late is no use")
    }

    @Test func aNewReplyOnAnOldEmailPostsAgain() {
        let (watch, fake) = watch()
        watch.pass(rows: [row("t", at: launch.addingTimeInterval(-3600))], engineReady: true, lastSync: launch, now: launch)
        watch.pass(rows: [row("t", at: launch.addingTimeInterval(120), message: "t-m2")], engineReady: true, lastSync: launch,
                   now: launch.addingTimeInterval(130))
        #expect(fake.posted.count == 1)
    }

    @Test func moreThanTwoAtOnceMakeOneBanner() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        let three = [row("a", from: "Nadia Field"), row("b", from: "Jonah Reyes"), row("c", from: "Maren Holt")]
        watch.pass(rows: three, engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        #expect(fake.posted.count == 1)
        #expect(fake.posted[0].title == "3 new emails")
        #expect(fake.posted[0].subtitle == "Nadia Field, Jonah Reyes and Maren Holt")
        #expect(fake.posted[0].body.isEmpty)
        #expect(Set(fake.posted[0].threadKeys) == Set(three.map(\.id)))
        let two = [row("d", from: "Ada Vale"), row("e", from: "Ben Moss")]
        watch.pass(rows: three + two, engineReady: true, lastSync: launch, now: launch.addingTimeInterval(120))
        #expect(fake.posted.count == 3, "two at once get one each")
    }

    @Test func sendersAreNamedOnceAndCappedAtThree() {
        let rows = [row("a", from: "Ada"), row("b", from: "Ben"), row("c", from: "Ada"), row("d", from: "Cy"), row("e", from: "Di"), row("f", from: "Ed")]
        #expect(NewMailWatch.senders(rows) == "Ada, Ben, Cy and 2 others")
        #expect(NewMailWatch.senders(Array(rows.prefix(2))) == "Ada and Ben")
    }

    @Test func quietHoursPostNothingAndKeepNothingForLater() {
        let (watch, fake) = watch(quiet: QuietHours(from: 22, to: 7))
        watch.launchedAt = sydney(hour: 1)
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: sydney(hour: 1))
        let late = row("late", at: sydney(hour: 2))
        watch.pass(rows: [late], engineReady: true, lastSync: launch, now: sydney(hour: 2))
        #expect(fake.posted.isEmpty)
        watch.pass(rows: [late], engineReady: true, lastSync: launch, now: sydney(hour: 8))
        #expect(fake.posted.isEmpty, "not saved up for the morning")
        watch.pass(rows: [late, row("morning", at: sydney(hour: 8))], engineReady: true, lastSync: launch, now: sydney(hour: 8))
        #expect(fake.posted.map(\.threadKeys) == [[row("morning").id]])
    }

    @Test func quietHoursWrapPastMidnight() {
        let night = QuietHours(from: 22, to: 7)
        #expect(night.contains(sydney(hour: 23)))
        #expect(night.contains(sydney(hour: 3)))
        #expect(!night.contains(sydney(hour: 7)))
        #expect(!night.contains(sydney(hour: 12)))
        let lunch = QuietHours(from: 12, to: 14)
        #expect(lunch.contains(sydney(hour: 13)))
        #expect(!lunch.contains(sydney(hour: 14)))
        #expect(!QuietHours(from: 9, to: 9).contains(sydney(hour: 9)), "the same hour twice is no quiet hours")
    }

    @Test func offPostsNothingAndTurningItOnDoesNotFlood() {
        let (watch, fake) = watch(.off)
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        let a = row("a")
        watch.pass(rows: [a], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        #expect(fake.posted.isEmpty)
        watch.scope = .needsYou
        watch.pass(rows: [a], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(90))
        #expect(fake.posted.isEmpty)
        watch.pass(rows: [a, row("b")], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(120))
        #expect(fake.posted.count == 1)
    }

    @Test func aBannerIsTakenBackOnceTheEmailIsRead() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        let a = row("a")
        watch.pass(rows: [a], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        let id = fake.posted[0].id
        watch.pass(rows: [a], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(70))
        #expect(fake.removed.isEmpty)
        watch.pass(rows: [row("a", unread: false)], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(80))
        #expect(fake.removed == [id])
        #expect(watch.shown.isEmpty)
    }

    @Test func aGroupBannerGoesOnceAllItsEmailsAreDealtWith() {
        let (watch, fake) = watch()
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        let three = [row("a"), row("b"), row("c")]
        watch.pass(rows: three, engineReady: true, lastSync: launch, now: launch.addingTimeInterval(60))
        watch.pass(rows: [three[0]], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(70))
        #expect(fake.removed.isEmpty, "one is still unread")
        watch.pass(rows: [], engineReady: true, lastSync: launch, now: launch.addingTimeInterval(80))
        #expect(fake.removed == [fake.posted[0].id])
    }

    @Test func permissionIsAskedOnceAfterTheFirstSyncOfThisLaunch() async {
        let (watch, fake) = watch()
        watch.asksAtFirstSync = true
        watch.pass(rows: [], engineReady: true, lastSync: launch.addingTimeInterval(-3600), now: launch)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(fake.requests == 0, "the cached inbox is not a sync")
        watch.pass(rows: [], engineReady: true, lastSync: launch.addingTimeInterval(30), now: launch.addingTimeInterval(30))
        watch.pass(rows: [], engineReady: true, lastSync: launch.addingTimeInterval(60), now: launch.addingTimeInterval(60))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(fake.requests == 1)
    }

    @Test func permissionIsNotAskedWhenAlreadyDecidedOrOff() async {
        let (decided, decidedFake) = watch()
        decidedFake.status = .denied
        decided.asksAtFirstSync = true
        decided.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        let (off, offFake) = watch(.off)
        off.asksAtFirstSync = true
        off.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        let (bare, bareFake) = watch()
        bare.pass(rows: [], engineReady: true, lastSync: launch, now: launch)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(decidedFake.requests == 0 && offFake.requests == 0 && bareFake.requests == 0)
    }

    @Test func onlyThePackagedAppGetsTheLiveNotifier() {
        let app = URL(fileURLWithPath: "/Applications/Woozy Mail.app")
        let id = "com.example.woozymail"
        #expect(MailNotifications.isPackagedApp(arguments: ["Woozy Mail"], bundleIdentifier: id, bundleURL: app))
        #expect(!MailNotifications.isPackagedApp(arguments: ["WoozyMail"], bundleIdentifier: nil, bundleURL: URL(fileURLWithPath: "/tmp/.build/debug")))
        #expect(!MailNotifications.isPackagedApp(arguments: ["xctest"], bundleIdentifier: "com.apple.dt.xctest.tool",
                                                 bundleURL: URL(fileURLWithPath: "/tmp/Xcode/Agents")))
        for flag in ["--demo", "--liveshot", "--snapshot", "--smoke"] {
            #expect(!MailNotifications.isPackagedApp(arguments: ["Woozy Mail", flag], bundleIdentifier: id, bundleURL: app))
        }
        #expect(MailNotifications.make() is NoNotifier, "tests never reach Notification Center")
    }
}

@MainActor
@Suite struct NewMailBannersInTheApp {
    private final class Clock { var now = snapshotNow }

    private func make(clock: Clock = Clock()) -> (AppModel, SampleMailService, FakeNotifier) {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, clock: { clock.now })
        model.openURL = { _ in }
        model.autoDraft = false
        let fake = FakeNotifier()
        model.newMail.notifier = fake
        model.installNotifications(arguments: ["WoozyMail"])
        model.newMail.notifier = fake
        model.apply(sample.current)
        return (model, sample, fake)
    }

    /// The sample inbox with one new email from someone who needs him, landed after launch.
    private func withNewEmail(_ snapshot: InboxSnapshot) -> (InboxSnapshot, String) {
        var snapshot = snapshot
        var new = row("fresh", from: "Ada Vale", subject: "Can you look at the brief?", at: snapshotNow.addingTimeInterval(60))
        new.account = snapshot.rows[0].account
        new.thread.accountID = new.account.id
        new.brief?.threadKey = new.thread.key
        snapshot.rows.insert(new, at: 0)
        return (snapshot, new.id)
    }

    @Test func theSampleInboxAtLaunchPostsNothingAndANewEmailPostsOnce() {
        let (model, sample, fake) = make()
        #expect(fake.posted.isEmpty)
        #expect(model.newMail.notifier === fake, "outside the packaged app the notifier is not replaced by a live one")
        let (next, key) = withNewEmail(sample.current)
        model.apply(next)
        model.apply(next)
        #expect(fake.posted.map(\.threadKeys) == [[key]])
    }

    @Test func aClickOnTheBannerOpensTheEmail() {
        let (model, sample, _) = make()
        let (next, key) = withNewEmail(sample.current)
        model.apply(next)
        model.show(.calendar)
        model.openFromBanner([key])
        #expect(model.mode == .mail)
        #expect(model.screen == .email(key))
    }

    @Test func aClickBeforeTheInboxHasTheEmailOpensItWhenItArrives() {
        let (model, sample, _) = make()
        let (next, key) = withNewEmail(sample.current)
        model.openFromBanner([key])
        #expect(model.screen == .inbox)
        model.apply(next)
        #expect(model.screen == .email(key))
    }

    @Test func aClickOnAnOldBannerForMailNoLongerThereNeverOpensItLater() {
        let clock = Clock()
        let (model, sample, _) = make(clock: clock)
        let (next, key) = withNewEmail(sample.current)
        model.openFromBanner([key])
        clock.now = snapshotNow.addingTimeInterval(600)
        model.apply(sample.current)
        model.apply(next)
        #expect(model.screen == .inbox, "a sync never opens an email on its own")
        #expect(model.newMail.waitingToOpen == nil)
    }

    @Test func settingsAsksForPermissionOnlyWhenNobodyHasDecided() async {
        let (model, _, fake) = make()
        #expect(await model.requestNotificationPermission() == .allowed)
        #expect(fake.requests == 1)
        #expect(await model.requestNotificationPermission() == .allowed)
        #expect(fake.requests == 1)
    }
}
