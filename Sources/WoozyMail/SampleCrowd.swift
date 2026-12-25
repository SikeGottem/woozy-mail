// A large made-up inbox and a busy made-up calendar for measuring how smoothly the app draws (--feel): several hundred threads, long threads and heavy designed emails. example.com addresses only.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

enum SampleCrowd {
    static let people = ["Ada", "Bruno", "Chidi", "Dara", "Elif", "Farah", "Goran", "Hana", "Ivo", "Jun", "Kemi", "Luca", "Mina", "Noor", "Otto", "Pia"]
    static let topics = ["Signage proof for the north entrance", "Budget for the December shoot", "Room change on Thursday", "Contract with two small edits",
                         "Photos from the weekend", "Question about the last invoice", "Notes from the call and what happens next", "Can we move the review?"]

    static let arriving = 1000

    /// Which threads are designed emails: one in five.
    static func isDesigned(_ index: Int) -> Bool { index % 5 == 2 }
    /// Which threads are long: one in seven, with eight messages.
    static func isLong(_ index: Int) -> Bool { index % 7 == 3 }

    /// Thread `index`, newest first: a brief on two in three, unread on one in four.
    static func thread(_ index: Int, now: Date) -> (thread: MailThread, brief: Brief?, html: [String: String]) {
        let accounts = [SampleMailService.freelance, SampleMailService.personal, SampleMailService.northfield]
        let account = accounts[index % 3]
        let id = "crowd-\(index)"
        let name = people[index % people.count]
        let from = MailAddress(name: "\(name) Example", email: "\(name.lowercased())\(index)@example.com")
        let me = MailAddress(name: "Alex", email: account.email)
        let subject = "\(topics[index % topics.count]) \(index)"
        // From `arriving` on they are the newest mail there is: what a sync brings in.
        let last = index >= arriving ? now.addingTimeInterval(TimeInterval(index - arriving - 60)) : now.addingTimeInterval(TimeInterval(-(20 + index * 47) * 60))
        let count = isLong(index) ? 8 : 1
        var html: [String: String] = [:]
        let messages = (0..<count).map { n -> MailMessage in
            let mine = n % 3 == 1 && n != count - 1
            let words = (0..<(2 + (index + n) % 5)).map { "Paragraph \($0 + 1) of message \(n + 1). It says enough to wrap over a few lines at the width of the reading pane, the way a real email does, and it ends here." }
            let messageID = "\(id)-m\(n)"
            if isDesigned(index), !mine { html[messageID] = designed(index: index, message: n) }
            return MailMessage(id: messageID, threadID: id, from: mine ? me : from, to: [mine ? from : me], subject: subject,
                               date: last.addingTimeInterval(TimeInterval(-(count - 1 - n) * 3600)), bodyText: (["Hi Alex,"] + words + [name]).joined(separator: "\n\n"),
                               snippet: String(words[0].prefix(80)), isFromMe: mine)
        }
        let thread = MailThread(id: id, accountID: account.id, subject: subject, messages: messages, isUnread: index % 4 == 0,
                                isBulk: index % 11 == 5, isStarred: index % 13 == 0)
        let brief: Brief? = index % 3 == 1 ? nil : Brief(
            threadKey: thread.key, messageID: messages.last(where: { !$0.isFromMe })?.id ?? "", kind: index % 6 == 0 ? .needsYou : .fyi,
            ask: "\(topics[index % topics.count]), item \(index)", want: "\(name) wants a short answer about item \(index).",
            task: SuggestedTask(title: "Answer \(name)", project: nil, priority: .medium), generatedAt: last)
        return (thread, brief, html)
    }

    /// A long designed email: nested tables, a style sheet, colour blocks and pictures with no stated height, all inline.
    static func designed(index: Int, message: Int) -> String {
        let blocks = (0..<(12 + index % 20)).map { n in
            let height = 60 + (n * 37 + index * 13) % 160
            return """
            <tr><td style="padding:16px 32px"><table width="100%" cellpadding="0" cellspacing="0"><tr>
            <td width="50%" bgcolor="#efe7ff" class="p" style="padding:18px"><b>Item \(n)</b><br>Words about item \(n) that wrap over a couple of lines in a narrow cell.</td><td width="12"></td>
            <td width="50%" class="p"><img alt="" style="max-width:100%" src="data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='220' height='\(height)'><rect width='220' height='\(height)' fill='%2388aacc'/></svg>"></td>
            </tr></table></td></tr>
            """
        }.joined(separator: "\n")
        return """
        <html><head><style>.h{font:700 26px Helvetica,Arial,sans-serif;color:#111}.p{font:15px/22px Helvetica,Arial,sans-serif;color:#444}</style></head>
        <body style="margin:0;background:#f3f1ec"><table width="100%" cellpadding="0" cellspacing="0" bgcolor="#f3f1ec"><tr><td align="center" style="padding:24px 12px">
        <table width="560" cellpadding="0" cellspacing="0" bgcolor="#ffffff"><tr><td class="h" style="padding:28px 32px 0">Issue \(index), part \(message)</td></tr>
        \(blocks)
        </table></td></tr></table></body></html>
        """
    }

    /// Twelve events a day over ten weeks, many overlapping, on the sample calendars.
    static func events(now: Date) -> [CalendarEvent] {
        let calendar = LocalTime.calendar
        let monday = CalendarModel.monday(of: now)
        let lists = [SampleCalendarSource.personal, SampleCalendarSource.freelance, SampleCalendarSource.uni]
        return (-28..<42).flatMap { day -> [CalendarEvent] in
            let date = calendar.date(byAdding: .day, value: day, to: monday) ?? monday
            return (0..<12).map { n in
                let info = lists[(n + abs(day)) % 3]
                let start = calendar.date(bySettingHour: 7 + n, minute: (n % 2) * 30, second: 0, of: date) ?? date
                let id = "crowd-\(day)-\(n)"
                return CalendarEvent(id: "\(info.id)/\(id)", eventID: id, calendarID: info.id, accountEmail: info.accountEmail,
                                     title: "\(topics[(n + abs(day)) % topics.count])", start: start,
                                     end: start.addingTimeInterval(TimeInterval(45 + (n % 4) * 30) * 60), isAllDay: false, location: n % 3 == 0 ? "Room \(n)" : nil)
            }
        }
    }
}
