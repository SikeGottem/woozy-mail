// App-layer tests for email label optimistic toggle, Undo, rollback, unread counts, L/Esc shortcuts, KeyHelp, and 20-theme pill contrast.
import Foundation
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func makeLabelModel(defaults: UserDefaults? = nil) -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow }, defaults: defaults)
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(sample.current)
    return (model, spy, sample)
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
private func makeLabelAIModel() -> (AppModel, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let model = AppModel(service: sample, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(sample.current)
    return (model, sample)
}

private let freelanceAccount = SampleMailService.freelance.id
private let personalAccount = SampleMailService.personal.id
private let northfieldAccount = SampleMailService.northfield.id
private let nadiaKey = "\(freelanceAccount)/nadia"
private let marenKey = "\(freelanceAccount)/fernhill"
private let jonahKey = "\(personalAccount)/jonah"

@MainActor
@Suite struct MailLabelsAppTests {
    @Test func optimisticToggleUndoAndRollback() async throws {
        let (model, spy, sample) = makeLabelModel()
        let design = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Design" })
        let clients = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Clients" })
        let invoices = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Invoices" })

        let initialNadia = try #require(model.row(nadiaKey))
        #expect(model.labels(for: initialNadia).map(\.name) == ["Clients"])

        // Toggle Design ON -> optimistic update + Undo toast.
        await model.toggleLabel(design, on: nadiaKey)
        #expect(spy.count("modifyLabels") == 1)
        #expect(model.labels(for: try #require(model.row(nadiaKey))).map(\.name) == ["Clients", "Design"])
        let addToast = try #require(model.toasts.last { $0.text == "Added \"Design\"" })
        #expect(addToast.action == Verb.undo)
        #expect(addToast.duration == AppModel.undoGrace)

        // Running Undo reverts Design back off.
        model.runToastAction(addToast.id)
        #expect(await waitUntil {
            guard !model.inFlightLabelKeys.contains(nadiaKey), spy.count("modifyLabels") == 2 else { return false }
            guard let row = model.row(nadiaKey) else { return false }
            return model.labels(for: row).map(\.name) == ["Clients"]
        })

        // Removing Clients shows Removed toast and Undo re-applies it.
        await model.toggleLabel(clients, on: nadiaKey)
        #expect(model.labels(for: try #require(model.row(nadiaKey))).isEmpty)
        let removeToast = try #require(model.toasts.last { $0.text == "Removed \"Clients\"" })
        model.runToastAction(removeToast.id)
        #expect(await waitUntil {
            guard !model.inFlightLabelKeys.contains(nadiaKey), spy.count("modifyLabels") == 4 else { return false }
            guard let row = model.row(nadiaKey) else { return false }
            return model.labels(for: row).map(\.name) == ["Clients"]
        })

        // Provider failure rolls back optimistic state and shows error toast.
        model.apply(sample.current)
        sample.changeFailure = "Mailbox refused label update"
        await model.toggleLabel(invoices, on: nadiaKey)
        #expect(model.labels(for: try #require(model.row(nadiaKey))).map(\.name) == ["Clients"])
        #expect(model.labelOverrides[nadiaKey] == nil)
        #expect(model.toasts.contains { $0.text.contains("Mailbox refused label update") })
    }

    @Test func labelUnreadCountUpdatesOptimisticallyOnToggleAndReadUnread() async throws {
        let (model, _, sample) = makeLabelModel()
        let clients = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Clients" })
        let design = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Design" })
        let travel = try #require(model.labels(forAccount: personalAccount).first { $0.name == "Travel" })
        let invoices = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Invoices" })

        // Seeded baseline counts.
        #expect(model.labelCount(for: clients) == 2)
        #expect(model.labelUnreadCount(for: clients) == 2) // Nadia + Maren (both unread)
        #expect(model.labelCount(for: design) == 2)        // Maren (unread) + Figma bulk-1 (read)
        #expect(model.labelUnreadCount(for: design) == 1)
        #expect(model.labelCount(for: travel) == 1)        // Jonah (read)
        #expect(model.labelUnreadCount(for: travel) == 0)
        #expect(model.labelCount(for: invoices) == 1)      // old-invoice (read)
        #expect(model.labelUnreadCount(for: invoices) == 0)

        // Adding Design to unread Nadia increments BOTH total and unread counts optimistically.
        await model.toggleLabel(design, on: nadiaKey)
        #expect(model.labelCount(for: design) == 3)
        #expect(model.labelUnreadCount(for: design) == 2)

        // Marking Nadia as read decrements unread counts for both Clients and Design without changing total counts.
        await model.toggleUnread(nadiaKey)
        #expect(model.labelCount(for: clients) == 2)
        #expect(model.labelUnreadCount(for: clients) == 1)
        #expect(model.labelCount(for: design) == 3)
        #expect(model.labelUnreadCount(for: design) == 1)

        // Marking read Jonah (labelled Travel) as unread increments Travel unread count from 0 to 1.
        await model.toggleUnread(jonahKey)
        #expect(model.labelCount(for: travel) == 1)
        #expect(model.labelUnreadCount(for: travel) == 1)

        // Reconciling with a fresh snapshot keeps exact counts without double counting.
        model.apply(sample.current)
        #expect(model.labelCount(for: clients) == 2)
        #expect(model.labelUnreadCount(for: clients) == 1)
        #expect(model.labelCount(for: design) == 3)
        #expect(model.labelUnreadCount(for: design) == 1)
        #expect(model.labelCount(for: travel) == 1)
        #expect(model.labelUnreadCount(for: travel) == 1)
    }

    @Test func createEditFilterAndSafetyRefusal() async throws {
        let (model, spy, sample) = makeLabelModel()

        // Forbidden label names/mutations are blocked with MailLabelSafetyError before touching service.
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await model.createAndApplyLabel(name: "Trash", colorHex: "#cc3a21", on: nadiaKey)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await model.applyLabels(to: nadiaKey, add: ["TRASH"], remove: [])
        }
        #expect(spy.count("createLabel") == 0)
        #expect(spy.count("modifyLabels") == 0)

        // Create & apply new label.
        let created = try await model.createAndApplyLabel(name: "Q4 Budget", colorHex: "#4986e7", on: nadiaKey)
        #expect(created.accountID == freelanceAccount)
        #expect(model.visibleLabels.contains { $0.id == created.id && $0.name == "Q4 Budget" })
        #expect(model.labels(for: try #require(model.row(nadiaKey))).contains { $0.id == created.id })

        // Rename & recolor.
        try await model.updateLabel(created, name: "Q4 Finance", colorHex: "#16a766")
        #expect(model.visibleLabels.contains { $0.id == created.id && $0.name == "Q4 Finance" && $0.colorHex == "#16a766" })

        // Sidebar filter by Invoices loads older thread outside the inbox via service.threads(withLabel:...).
        model.apply(sample.current)
        let invoices = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Invoices" })
        model.selectUserLabel(invoices.key)
        #expect(model.selectedLabelKey == invoices.key)
        #expect(await waitUntil { model.groups.fyi.contains { $0.thread.id == "old-invoice" } })
        #expect(model.paneHeadline == "Invoices")

        // Clicking active label again clears the filter.
        model.selectUserLabel(invoices.key)
        #expect(model.selectedLabelKey == nil)
    }

    @Test func shortcutLOpensPickerEscDismissesAndKeyHelpListsIt() async throws {
        let (model, _, _) = makeLabelModel()

        // Without keyboard cursor in inbox, L does not open picker.
        #expect(!model.cursorShown)
        #expect(!model.handle(.l, typing: false))
        #expect(model.labelPickerKey == nil)

        // With keyboard cursor in inbox, L opens picker for selectedKey; Esc dismisses even while typing.
        model.moveSelection(by: 1)
        #expect(model.cursorShown)
        let picked = try #require(model.selectedKey)
        #expect(model.handle(.l, typing: false))
        #expect(model.labelPickerKey == picked)
        #expect(model.handle(.escape, typing: true))
        #expect(model.labelPickerKey == nil)

        // With email open and no pane, L opens picker; typing=true ignores L; Esc closes picker without leaving email.
        model.open(nadiaKey)
        #expect(!model.handle(.l, typing: true))
        #expect(model.labelPickerKey == nil)
        #expect(model.handle(.l, typing: false))
        #expect(model.labelPickerKey == nadiaKey)
        #expect(model.handle(.escape, typing: false))
        #expect(model.labelPickerKey == nil)
        #expect(model.openKey == nadiaKey)

        // While reply pane is open, L does not fire.
        model.startDraft()
        #expect(!model.handle(.l, typing: false))
        #expect(model.labelPickerKey == nil)
        model.closePane()

        // Mutually exclusive with snooze menu.
        model.openLabelPicker(for: nadiaKey)
        #expect(model.labelPickerKey == nadiaKey)
        model.openSnoozeMenu(nadiaKey)
        #expect(model.labelPickerKey == nil)
        #expect(model.snoozeMenuKey == nadiaKey)
        model.openLabelPicker(for: nadiaKey)
        #expect(model.snoozeMenuKey == nil)
        #expect(model.labelPickerKey == nadiaKey)

        // KeyHelp lists L in both mailList and openEmail contexts.
        let mailListKeys = KeyHelp.sections(for: .mailList).flatMap(\.rows).flatMap(\.keys)
        let openEmailKeys = KeyHelp.sections(for: .openEmail).flatMap(\.rows).flatMap(\.keys)
        #expect(mailListKeys.contains(.l))
        #expect(openEmailKeys.contains(.l))

        // Command bar offers Labels… when an email is open and Label filter items.
        model.closeLabelPicker()
        model.openCommandBar()
        #expect(model.commandItems.contains { $0.action == .openLabelPicker && $0.hint == "L" })
        #expect(model.commandItems.contains { $0.label == "Label: Clients" })
    }

    @Test func appStatePersistsLabelsSectionExpanded() {
        let suiteName = "mail-labels-state-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let (first, _, _) = makeLabelModel(defaults: defaults)
        #expect(first.labelsSectionExpanded == true)
        first.labelsSectionExpanded = false

        let (second, _, _) = makeLabelModel(defaults: defaults)
        second.restoreState()
        #expect(second.labelsSectionExpanded == false)
    }

    @Test func paletteAndPillSurfaceMeetWCAGAcrossAll20Themes() throws {
        #expect(MailLabelPalette.swatches.count == 12)
        let classic = Theme.classic.ink(dark: false, increaseContrast: false, installed: { _ in false })
        #expect(Contrast.RGBA(MailLabelColor.resolve("not-a-hex", ink: classic)) == Contrast.RGBA(classic.accent))

        for theme in Theme.all {
            for dark in [false, true] {
                for ic in [false, true] {
                    let ink = theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false })
                    let inksToCheck: [(String, MailInk, Color)] = ink.style.flood != nil
                        ? [("paper", ink, ink.paper), ("flood", ink.onFlood, ink.onFlood.ground.base)]
                        : [("paper", ink, ink.paper)]
                    for (surfaceName, currentInk, baseGround) in inksToCheck {
                        for swatch in MailLabelPalette.swatches {
                            let color = MailLabelColor.resolve(swatch.hex, ink: currentInk)
                            let pill = MailLabelColor.pillSurface(swatch: color, ink: currentInk, compact: false, inInvertedRow: false)
                            let ground = pill.fill ?? baseGround
                            let ratio = Contrast.ratio(
                                Contrast.RGBA(pill.foreground),
                                on: Contrast.RGBA(ground),
                                under: Contrast.RGBA(baseGround)
                            )
                            #expect(
                                ratio >= 4.5,
                                "\(theme.name) (\(dark ? "dark" : "light"), ic=\(ic), \(surfaceName), \(swatch.name)): pill contrast \(String(format: "%.2f", ratio)):1 < 4.5"
                            )
                        }
                    }
                }
            }
        }

        // Swatch checkmark color resolves `gmailTextHex` so Sage (#43d692) and Rose (#f691b3) use dark checkmarks, not white.
        for name in ["Sage", "Rose", "Gold"] {
            let swatch = try #require(MailLabelPalette.swatches.first { $0.name == name })
            let fill = MailLabelColor.resolve(swatch.hex, ink: classic)
            let check = MailLabelColor.resolve(swatch.gmailTextHex, ink: classic)
            #expect(Contrast.RGBA(check) != Contrast.RGBA(.white), "\(name) checkmark must not be white")
            let resolvedRatio = Contrast.ratio(Contrast.RGBA(check), on: Contrast.RGBA(fill))
            let whiteRatio = Contrast.ratio(Contrast.RGBA(.white), on: Contrast.RGBA(fill))
            #expect(resolvedRatio > whiteRatio, "\(name) checkmark contrast \(resolvedRatio) must beat white \(whiteRatio)")
        }
    }

    @Test func pickerKeyboardHandlesInlineCreateEscNavigationAndBlocksBackgroundShortcuts() async throws {
        let (model, spy, _) = makeLabelModel()
        model.open(nadiaKey)
        model.openLabelPicker(for: nadiaKey)
        #expect(model.labelPickerKey == nadiaKey)

        // Pressing Esc in inline-create cancels back to search without closing the picker; second Esc closes picker.
        model.openLabelPickerCreate(prefill: "Draft Label")
        #expect(model.labelPicker.creating == true)
        #expect(model.handle(.escape, typing: true))
        #expect(model.labelPicker.creating == false)
        #expect(model.labelPickerKey == nadiaKey)
        #expect(model.handle(.escape, typing: false))
        #expect(model.labelPickerKey == nil)

        // With picker open and search unfocused (`typing: false`), Down/Up/Return navigate and toggle ONCE,
        // while background shortcuts (e, s, u, j, k) are swallowed cleanly.
        model.openLabelPicker(for: nadiaKey)
        let orderedNames = model.labelPickerFilteredLabels.map(\.name)
        let designIndex = try #require(orderedNames.firstIndex(of: "Design"))
        for _ in 0..<designIndex {
            #expect(model.handle(.down, typing: false))
        }
        #expect(model.labelPicker.selection == designIndex)

        // Background shortcuts must not archive/star/unread behind the picker.
        let wasStarred = try #require(model.row(nadiaKey)).thread.isStarred
        let wasUnread = try #require(model.row(nadiaKey)).thread.isUnread
        #expect(model.handle(.e, typing: false))
        #expect(model.handle(.s, typing: false))
        #expect(model.handle(.u, typing: false))
        #expect(spy.count("archive") == 0)
        #expect(try #require(model.row(nadiaKey)).thread.isStarred == wasStarred)
        #expect(try #require(model.row(nadiaKey)).thread.isUnread == wasUnread)

        // Return activates the highlighted label exactly once (no double toggle).
        #expect(model.handle(.returnKey, typing: false))
        #expect(await waitUntil { spy.count("modifyLabels") == 1 && !model.inFlightLabelKeys.contains(nadiaKey) })
        #expect(model.labels(for: try #require(model.row(nadiaKey))).map(\.name).contains("Design"))
    }

    @Test func rapidMultiLabelToggleSurgicalRollbackAndNonInboxOpenedRowPersistence() async throws {
        let (model, _, sample) = makeLabelModel()
        let invoices = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Invoices" })
        let design = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Design" })

        // 1. Non-inbox openedRow (old-invoice loaded via user label filter) keeps visual label updates across subsequent snapshots.
        model.selectUserLabel(invoices.key)
        #expect(await waitUntil { model.groups.fyi.contains { $0.thread.id == "old-invoice" } })
        let oldInvoiceKey = "\(freelanceAccount)/old-invoice"
        model.open(oldInvoiceKey)
        #expect(model.openedRow?.id == oldInvoiceKey)

        await model.toggleLabel(design, on: oldInvoiceKey)
        #expect(model.labels(for: try #require(model.row(oldInvoiceKey))).map(\.name).contains("Design"))
        // Unrelated snapshot arrives; non-inbox openedRow must NOT lose its newly applied Design label.
        model.apply(sample.current)
        #expect(model.openedRow?.thread.labelIDs.contains(design.id) == true)
        #expect(model.labels(for: try #require(model.row(oldInvoiceKey))).map(\.name).contains("Design"))

        // 2. Surgical rollback when one of two concurrent/overlapping mutations fails preserves the other label.
        // Simulate an in-flight successful mutation on Design plus a failing mutation on Invoices on nadiaKey.
        model.selectUserLabel(nil)
        await model.toggleLabel(design, on: nadiaKey)
        #expect(model.labels(for: try #require(model.row(nadiaKey))).map(\.name) == ["Clients", "Design"])
        sample.changeFailure = "Temporary failure on Invoices"
        await model.toggleLabel(invoices, on: nadiaKey)
        // Design must remain intact while only Invoices rolled back.
        #expect(model.labels(for: try #require(model.row(nadiaKey))).map(\.name) == ["Clients", "Design"])
    }

    @Test func acceptSuggestedLabelAppliesOptimisticallyWithUndo() async throws {
        let (model, sample) = makeLabelAIModel()

        // Demo seeds Receipts with autoApply + aiRule and two unapplied suggestions on Nadia and Maren.
        let receipts = try #require(model.labels(forAccount: personalAccount).first { $0.name == "Receipts" })
        #expect(receipts.autoApply == true)
        #expect(receipts.aiRule == "Invoices, receipts, or billing statements")

        let nadiaRow = try #require(model.row(nadiaKey))
        let nadiaSuggestions = model.suggestedLabels(for: nadiaRow)
        #expect(nadiaSuggestions.count == 1)
        let (design, suggestion) = try #require(nadiaSuggestions.first)
        #expect(design.id == "Label_design")
        #expect(suggestion.confidence == 0.78)
        #expect(suggestion.autoApplied == false)

        // 1-click accept applies Design optimistically, clears the suggestion chip, and offers Undo.
        await model.acceptSuggestedLabel(design, on: nadiaKey)
        let afterAccept = try #require(model.row(nadiaKey))
        #expect(model.labels(for: afterAccept).map(\.name) == ["Clients", "Design"])
        #expect(model.suggestedLabels(for: afterAccept).isEmpty)
        let addToast = try #require(model.toasts.last { $0.text == "Added \"Design\"" })
        #expect(addToast.action == Verb.undo)

        // Reconciling with sample's updated snapshot preserves Design and keeps suggestion cleared.
        model.apply(sample.current)
        let synced = try #require(model.row(nadiaKey))
        #expect(model.labels(for: synced).map(\.name) == ["Clients", "Design"])
        #expect(model.suggestedLabels(for: synced).isEmpty)

        // Running Undo removes Design cleanly.
        model.runToastAction(addToast.id)
        #expect(await waitUntil {
            guard !model.inFlightLabelKeys.contains(nadiaKey), let row = model.row(nadiaKey) else { return false }
            return model.labels(for: row).map(\.name) == ["Clients"]
        })
    }

    @Test func dismissSuggestedLabelPersistsAndRollsBackOnFailure() async throws {
        let (model, sample) = makeLabelAIModel()
        let marenRow = try #require(model.row(marenKey))
        let (invoices, suggestion) = try #require(model.suggestedLabels(for: marenRow).first)
        #expect(invoices.id == "Label_invoices")
        #expect(suggestion.confidence == 0.64)

        // Service failure rolls back optimistic dismissal and surfaces an error toast.
        sample.changeFailure = "Could not persist dismissal"
        await model.dismissSuggestedLabel(invoices, on: marenKey)
        #expect(model.suggestedLabels(for: try #require(model.row(marenKey))).map(\.0.id) == ["Label_invoices"])
        #expect(model.toasts.contains { $0.text.contains("Could not persist dismissal") })

        // Clearing failure persists dismissal immediately and across subsequent snapshots.
        sample.changeFailure = nil
        await model.dismissSuggestedLabel(invoices, on: marenKey)
        #expect(model.suggestedLabels(for: try #require(model.row(marenKey))).isEmpty)
        model.apply(sample.current)
        #expect(model.suggestedLabels(for: try #require(model.row(marenKey))).isEmpty)
    }

    @Test func setLabelAIRuleUpdatesStateNormalizesRuleAndBlocksForbiddenLabels() async throws {
        let (model, sample) = makeLabelAIModel()
        let design = try #require(model.labels(forAccount: freelanceAccount).first { $0.name == "Design" })
        #expect(design.autoApply == false)
        #expect(design.aiRule == nil)

        // Enabling auto-apply with a noisy rule normalizes whitespace/newlines and updates optimistic + persisted state.
        let updated = try await model.setLabelAIRule(
            design,
            autoApply: true,
            aiRule: "  Figma   links,\n proofs, or brand visuals  "
        )
        #expect(updated.autoApply == true)
        #expect(updated.aiRule == "Figma links, proofs, or brand visuals")
        let optimistic = try #require(model.visibleLabels.first { $0.key == design.key })
        #expect(optimistic.autoApply == true)
        #expect(optimistic.aiRule == "Figma links, proofs, or brand visuals")

        model.apply(sample.current)
        let persisted = try #require(model.visibleLabels.first { $0.key == design.key })
        #expect(persisted.autoApply == true)
        #expect(persisted.aiRule == "Figma links, proofs, or brand visuals")

        // Turning auto-apply off with a blank rule clears aiRule back to nil.
        let cleared = try await model.setLabelAIRule(persisted, autoApply: false, aiRule: "   \n\t ")
        #expect(cleared.autoApply == false)
        #expect(cleared.aiRule == nil)

        // Safety guards block TRASH/SPAM/DRAFT and system labels unconditionally.
        let forbidden = MailLabel(id: "TRASH", accountID: freelanceAccount, name: "Trash")
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await model.setLabelAIRule(forbidden, autoApply: true, aiRule: "Delete everything")
        }
        let system = MailLabel(id: "INBOX", accountID: freelanceAccount, name: "Inbox")
        await #expect(throws: MailError.self) {
            _ = try await model.setLabelAIRule(system, autoApply: true, aiRule: nil)
        }
    }

    @Test func suggestionChipSurfaceMeetsWCAGAcrossAll20Themes() throws {
        for theme in Theme.all {
            for dark in [false, true] {
                for ic in [false, true] {
                    let ink = theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false })
                    let inksToCheck: [(String, MailInk, Color)] = ink.style.flood != nil
                        ? [("paper", ink, ink.paper), ("flood", ink.onFlood, ink.onFlood.ground.base)]
                        : [("paper", ink, ink.paper)]
                    for (surfaceName, currentInk, baseGround) in inksToCheck {
                        for swatch in MailLabelPalette.swatches {
                            let color = MailLabelColor.resolve(swatch.hex, ink: currentInk)
                            for hovering in [false, true] {
                                let chip = MailLabelColor.suggestionSurface(swatch: color, ink: currentInk, hovering: hovering)
                                let ground = chip.fill ?? baseGround
                                let ratio = Contrast.ratio(
                                    Contrast.RGBA(chip.foreground),
                                    on: Contrast.RGBA(ground),
                                    under: Contrast.RGBA(baseGround)
                                )
                                #expect(
                                    ratio >= 4.5,
                                    "\(theme.name) (\(dark ? "dark" : "light"), ic=\(ic), \(surfaceName), \(swatch.name), hover=\(hovering)): suggestion chip contrast \(String(format: "%.2f", ratio)):1 < 4.5"
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
