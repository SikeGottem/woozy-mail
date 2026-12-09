// Which places the app has (Home, Mail, Calendar, Tasks) as Settings' General tab switched them, where a request for one that is off goes, and the one layout choice that belongs to Mail's wide screen: the strip of today beside the email.
import Foundation

extension AppModel {
    // MARK: Which places exist

    /// Calendar is a place of the app: not switched off in Settings.
    var calendarIsOn: Bool { preferences.showsCalendar }

    /// Tasks is a place of the app: Woozy Todo is there to show projects, and Settings has not switched Tasks off.
    var tasksIsOn: Bool { preferences.showsTasks && projects.isOn }

    /// The rail lists the active projects under the places: Tasks is one of them and Settings has not turned the list off.
    var listsProjectsInRail: Bool { tasksIsOn && preferences.railProjects }

    /// Where a request for `asked` really goes: a place switched off (Home, Calendar, or Tasks in Settings) sends it to Mail.
    /// Tasks without Woozy Todo keeps its older rule: only Settings' switch refuses it here, while the rail, the switch, the menu
    /// and the command bar leave it out for want of projects.
    func redirected(_ asked: Mode) -> Mode {
        switch asked {
        case .home: showsHome ? .home : .mail
        case .calendar: preferences.showsCalendar ? .calendar : .mail
        case .tasks: preferences.showsTasks ? .tasks : .mail
        case .mail: .mail
        }
    }

    /// A place was switched off while it was on show: the app goes to Mail.
    func leaveSwitchedOffPlace() {
        if redirected(mode) != mode { show(.mail) }
    }

    // MARK: Mail's wide screen

    /// In a wide window Mail keeps the strip of today at the right of the email. With Settings' "Today beside mail" off the
    /// reading pane takes that room, even while an email states an event: the event is added from the email's own button or the
    /// menu, and is simply not drawn on the day beside it.
    var showsTodayStrip: Bool { oneScreen && preferences.todayBesideMail }
}
