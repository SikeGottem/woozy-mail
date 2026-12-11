// The app's side of several accounts: the list of accounts the service reads, the list's account filter, finding accounts again after Mail Accounts changes one, and refusing to remove an account while mail from it is waiting to go.
import Foundation
import WoozyMailCore

extension AppModel {
    /// The account the list is narrowed to, when that still means something: two or more accounts, and the one picked is still
    /// connected. Otherwise nil, which shows every account.
    var shownAccountFilter: String? {
        guard let picked = accountFilter, accounts.count > 1, accounts.contains(where: { $0.id == picked }) else { return nil }
        return picked
    }

    /// The account filter is only offered when there is more than one account.
    var offersAccountFilter: Bool { accounts.count > 1 }

    /// Asks the service which accounts it reads now.
    func loadAccounts() async {
        accounts = await service.accounts()
    }

    /// After Mail Accounts added, removed or changed an account: the service finds them again and reads them without a relaunch,
    /// then the filter, open email, caches, From menu and calendar catch up.
    func reloadAccounts(renewing: Set<String> = [], forgetting: Set<String> = []) async {
        let previousIDs = Set(accounts.map(\.id))
        await service.reloadAccounts(renewing: renewing, forgetting: forgetting)
        await loadAccounts()
        let activeIDs = Set(accounts.map(\.id))
        let removedIDs = forgetting.union(previousIDs.subtracting(activeIDs))
        let accountsChanged = activeIDs != previousIDs || !renewing.isEmpty || !forgetting.isEmpty
        if let picked = accountFilter, !activeIDs.contains(picked) { accountFilter = nil }
        pruneAccountState(activeIDs: activeIDs, removedIDs: removedIDs, accountsChanged: accountsChanged)
        compose.accountsChanged(accounts)
        await calendar.accountsChanged()
    }

    /// True while a reply or a new email from the account is held for Undo or on its way: removing the account then could
    /// strand it, so Mail Accounts asks to wait.
    func isWaitingToSend(from accountID: String) -> Bool {
        let id = accountID.lowercased()
        if let sendingKey, sendingKey.lowercased().hasPrefix(id + "/") { return true }
        if heldSends.contains(where: { $0.key.lowercased().hasPrefix(id + "/") }) { return true }
        // Past its Undo time and with the provider: it is in neither held list any more, but it is still going.
        if deliveringKeys.contains(where: { $0.lowercased().hasPrefix(id + "/") }) { return true }
        if scheduled.items.contains(where: { $0.accountID.lowercased() == id && ($0.state == .waiting || $0.state == .sending) }) { return true }
        if compose.heldAccountID?.lowercased() == id { return true }
        if compose.delivering?.accountID.lowercased() == id { return true }
        return compose.sending && compose.accountID.lowercased() == id
    }
}
