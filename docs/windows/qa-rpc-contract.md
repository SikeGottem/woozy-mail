# Audit 1: Swift <-> TypeScript 73-RPC Contract & Live Bridge Probe

- **Worktree:** `/Users/ethanwu/Developer/woozy-mail-windows-port` (branch `feat/windows-port`)
- **Binary Probed:** `.build/debug/WoozyMailBridge` (`--demo`, `--demo-scenario invites`, `--demo-scenario signedOut`)
- **Audited Swift Files:** `Sources/WoozyMailBridge/{BridgeServer.swift, MailHandlers.swift, CalendarTasksHandlers.swift, Protocol.swift, SettingsStore.swift, FlowLayoutSerializer.swift, DemoData.swift, Transport.swift}`
- **Audited TypeScript / Electron Files:** `windows/src/bridge/{client.ts, demoFallback.ts}`, `windows/src/types/models.ts`, `windows/src/state/AppContext.tsx`, `windows/electron/{bridgeHost.ts, ipcTypes.ts, preload.ts, main.ts, todoBarWindow.ts, windowsPlatform.ts}`, and all renderer `window.woozy` / RPC call sites.
- **Total RPCs Audited:** 75 (73 active methods + 2 safety-refused methods `mail.delete`, `mail.trash`)
- **Total Issues Found:** **26** (**7 Critical / P0**, **8 High / P1**, **8 Medium / P2**, **3 Low / P3**)

---

## 1. Executive Summary

Every single one of the 75 RPC methods in `BridgeServer.swift` exists in `windows/src/bridge/client.ts` (75/75) and `windows/src/bridge/demoFallback.ts` (73 switch cases + 2 pre-switch safety guards). All 55 `Preferences` keys and defaults match 1:1 between Swift `SettingsStore` and TS `DEFAULT_PREFERENCES`, all 23 numeric RPC error codes match 1:1, all timestamps use canonical ISO-8601 UTC (`YYYY-MM-DDTHH:mm:ss.sssZ`), and `mail.delete` / `mail.trash` are strictly refused (`-32022 SAFETY_VIOLATION`) on both sides.

However, **live probing the real compiled Swift `WoozyMailBridge --demo` binary with the exact parameter shapes sent by `windows/src/bridge/client.ts`** uncovered **7 Critical (P0)** contract mismatches that break core flows or crash the renderer when Electron connects to the real Swift binary (hidden previously because browser/unit tests ran against `DemoBridgeAdapter`):

1. **`projects.flowLayout` crashes `ProjectTreeView.tsx` with `TypeError`:** Swift `FlowLayoutSerializer.swift` omits `cards`, `doneCount`, `canStartCount`, `FlowCard.column`, `FlowNode.waitingText`, `geometry.frames`, `geometry.levelStart`, `geometry.levelEnd`, and `geometry.passes`. In Electron mode, `ProjectTreeView` adopts Swift's response and immediately throws on `geometry.frames[cardId]`, `layout.cards.length`, and `geometry.levelEnd[0]`.
2. **`mail.composeDraft` always fails with `-32602 INVALID_PARAMS`:** TS sends `{ to: string, subject?, instruction }` and expects `{ subject, body }`; Swift requires `direction` (not `instruction`), parses `to` as `string[]`, and returns `{ draft }`.
3. **`mail.setSenderRule` always fails with `-32602 INVALID_PARAMS`:** TS sends `{ email, rule }`; Swift requires `address`.
4. **`mail.makeTask` fails from CommandBar (`-32602`) & contradicts `CONTRACT.md` deadline rules:** `CommandBar.tsx:368` omits `title`, which Swift requires; `ReadingPane.tsx:1702` passes `dueDate`, which Swift ignores in favor of `includeDeadline` + `brief.deadline` (while `demoFallback.ts` accepts arbitrary `dueDate`).
5. **Electron `contextBridge` strips `.code` and `.data` from rejected `Error` instances in `preload.ts`:** Throwing `new Error()` with custom properties across `contextIsolation: true` loses `code` and `data`, silently collapsing `SEND_UNKNOWN_MAY_HAVE_SENT` (`-32011`), `MISSING_ATTACHMENT_CHECK` (`-32013`), `GUESSED_SERVERS_UNCONFIRMED` (`-32017`), `STEP_MOVE_REFUSED` (`-32019`), and `SAFETY_VIOLATION` (`-32022`) into `-32603 INTERNAL_ERROR`.
6. **`tasks.updated` push notification wipes all completed tasks from `AppContext.allTasks`:** `AppContext` bootstraps with `tasks.snapshot({ includeDone: true })` (46 demo tasks), but `BridgeServer.emitTasksUpdated` (and `demoFallback.ts`) calls `tasks.snapshot` with `includeDone: false` (34 tasks), and `AppContext` overwrites `setAllTasks(ev.tasks.all)`.
7. **`BridgeHost.start()` / `BridgeClient.connect()` startup race strands Electron in `DemoBridgeAdapter`:** `main.ts:951` starts `BridgeHost` unawaited in parallel with `createMainWindow()`, `BridgeHost.call()` rejects immediately while starting/restarting (`-32003`), and `BridgeClient.connect()` permanently falls back to `demo` on the first failure without retrying or listening to `bridge.status`.

---

## 2. Complete 75-RPC Live Probe Matrix

All calls below were executed live against `/Users/ethanwu/Developer/woozy-mail-windows-port/.build/debug/WoozyMailBridge --demo` (plus `--demo-scenario invites` and `--demo-scenario signedOut`) using the exact parameter shapes from `windows/src/bridge/client.ts`.

| # | RPC Method | Live Probe (Exact TS Params) | Params Match | Response Match | Push Emitted | Issue Refs |
|---|---|---|---|---|---|---|
| 1 | `system.hello` | PASS | Yes | Yes | — | #7 (race) |
| 2 | `system.status` | PASS | Yes | Yes (undercounts `accountCount`) | — | #8 |
| 3 | `system.ping` | PASS | Yes | Yes | — | — |
| 4 | `home.snapshot` | PASS | Yes | Shape OK; wrong field values | — | #23 |
| 5 | `mail.snapshot` | PASS | Yes | Yes | — | — |
| 6 | `mail.refresh` | PASS | Yes | Yes | `mail.updated` | — |
| 7 | `mail.thread` | PASS | `blockTrackers` ignored | Optional html counters omitted; stale `row` after `readNow` | — | #14, #16 |
| 8 | `mail.search` | PASS | Yes | Yes | `mail.searchBatch` (if `progressive`) | #18 |
| 9 | `mail.archive` | PASS | Yes | Yes | `mail.updated` | — |
| 10 | `mail.unarchive` | PASS | Yes | Yes | `mail.updated` | — |
| 11 | `mail.markRead` | PASS | Yes | Yes | `mail.updated` | — |
| 12 | `mail.markUnread` | PASS | Yes | Yes | `mail.updated` | — |
| 13 | `mail.setStarred` | PASS | Yes | Yes | `mail.updated` | — |
| 14 | `mail.snooze` | PASS | Yes | Yes | `mail.updated` | — |
| 15 | `mail.unsnooze` | PASS | Yes | Yes | `mail.updated` | — |
| 16 | `mail.markHandled` | PASS | Yes | Yes | `mail.updated` | — |
| 17 | `mail.draftReply` | PASS | Yes | Yes | — | — |
| 18 | `mail.adjustDraft` | PASS | Yes | Yes | — | — |
| 19 | `mail.composeDraft` | **FAIL (`-32602`)** | **NO (`direction` vs `instruction`, `to` array vs string)** | **NO (`{ draft }` vs `{ subject, body }`)** | — | **#2** |
| 20 | `mail.sendReply` | PASS | Yes | Yes | `mail.updated` | #5 |
| 21 | `mail.sendNew` | PASS | Yes | `messageId` always `""` | `mail.updated` | #26 |
| 22 | `mail.attachment` | PASS | Yes | Yes | — | — |
| 23 | `mail.makeTask` | **FAIL (`-32602` if `title` omitted)** | **NO (`title` required; `dueDate` ignored; `priority`/`includeDeadline` missing in TS)** | Yes | `mail.updated` | **#4** |
| 24 | `mail.completeTask` | PASS | Yes | **NO (missing `changeId`, extra `threadKey`)** | `mail.updated` | #17 |
| 25 | `mail.undoTask` | PASS | Yes | Extra `threadKey` | `mail.updated` | #17 |
| 26 | `mail.setFollowUp` | PASS | Yes | Yes | `mail.updated` | — |
| 27 | `mail.clearFollowUp` | PASS | Yes | Extra `threadKey` | `mail.updated` | #17 |
| 28 | `mail.setSenderRule` | **FAIL (`-32602`)** | **NO (`address` vs `email`)** | Extra `address`, `rule` | `mail.updated` | **#3**, #17 |
| 29 | `mail.scheduled.list` | PASS | Yes | Yes | — | — |
| 30 | `mail.scheduled.create` | PASS | Yes | Yes | `mail.updated`, `status.changed` | #8 |
| 31 | `mail.scheduled.update` | PASS | Yes | Yes | `mail.updated`, `status.changed` | #8 |
| 32 | `mail.scheduled.cancel` | PASS | Yes | Yes | `mail.updated`, `status.changed` | #8 |
| 33 | `mail.drafts.list` | PASS | Yes | Yes | — | — |
| 34 | `mail.drafts.save` | **FAIL (`-32602` on `newEmail: null`)** | **NO (`newEmail: null` rejected)** | Yes | — | #13 |
| 35 | `mail.drafts.delete` | PASS | Yes | Yes | — | — |
| 36 | `mail.delete` | REFUSED (`-32022`) | Safety guard OK | Safety guard OK | — | Verified |
| 37 | `mail.trash` | REFUSED (`-32022`) | Safety guard OK | Safety guard OK | — | Verified |
| 38 | `accounts.list` | PASS | Yes | Yes | — | — |
| 39 | `accounts.updateMeta` | PASS | Yes | Yes | `mail.updated` | #8 |
| 40 | `accounts.addGmail` | PASS | Yes | Yes | `mail.updated` (drops 0-thread acct), `accounts.gmailProgress` (live) | #8, #18 |
| 41 | `accounts.outlookDeviceStart` | PASS | Yes | Yes | — | — |
| 42 | `accounts.outlookDevicePoll` | PASS | Yes | Yes | `mail.updated` | #8 |
| 43 | `accounts.testImap` | PASS | Yes | Yes | — | #5 |
| 44 | `accounts.addImap` | PASS | Yes | Yes | `mail.updated` | #8 |
| 45 | `accounts.remove` | PASS | Yes | Yes | `mail.updated` | #8 |
| 46 | `calendar.snapshot` | PASS | Yes | Yes (demo IDs differ from `DEFAULT_CALENDAR_SETS`) | — | #22 |
| 47 | `calendar.refresh` | PASS | Yes | Yes | `calendar.updated` | — |
| 48 | `calendar.createEvent` | PASS | `accountEmail` ignored | Yes | `calendar.updated` | #21 |
| 49 | `calendar.updateEvent` | PASS | Yes | Yes | `calendar.updated` | — |
| 50 | `calendar.deleteEvent` | PASS | Yes | Yes | `calendar.updated` | — |
| 51 | `calendar.freeTimes` | PASS | Yes | Yes | — | — |
| 52 | `calendar.respondInvite` | PASS (`eventId`) / FAIL (`""`, demo `threadKey`) | Empty `""` rejected | Yes | `calendar.updated` (+ `mail.updated`) | #16, #21 |
| 53 | `tasks.snapshot` | PASS | Yes | Yes | — | #6 |
| 54 | `tasks.add` | PASS | `estimatedMinutes`, `threadKey` ignored | Yes | `tasks.updated` | #6, #15 |
| 55 | `tasks.complete` | PASS | Yes | Yes | `tasks.updated` | #6 |
| 56 | `tasks.uncomplete` | PASS (demo) | `changeId` missing in TS (breaks live `woozyctl`) | **NO (`{ ok, task }` vs `{ ok, taskId }`; stub `task` in live)** | `tasks.updated` | #6, #11 |
| 57 | `tasks.update` | PASS (demo) | `recurring` ignored (+ live fields ignored) | Extra `ok` (stub `task` in live) | `tasks.updated` | #6, #15 |
| 58 | `tasks.delete` | PASS (demo) | Fails in live without `changeId` | **NO (`deleted`+`mode` vs `archived`)** | `tasks.updated` | #6, #10 |
| 59 | `tasks.undo` | PASS | Yes | Yes | `tasks.updated` | #6 |
| 60 | `tasks.parseQuickAdd` | PASS | Yes | Yes | — | — |
| 61 | `tasks.sticky.get` | PASS | Yes | Yes | — | — |
| 62 | `tasks.sticky.save` | PASS | Yes | Yes | `tasks.updated` (task scope) | #6 |
| 63 | `projects.snapshot` | PASS | Yes | Yes | — | — |
| 64 | `projects.flowLayout` | PASS | Yes | **NO — CRASHES `ProjectTreeView.tsx`** | — | **#1** |
| 65 | `projects.create` | PASS | Yes | Yes | `tasks.updated` | #6 |
| 66 | `projects.addStep` | PASS | TS requires `projectId` (Swift allows `null`) | Yes | `tasks.updated` | #6, #26 |
| 67 | `projects.updateStep` | PASS | `priority` ignored | Yes (stub if not found) | `tasks.updated` | #6, #15 |
| 68 | `projects.moveStep` | PASS | Yes | Yes | `tasks.updated` | #5, #6 |
| 69 | `projects.setStepLabel` | PASS | Yes | Yes | `tasks.updated` | #6 |
| 70 | `projects.setStepDue` | PASS | `clearTime` ignored | `dueTime` always hardcoded `null` | `tasks.updated` | #6, #15 |
| 71 | `settings.get` | PASS | Yes | Partial `preferences` when `tab` set; `ui.homeShown: false` | — | #9, #20 |
| 72 | `settings.update` | PASS | Yes | Yes | — | — |
| 73 | `settings.resetTab` | PASS | Yes | Yes | — | — |
| 74 | `profile.get` | PASS | Yes | Yes | — | — |
| 75 | `profile.save` | PASS | Yes | Yes | — | — |

---

## 3. Detailed Mismatch Catalogue (All 26 Issues)

### Critical (P0)

#### Issue #1 — `projects.flowLayout` omits fields required by `FlowLayoutResult` / `FlowGeometryData`, crashing `ProjectTreeView.tsx`
- **Severity:** Critical (P0)
- **Files:**
  - `Sources/WoozyMailBridge/FlowLayoutSerializer.swift:24-177`
  - `windows/src/types/models.ts:645-739`
  - `windows/src/screens/tasks/ProjectTreeView.tsx:318-375, 417-418, 530, 546-555, 615, 918-919, 1087-1088, 1205`
- **Actual Swift JSON (`projects.flowLayout` for Project #4):**
  ```json
  {
    "projectId": 4,
    "axis": "horizontal",
    "goalId": 44,
    "columns": [{ "index": 0, "cards": [{ "id": "outside-52", "kind": "outside", "stepIds": [], "label": null, "standing": "waiting", "hasInput": false, "hasOutput": true, "inputDone": true, "isDone": false, "outside": { "id": 52, "title": "Renew the library card", "projectName": null, "done": false } }] }],
    "nodes": [{ "stepId": 40, "cardId": "step-40", "column": 1, "row": 0, "standing": "done", "isGoal": false, "waitingOnNames": [], "isExternal": false }],
    "links": [...],
    "outsideStubs": [...],
    "readingOrder": [...],
    "whereItsAt": "...",
    "geometry": {
      "width": 1200,
      "height": 420,
      "cardWidth": 240,
      "cardRects": { "step-41": { "x": 656, "y": 40, "width": 240, "height": 74 } },
      "linkPaths": [{ "id": "step-40>step-41", "from": "step-40", "to": "step-41", "done": true, "isGhost": false, "points": [{ "x": 588, "y": 62 }, { "x": 656, "y": 62 }] }]
    }
  }
  ```
- **Expected TS Shape (`models.ts:645-739`):**
  - Top-level `FlowLayoutResult` requires `cards: FlowCard[]`, `doneCount: number`, `canStartCount: number` (all **missing**).
  - `FlowCard` requires `column: number` ( **missing** on every card in `columns[].cards[]`).
  - `FlowNode` requires `waitingText: string | null` (**missing**; `ProjectTreeView.tsx:1205` reads `openNode.waitingText`).
  - `FlowGeometryData` requires `frames: Record<string, FlowNodeFrame>` (with `cardId`, `x`, `y`, `width`, `height`, `inPort`, `outPort`), `passes: Record<string, Record<number, number>>`, `levelStart: number[]`, `levelEnd: number[]` (all **missing** — Swift only emits `cardRects`).
- **Runtime Impact:** When `isElectronBridge === true`, `ProjectTreeView.tsx:318-357` fetches `projects.flowLayout`, sees non-null `res.geometry`, sets `bridgeLayout = res`, and immediately throws `TypeError: Cannot read properties of undefined` at lines 371 (`geometry.frames`), 530 (`layout.cards.length`), 615 (`geometry.levelEnd[0]`), 918 (`layout.cards.map`), and 919 (`geometry.frames[card.id]`).
- **Fix Side:** **Both** — Extend `FlowLayoutSerializer.swift` to emit `cards`, `doneCount`, `canStartCount`, `card.column`, `node.waitingText`, and `geometry.{frames, passes, levelStart, levelEnd}`; AND add defensive validation/normalization in `ProjectTreeView.tsx` before replacing `localLayout` with `bridgeLayout`.

#### Issue #2 — `mail.composeDraft` parameter names/types and response keys are completely mismatched
- **Severity:** Critical (P0)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:371-381`
  - `windows/src/bridge/client.ts:404-405`
  - `windows/src/state/AppContext.tsx:1770-1792`
  - `windows/src/bridge/demoFallback.ts:1082-1100`
- **Actual Swift Contract:**
  - Expects `{ "to": string[], "subject"?: string, "direction": string }` (`direction` is **required**, `to` is parsed via `stringArrayValue`).
  - Returns `{ "draft": string }`.
  - Live probe with exact `client.ts` params `{ to: "nadia@juniperskin.example", subject: "Hello", instruction: "Ask about Tuesday" }` returned:
    ```json
    {"code": -32602, "message": "Missing or invalid string parameter 'direction'.", "data": {"errorType": "INVALID_PARAMS"}}
    ```
- **Expected TS Shape:**
  - `client.ts:404` sends `{ to: string; subject?: string; instruction: string }` and expects `{ subject: string; body: string }`.
  - `AppContext.tsx:1778-1783` assigns `subject: prev.subject || res.subject` and `body: res.body` (which would become `undefined` against Swift's `{ draft }`!).
- **Fix Side:** **Both** — Canonicalize on `{ to: string[], subject?: string, direction: string } -> { draft: string }` in `client.ts`, `AppContext.tsx` (splitting `composeDraft.to` into `string[]` and assigning `body: res.draft`), and `demoFallback.ts`; optionally accept `instruction` as a fallback alias for `direction` and single-string `to` in `MailHandlers.swift`.

#### Issue #3 — `mail.setSenderRule` parameter name mismatch (`address` vs `email`)
- **Severity:** Critical (P0)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:661-677`
  - `windows/src/bridge/client.ts:453-454`
  - `windows/src/bridge/demoFallback.ts:1396-1411`
- **Actual Swift Contract:**
  - `MailHandlers.swift:662`: `let address = try RPCParams.requiredString("address", in: params).lowercased()`.
  - Live probe with exact `client.ts` params `{ email: "nadia@juniperskin.example", rule: "show" }` returned:
    ```json
    {"code": -32602, "message": "Missing or invalid string parameter 'address'.", "data": {"errorType": "INVALID_PARAMS"}}
    ```
  - Success response: `{"ok": true, "address": "nadia@juniperskin.example", "rule": "show"}`.
- **Expected TS Shape:** `client.ts:454` sends `{ email, rule }` and expects `{ ok: true }`.
- **Fix Side:** **Both** — Update `client.ts` and `demoFallback.ts` to use `{ address, rule }` (matching Swift & `audit-bridge-protocol.md`), and accept `"email"` fallback in `MailHandlers.swift` for resilience.

#### Issue #4 — `mail.makeTask` requires `title` in Swift (omitted by `CommandBar.tsx`) and disagrees on deadline/priority params
- **Severity:** Critical (P0)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:602-619`
  - `windows/src/bridge/client.ts:440-445`
  - `windows/src/state/AppContext.tsx:1445-1466`
  - `windows/src/screens/command/CommandBar.tsx:368`
  - `windows/src/screens/mail/ReadingPane.tsx:1702`
  - `windows/src/bridge/demoFallback.ts:1310-1348`
- **Actual Swift Contract:**
  - Requires `title: String` (non-empty). Accepts `project?: String`, `priority?: TaskPriority`, `includeDeadline?: Bool` (default `true`). Ignores `dueDate` (strictly uses `row?.brief?.deadline` per `CONTRACT.md`).
  - Live probe with `{ threadKey: "studio@woozy.example/nadia" }` (exact call made by `CommandBar.tsx:368`) returned:
    ```json
    {"code": -32602, "message": "Missing or invalid string parameter 'title'.", "data": {"errorType": "INVALID_PARAMS"}}
    ```
- **Expected TS Shape:** `client.ts:440` types `{ threadKey: string; title?: string; project?: string | null; dueDate?: string | null }`. `ReadingPane.tsx:1702` passes `dueDate` (which Swift silently ignores, so unchecking/clearing the deadline still sends `includeDeadline` default `true` and attaches `brief.deadline`!). Conversely, `demoFallback.ts:1324-1327` accepts arbitrary `params.dueDate`, violating `CONTRACT.md`.
- **Fix Side:** **Both** — In `MailHandlers.swift`, default missing `title` to `row?.brief?.task.title ?? row?.thread.subject`; in `client.ts`, `AppContext.tsx`, `ReadingPane.tsx`, and `demoFallback.ts`, replace arbitrary `dueDate` with `includeDeadline?: boolean` and `priority?: TaskPriority` so both live and demo modes obey `CONTRACT.md`.

#### Issue #5 — Electron `preload.ts` throws `Error` with custom `.code`/`.data` across `contextBridge`, stripping domain error codes & safety payloads
- **Severity:** Critical (P0 — Safety/Security impact)
- **Files:**
  - `windows/electron/preload.ts:24-68`
  - `windows/src/bridge/client.ts:83-100`
  - `windows/src/state/AppContext.tsx:1667-1680`
  - `windows/src/screens/compose/ScheduledListView.tsx:327`
  - `windows/src/screens/accounts/MailAccountsPanel.tsx:1635`
- **Actual Behavior:** `preload.ts:61` constructs `const err = new Error(message); err.code = code; err.data = data; throw err;` inside an `async` function exposed via `contextBridge.exposeInMainWorld('woozy', woozyApi)` under `contextIsolation: true, sandbox: true`. Electron's `contextBridge` clones rejected `Error` instances across contexts by copying only `message`/`name`/`stack`, dropping custom `.code` and `.data` properties.
- **Expected Behavior:** `client.ts:87` expects `typeof obj.code === 'number'` and `obj.data` so `BridgeRpcError` preserves:
  - `-32011 SEND_UNKNOWN_MAY_HAVE_SENT` + `{ mayHaveSent: true }` (`AppContext.tsx:1669`, `ScheduledListView.tsx:327` — prevents double-sending per `CONTRACT.md`)
  - `-32013 MISSING_ATTACHMENT_CHECK`
  - `-32017 GUESSED_SERVERS_UNCONFIRMED` + `{ resolvedImap, resolvedSmtp }` (`MailAccountsPanel.tsx:1635` — `SECURITY.md`)
  - `-32019 STEP_MOVE_REFUSED` + `{ reason }`
  - `-32022 SAFETY_VIOLATION`
- **Fix Side:** **TS (Electron preload + client)** — Reject with a plain structured-cloneable object `{ code, message, data }` (or return `RpcIpcEnvelope<T>` directly to `BridgeClient`) and instantiate `BridgeRpcError` in the renderer inside `client.ts`.

#### Issue #6 — `tasks.updated` push notification defaults to `includeDone: false`, wiping all completed tasks from `AppContext.allTasks`
- **Severity:** Critical (P0)
- **Files:**
  - `Sources/WoozyMailBridge/BridgeServer.swift:602-615`
  - `windows/src/bridge/demoFallback.ts:2315-2325`
  - `windows/src/state/AppContext.tsx:850, 915-919`
- **Actual Swift/Fallback Output (Live Probe):**
  - Bootstrap `tasks.snapshot({ includeDone: true })` returns `all.length = 46` (33 open + 13 done).
  - After `tasks.add`, `tasks.updated` emits `params.tasks.all.length = 34` (0 done tasks), because `BridgeServer.swift:603` calls `handleTasksSnapshot([:])` (`includeDone` defaults to `false`). `demoFallback.ts:2316` has the exact same bug (`buildTasksSnapshot(false, null)`).
  - `AppContext.tsx:917` blindly executes `setAllTasks(ev.tasks.all)`, erasing all completed tasks after the first task or project edit (breaking Board/Table "Show done" and TodoBar "Done today").
- **Fix Side:** **Both** — Emit `handleTasksSnapshot(["includeDone": .bool(true)])` in `BridgeServer.swift:603` and `buildTasksSnapshot(true, null)` in `demoFallback.ts:2316` (or reconcile done tasks in `AppContext.tsx`).

#### Issue #7 — Unawaited `BridgeHost.start()` races with `BridgeClient.connect()`, permanently stranding Electron in `DemoBridgeAdapter`
- **Severity:** Critical (P0)
- **Files:**
  - `windows/electron/main.ts:950-952`
  - `windows/electron/bridgeHost.ts:265-430, 458-465`
  - `windows/src/bridge/client.ts:130, 230-277`
- **Actual Behavior:**
  - `main.ts:951` runs `void bridgeHost.start()` without awaiting before `createMainWindow()`.
  - `bridgeHost.call()` immediately rejects with `-32003 STORE_UNAVAILABLE ("WoozyMailBridge process is not running.")` whenever `this.child` is null (before spawn completes or during the `500–4500ms` crash auto-restart delay).
  - `client.ts:130` sets `handshakeTimeoutMs = 2500` (4× shorter than `BridgeHost.helloTimeoutMs = 10_000`), catches any single error on `system.hello` with zero retries, switches `this.activeMode = 'demo'`, and never reconnects even after `BridgeHost` emits `bridge.status: ready`.
- **Fix Side:** **TS (`bridgeHost.ts` + `client.ts`)** — In `BridgeHost`, await an in-flight `startPromise` inside `call()` when `state === 'starting'`; in `BridgeClient`, use `preferredMode: 'electron'` or retry handshake when `window.woozy?.isElectron` is true, and align timeout to `>= 10_000ms`.

---

### High (P1)

#### Issue #8 — `mail.updated` drops zero-thread accounts, `system.status.accountCount` undercounts, and `AppContext` ignores `scheduled`/`accounts` push reasons
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/BridgeServer.swift:573-588, 782`
  - `Sources/WoozyMailBridge/MailHandlers.swift:46-52`
  - `windows/src/state/AppContext.tsx:907-909`
- **Live Probe Evidence:**
  - After `accounts.addGmail({ email: "zero-threads@woozy.example", label: "Zero", colorIndex: 5 })`:
    - `mail.snapshot` returned **5** accounts (including `zero-threads@woozy.example`).
    - `mail.updated` push notification returned only **4** accounts (`zero-threads@woozy.example` dropped!) because `BridgeServer.swift:576` passes `accounts: nil`, falling back to `(latestMailSnapshot.rows + latestMailSnapshot.snoozed).map(\.account)`.
    - `system.status` returned `accountCount: 4` because `BridgeServer.swift:782` counts `Set(latestMailSnapshot.rows.map(\.account.id))` (excluding both 0-thread and snoozed-only accounts).
  - Additionally, `AppContext.tsx:907-909` only runs `applyMailSnapshot(ev.snapshot)` on `mail.updated` and never refreshes `scheduledSends` on `reason === 'scheduled'` (so scheduled sends executed/failed by Swift's 30s background clock never update in UI) or `accountsMeta` on `reason === 'accounts'`.
- **Fix Side:** **Both** — Make `emitMailUpdatedNow` pass `await mailService?.accounts()` (async) and cache full visible account list for `buildStatusPayload().accountCount`; in `AppContext.tsx`, refresh `scheduledList()` when `ev.reason === 'scheduled'` and `accounts.list()` when `ev.reason === 'accounts'`.

#### Issue #9 — `settings.get` defaults `ui.homeShown` to `false` in Swift vs `true` in TS, hiding Home nav while `opensOn` is `"home"`
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/SettingsStore.swift:563`
  - `windows/src/state/AppContext.tsx:155, 880-886`
  - `windows/src/bridge/demoFallback.ts:323`
  - `windows/src/screens/shell/NavRail.tsx:405`
  - `windows/src/screens/shell/TitleBar.tsx:244`
  - `windows/src/screens/settings/SettingsTabs.tsx:132`
  - `windows/src/App.tsx:431`
- **Live Probe Evidence:**
  ```json
  "preferences": { "opensOn": "home", ... },
  "ui": { "homeShown": false, "homeWallpaper": true, "calendarHidden": [], "treeDirections": {} }
  ```
- **Runtime Impact:** On launch against Swift `WoozyMailBridge`, `AppContext` sets `activePlace = 'home'` while `uiSettings.homeShown = false`, hiding the Home button in `NavRail` & `TitleBar`, disabling `Ctrl+0`, and removing `"Home"` from the Settings "Opens on" picker.
- **Fix Side:** **Swift** — Change `SettingsStore.swift:563` default to `var homeShown: Bool = true` (matching `opensOn = "home"` and TS defaults).

#### Issue #10 — `tasks.delete` (`softArchive`) response key mismatch (`deleted`+`mode` vs `archived`) & live backend failure without `changeId`
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:613-638`
  - `windows/src/bridge/client.ts:621-625`
  - `windows/src/bridge/demoFallback.ts:2455-2479`
- **Actual Swift JSON (Live Probe):**
  ```json
  { "deleted": true, "mode": "softArchived", "taskId": 88, "changeId": "demo-chg-5" }
  ```
- **Expected TS Shape (`client.ts:622`):**
  ```ts
  { archived: true; taskId: number; changeId: string | null }
  ```
- **Additional Live Backend Bug:** In non-demo SQLite/woozyctl mode (`CalendarTasksHandlers.swift:637`), passing `{ taskId, confirmSoftArchive: true }` without `changeId` always throws `-32003 STORE_UNAVAILABLE`.
- **Fix Side:** **Both** — Align TS `client.ts` & `demoFallback.ts` to `{ deleted: true; mode: 'undoneCreate' | 'softArchived'; taskId: number; changeId: string | null }`, and implement soft-archive (`status = skipped`) on `DatabaseProjects` in Swift live mode.

#### Issue #11 — `tasks.uncomplete` response mismatch (`{ ok, task }` vs `{ ok, taskId }`), missing `changeId` param in TS, and live stub `task`
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:525-565`
  - `windows/src/bridge/client.ts:607-608`
  - `windows/src/bridge/demoFallback.ts:2415-2428`
- **Actual Swift JSON (Live Probe):**
  ```json
  { "ok": true, "task": { "id": 88, "title": "Est test", "status": "todo", ... } }
  ```
  (In live SQLite/woozyctl mode lines 552/564: `{ "ok": true, "task": { "id": 88, "status": "todo" } }` — missing 15 `TodoTask` fields; and in live `woozyctl` mode line 543, throws `-32020 UNDO_CONFLICT` if `changeId` is omitted.)
- **Expected TS Shape (`client.ts:607-608`):** sends `{ taskId }` only (cannot pass `changeId`), expects `{ ok: true; taskId: number }` (no `task` key; Swift omits top-level `taskId`).
- **Fix Side:** **Both** — Add top-level `"taskId": .int(taskId)` and full `TodoTask` hydration in Swift; add optional `changeId?: string | null` and `task?: TodoTask` to `client.ts` & `demoFallback.ts`.

#### Issue #12 — `TodoBarWindowManager.broadcastState()` never sends `woozy:todobar:state-changed` to `mainWindow`
- **Severity:** High (P1)
- **Files:**
  - `windows/electron/todoBarWindow.ts:522-527`
  - `windows/electron/main.ts:939-945`
  - `windows/src/screens/shell/NavRail.tsx:317`
  - `windows/src/screens/settings/SettingsTabs.tsx:113`
- **Actual Behavior:** `broadcastState()` sends `IPC_CHANNELS.TODOBAR_STATE_CHANGED` only to `this.win` (the To-Do Bar window). Both `NavRail.tsx:317` and `SettingsTabs.tsx:113` run inside `mainWindow` and subscribe to `window.woozy.todoBar.onStateChange(...)`, so they never learn when the To-Do Bar is toggled via `Alt+Space`, System Tray, or `CommandBar.tsx:246`.
- **Fix Side:** **TS (Electron `todoBarWindow.ts` + `main.ts`)** — Add an `onStateChange?: (state: TodoBarState) => void` hook on `TodoBarWindowManager` and forward `IPC_CHANNELS.TODOBAR_STATE_CHANGED` to `mainWindow.webContents` in `main.ts`.

#### Issue #13 — `mail.drafts.save` rejects `newEmail: null` though `client.ts` explicitly types `ComposeNewEmailDraft | null`
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:890-908`
  - `windows/src/bridge/client.ts:492-493`
  - `windows/src/bridge/demoFallback.ts:1593-1598`
- **Live Probe Result:** `{ kind: "newEmail", newEmail: null }` fails on Swift with `-32602 INVALID_PARAMS: Missing 'newEmail' object.`, whereas `demoFallback.ts:1594` clears `this.savedDrafts.newEmail = null` and returns `{ saved: true }`.
- **Fix Side:** **Both** — In Swift, if `params["newEmail"]?.isNull == true`, call `try settings.deleteNewEmailDraft()` and return `{"saved": true}`; and tighten `client.ts:492` or route null to `draftsDeleteNewEmail`.

#### Issue #14 — `mail.thread` returns stale `row` before `readNow()` finishes and ignores `blockTrackers` / omits HTML tracker counts
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:115-171`
  - `windows/src/bridge/client.ts:359-362`
  - `windows/src/types/models.ts:312-319`
  - `windows/src/screens/mail/EmailHtmlFrame.tsx:212-266`
- **Actual Swift Behavior:**
  1. Line 122 captures `let row = await findRow(threadKey: threadKey)`. Line 125–127 runs `await service.readNow(threadKey: threadKey)` when `readBriefIfMissing && row.brief == nil`. Line 167 serializes the **old** `row` value (still `brief: null`) instead of re-fetching `findRow(threadKey: threadKey)`.
  2. Line 115–149 never reads `params["blockTrackers"]` sent by `AppContext.tsx:1063`, and emits only `{ isDesigned, hasWebPictures, hidesQuotes, sanitizedHtml }` (omitting optional `trackersBlocked` and `blockedImageCount`). `EmailHtmlFrame.tsx:212-266` currently mitigates this by running a local JS tracker/image pass over `sanitizedHtml`.
- **Fix Side:** **Swift** — Re-fetch `let freshRow = await findRow(threadKey: threadKey) ?? row` after `readNow`, respect `blockTrackers`, and emit `trackersBlocked`/`blockedImageCount`.

#### Issue #15 — Silently ignored parameters & live-mode stub returns across Tasks and Projects mutations
- **Severity:** High (P1)
- **Files:**
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:450-507, 567-611, 881-943, 995-1025`
  - `Sources/WoozyMailBridge/DemoData.swift:1252-1320`
  - `windows/src/bridge/client.ts:586-620, 681-713`
- **Live Probe Evidence:**
  - **`tasks.add`**: TS sends `estimatedMinutes` & `threadKey`. Live probe sent `estimatedMinutes: 45` -> Swift returned `"estimatedMinutes": null` (`CalendarTasksHandlers.swift:450` never reads either field).
  - **`tasks.update`**: TS sends `recurring` (and expects `{ task: TodoTask }`). Live probe sent `recurring: "daily"` -> Swift returned `"recurring": "weekly"` unchanged (`CalendarTasksHandlers.swift:567` never reads `recurring`) and returned extra `"ok": true`. In live SQLite/woozyctl mode (`lines 599-610`), Swift also ignores `priority`, `dueTime`, `section`, `description`, `recurring`, and returns a broken stub `{"ok": true, "task": {"id": taskId}}`.
  - **`projects.updateStep`**: TS sends `priority`. Live probe sent `priority: "critical"` on step #5 -> Swift returned `"priority": "medium"` unchanged (`CalendarTasksHandlers.swift:881` never reads `priority`). Fallback on line 941 returns stub `{"id": stepId}`.
  - **`projects.setStepDue`**: TS sends `clearTime` and expects `dueTime: string | null`. Live probe sent `{ stepId: 5, text: "tomorrow 3pm" }` -> Swift returned `{ "ok": true, "stepId": 5, "dueDate": "2026-12-12", "dueTime": null }` (`CalendarTasksHandlers.swift:1001-1024` never persists `parsed.dueTime`, ignores `clearTime`, and hardcodes `"dueTime": .null`).
- **Fix Side:** **Swift** — Wire `estimatedMinutes`, `recurring`, `priority`, `dueTime`/`clearTime` in `CalendarTasksHandlers.swift` & `DemoData.swift`, and return complete `TodoTask`/`ProjectStep` payloads in live mode. Also align `client.ts:620` return type `{ ok?: true; task: TodoTask }` and remove unused `threadKey` (or wire it).

---

### Medium (P2)

#### Issue #16 — `Invitation.myAnswer` and `InvitationAttendee.answer` TS types omit `'needsAction'` emitted by Swift
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/Protocol.swift:747, 753`
  - `Sources/WoozyMailCalendar/Invitation.swift:6-7`
  - `windows/src/types/models.ts:321-344`
- **Actual Swift JSON (Live Probe on `--demo-scenario invites`):**
  ```json
  "attendees": [{ "name": "Alex Chen", "email": "studio@woozy.example", "displayName": "Alex Chen", "answer": "needsAction" }],
  "myAnswer": "needsAction"
  ```
- **Expected TS Shape (`models.ts:321,327,343`):** `InviteAnswer = 'accepted' | 'tentative' | 'declined'` (missing `'needsAction'`).
- **Fix Side:** **TS** — Use `EventResponseStatus | null` (which includes `'needsAction'`) for `InvitationAttendee.answer` and `Invitation.myAnswer` in `models.ts`.

#### Issue #17 — `mail.completeTask` missing `changeId`, plus undeclared extra keys on `mail.undoTask`, `mail.clearFollowUp`, `mail.setSenderRule`
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:621-637, 652-677`
  - `windows/src/bridge/client.ts:446-454`
  - `windows/src/bridge/demoFallback.ts:1350-1374, 1390-1411`
- **Live Probe Diffs:**
  - `mail.completeTask`: Swift returns `{"ok": true, "threadKey": "..."}`; `client.ts:447` expects `{ ok: true; changeId: string | null }` (missing `changeId`, extra `threadKey`).
  - `mail.undoTask`: Swift returns `{"ok": true, "threadKey": "..."}`; `client.ts:448` types `{ ok: true }`.
  - `mail.clearFollowUp`: Swift returns `{"ok": true, "threadKey": "..."}`; `client.ts:452` types `{ ok: true }`.
  - `mail.setSenderRule`: Swift returns `{"ok": true, "address": "...", "rule": "show"}`; `client.ts:454` types `{ ok: true }`.
- **Fix Side:** **Both** — Align `client.ts` & `demoFallback.ts` return types to match Swift's `{ ok: true; threadKey: string }` and `{ ok: true; address: string; rule: SenderRule | null }`, and add `changeId?: string | null` if exposed by `MailService.completeTask`.

#### Issue #18 — `accounts.gmailProgress` emits `url: null` for `openingBrowser` vs TS `url: string`, and renderer never subscribes to `accounts.gmailProgress` / `mail.searchBatch`
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:1074-1086`
  - `windows/src/types/models.ts:1201-1206`
  - `windows/src/state/AppContext.tsx:907-931`
- **Actual Swift JSON (`MailHandlers.swift:1077`):** `{"seq": N, "email": "...", "stage": "openingBrowser", "url": null}`.
- **Expected TS Shape (`models.ts:1205`):** `url: string` (non-null).
- **Fix Side:** **TS** — Change `GmailProgressEvent.url` to `string | null`; optionally subscribe to `accounts.gmailProgress` in `MailAccountsPanel` and `mail.searchBatch` for progressive search.

#### Issue #19 — `BridgeHost` emits undocumented `bridge.status` notification and out-of-union `'fallback'` values in `status.changed`
- **Severity:** Medium (P2)
- **Files:**
  - `windows/electron/bridgeHost.ts:905-931`
  - `windows/src/types/models.ts:955-979, 1208-1217`
- **Actual Electron Payload:**
  - `bridgeHost.ts:906`: emits `{ method: 'bridge.status', params: BridgeStatusInfo }` (not in `BridgeEventMap`).
  - `bridgeHost.ts:918,926`: emits `status.changed` with `status.mode = 'fallback'` and `status.tasks.backend = 'fallback'`, neither of which is permitted by `SyncStatus` (`mode: 'demo' | 'live'`, `tasks.backend: 'demo' | 'woozyctl' | 'sqlite'`).
- **Fix Side:** **TS** — Add `'bridge.status': BridgeStatusInfo` to `BridgeEventMap` and include `'fallback'` in `SyncStatus['mode']` and `SyncStatus['tasks']['backend']`.

#### Issue #20 — `settings.get({ tab })` returns partial tab-filtered `preferences` in Swift vs full 55-key `Preferences` in TS
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/SettingsStore.swift:692-702`
  - `windows/src/bridge/client.ts:717-718`
  - `windows/src/bridge/demoFallback.ts:532-533`
- **Live Probe Result:** `settings.get({ tab: "mail" })` returned 16 keys in `preferences`, whereas `client.ts:718` types the return as full `SettingsBundle` (55 keys) and `demoFallback.ts:533` returns all 55 keys.
- **Fix Side:** **TS** (or Swift) — Overload `client.settings.get` so passing `tab` returns `{ preferences: Partial<Preferences>; appearance: AppearanceSettings; ui: UiPersistenceSettings }`, or return all 55 keys unconditionally.

#### Issue #21 — `calendar.createEvent` ignores `accountEmail`; `calendar.respondInvite` rejects `""` and lacks a demo event match in `--demo-scenario invites`
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:108-133, 334-364`
  - `Sources/WoozyMailBridge/DemoData.swift:831-843, 932-988`
  - `windows/src/bridge/client.ts:555-560, 571-580`
- **Actual Behavior:**
  1. `handleCalendarCreateEvent` ignores `accountEmail` sent by `client.ts:558` and looks up `calendarsList.first(where: { $0.id == calendarID })`, which can pick the wrong account when multiple Gmail accounts have `id: "primary"`.
  2. `handleCalendarRespondInvite` checks `(eventId != nil) != (threadKey != nil)` without treating empty string `""` as nil (live probe with `{ eventId: "", threadKey: "..." }` failed with `-32602`).
  3. In `--demo-scenario invites`, `mail.thread` returns a parsed `Invitation` for `studio@woozy.example/invite-review`, but `calendar.respondInvite({ threadKey: "studio@woozy.example/invite-review", answer: "accepted" })` returns `-32001 NOT_FOUND` because `DemoCalendarSource` does not seed a matching event with `UID:fernhill-brand-review@example.com`.
- **Fix Side:** **Swift** — Match `(id == calendarID && (accountEmail == nil || cal.accountEmail.caseInsensitiveCompare(accountEmail!) == .orderedSame))`, normalize empty strings to `nil` in `respondInvite`, and seed the matching invite event in `DemoCalendarSource` when `scenario == "invites"`.

#### Issue #22 — `DEFAULT_CALENDAR_SETS` hardcodes `demoFallback.ts` calendar IDs that do not exist in Swift `DemoCalendarSource`
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/DemoData.swift:933-935`
  - `windows/src/state/AppContext.tsx:170-174, 2061-2070`
  - `windows/src/bridge/demoFallback.ts:3436-3463`
- **Actual Values:**
  - Swift `DemoCalendarSource` IDs: `"alex@woozy.example"`, `"northfield"`, `"freelance"`.
  - TS `DEFAULT_CALENDAR_SETS` & `demoFallback.ts` IDs: `"primary"`, `"uni"`, `"freelance"`.
- **Runtime Impact:** Clicking the "University" or "Personal" calendar preset in Electron `--demo` mode sets `hiddenCalendarIds` to all 3 calendars, blanking out the entire Calendar view.
- **Fix Side:** **Both** — Derive default calendar sets dynamically from loaded `calendars` in `AppContext.tsx` (matching by title/primary/account rather than hardcoded demo IDs), and align demo IDs between `DemoData.swift` and `demoFallback.ts`.

#### Issue #23 — `home.snapshot` hardcodes `canChange: false` on events and default `priority: "medium"` / `projectId: null` on todos (and `AppContext` bypasses it)
- **Severity:** Medium (P2)
- **Files:**
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:1144-1146`
  - `windows/src/state/AppContext.tsx:990-1000`
- **Live Probe Evidence:** `home.snapshot` returned `canChange: false` on editable guestless event `freelance/cal-28` and `priority: "medium"` on high-priority task #50 (`Send Nadia the December drafts`), contradicting `calendar.snapshot` and `tasks.snapshot`. Note that `AppContext.tsx:990` currently computes `homeSnapshot` locally via `buildHomeSnapshot(...)` and never calls `client.home.snapshot()`.
- **Fix Side:** **Swift** — Pass `editMap[$0.calendarID] ?? false` for `calendarCanEdit` and use rich task JSON (preserving `priority`, `projectId`, `stickyNote`) in `handleHomeSnapshot`.

---

### Low (P3)

#### Issue #24 — `window.woozy.cancelRequest(requestId)` cannot be called meaningfully because `window.woozy.rpc()` hides the JSON-RPC `id`
- **Severity:** Low (P3)
- **Files:**
  - `windows/electron/bridgeHost.ts:435-481, 552-566`
  - `windows/electron/preload.ts:47-72`
  - `windows/electron/ipcTypes.ts:39-41, 281-286`
  - `windows/src/bridge/client.ts:333-337`
- **Detail:** `BridgeHost.call()` assigns `id = this.nextRequestId++` inside main process and never accepts or returns the ID to the renderer, making `cancelRequest(requestId)` unreachable from renderer code.
- **Fix Side:** **TS (Electron)** — Accept an optional client-supplied `requestId` or cancellation token key in `RpcCallOptions` and map it to the internal JSON-RPC `id` inside `BridgeHost`.

#### Issue #25 — `TodoBarApp.handleOpenWoozyMail()` lacks a `focusMainWindow` IPC method and triggers a silent notification instead
- **Severity:** Low (P3)
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:1398-1412`
  - `windows/electron/ipcTypes.ts:224-249`
  - `windows/electron/preload.ts:134-189`
  - `windows/electron/main.ts:275-285, 731-746`
- **Detail:** Clicking "Open Woozy Mail" in the To-Do Bar calls `window.woozy.platform.notify({ silent: true, action: { type: 'focus-mail' } })`, which only focuses `mainWindow` if the user subsequently clicks the OS notification toast.
- **Fix Side:** **TS (Electron + TodoBarApp)** — Add `focusMainWindow: () => Promise<void>` on `window.woozy.todoBar` (or `windowControls`) wired directly to `focusMainWindow()` in `main.ts`.

#### Issue #26 — Minor wire / typing hygiene mismatches (`mail.sendNew.messageId`, `projects.addStep.projectId`, stale `LONG_RUNNING_METHODS`)
- **Severity:** Low (P3)
- **Files:**
  - `Sources/WoozyMailBridge/MailHandlers.swift:569`
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:857`
  - `windows/src/bridge/client.ts:676`
  - `windows/electron/bridgeHost.ts:34-35`
- **Detail:**
  1. `mail.sendNew` always emits `"messageId": ""` in Swift (non-empty ID in `demoFallback.ts`).
  2. `projects.addStep` accepts `projectId?: number | null` in Swift (supporting loose tasks), while `client.ts:676` types `projectId: number`.
  3. `bridgeHost.ts:34-35` lists `'projects.plan'` and `'projects.sort'` in `LONG_RUNNING_METHODS`, neither of which exists in `BridgeServer.swift`.
- **Fix Side:** **Both** — Return a non-empty `messageId` if available (or document `string`), widen `client.ts` `addStep.projectId` to `number | null`, and remove unused methods from `LONG_RUNNING_METHODS`.

---

## 4. Push Notification Contract Audit

| Notification Method | Emitted by Swift / Host | Subscribed in `AppContext.tsx` | Payload Shape vs `models.ts` (`BridgeEventMap`) | Findings |
|---|---|---|---|---|
| `mail.updated` | `BridgeServer.swift:578` | Yes (`AppContext.tsx:907`) | `{ seq, timestamp, reason, snapshot, scheduledCount, banners }` matches `MailUpdatedEvent` | **Issue #8:** `snapshot.accounts` drops 0-thread accounts; `AppContext` ignores `reason === 'scheduled' \| 'accounts'`, `scheduledCount`, and `banners`. |
| `calendar.updated` | `BridgeServer.swift:592` | Yes (`AppContext.tsx:910`) | `{ seq, timestamp, reason, snapshot }` matches `CalendarUpdatedEvent` | Clean match. |
| `tasks.updated` | `BridgeServer.swift:606` | Yes (`AppContext.tsx:915`) | `{ seq, timestamp, reason, tasks, projects }` matches `TasksUpdatedEvent` | **Issue #6:** `tasks.all` omits completed tasks (`includeDone: false`), wiping done tasks from `AppContext.allTasks`. |
| `status.changed` | `BridgeServer.swift:620` & `bridgeHost.ts:913` | Yes (`AppContext.tsx:920`) | `{ seq, timestamp, status }` matches `StatusChangedEvent` for Swift | **Issue #8:** `accountCount` undercounts. **Issue #19:** `bridgeHost.ts` emits out-of-union `mode: 'fallback'` & `tasks.backend: 'fallback'`. |
| `mail.searchBatch` | `MailHandlers.swift:200` | No | `{ seq, searchId, batchIndex, rows, done }` matches `MailSearchBatchEvent` | Clean wire match; unused by `AppContext` (which calls non-progressive search). |
| `accounts.gmailProgress` | `MailHandlers.swift:1076` (live) | No | `{ seq, email, stage, url }` | **Issue #18:** Swift emits `url: null` for `openingBrowser`, but TS types `url: string`. |
| `bridge.status` | `bridgeHost.ts:906` | No | `BridgeStatusInfo` | **Issue #19:** Missing from `BridgeEventMap`; unused by `BridgeClient`/`AppContext` (**Issue #7**). |

---

## 5. Preload & Electron IPC Audit (`window.woozy`)

All 43 `IPC_CHANNELS` entries in `windows/electron/ipcTypes.ts:169-222` were cross-checked across `preload.ts`, `main.ts`, `todoBarWindow.ts`, and every renderer call site in `windows/src/`:

- **Channel Wiring Coverage:** 43/43 channels in `IPC_CHANNELS` are wired on both preload and main/todoBar sides (zero orphan channels).
- **Security Hardening Verified:** Both `mainWindow` (`main.ts:393-400`) and `todoBarWindow` (`todoBarWindow.ts:216-223`) enforce `contextIsolation: true`, `nodeIntegration: false`, `sandbox: true`, `webSecurity: true`, `allowRunningInsecureContent: false`, strict CSP, popup blocking, and approved-path attachment validation (`windowsPlatform.ts:430-452`). Zero shell strings are used (`spawn` and `execFile('reg.exe', ...)` use argument arrays only).
- **IPC Contract Issues Found:**
  - **Issue #5 (Critical):** `preload.ts:29-68` throws an `Error` instance with custom `.code`/`.data` across `contextBridge`, risking loss of all structured RPC error codes/data in Electron.
  - **Issue #7 (Critical):** `main.ts:951` starts `BridgeHost` unawaited, causing early `BRIDGE_RPC` calls to reject before spawn completes.
  - **Issue #12 (High):** `todoBarWindow.ts:522-527` sends `TODOBAR_STATE_CHANGED` only to the To-Do Bar window, never to `mainWindow`, starving `NavRail.tsx:317` and `SettingsTabs.tsx:113`.
  - **Issue #24 (Low):** `BRIDGE_CANCEL` (`cancelRequest`) has no way for the renderer to obtain the main-process JSON-RPC `id`.
  - **Issue #25 (Low):** No `focusMainWindow` IPC exists for `TodoBarApp.tsx:1398-1412` ("Open Woozy Mail").

---

## 6. Verified Green Invariants

- **55/55 Preferences Keys & Defaults:** Verified live (`settings.get({})`) against `DEFAULT_PREFERENCES` in `windows/src/types/models.ts:878-941` — zero missing keys, zero extra keys, zero type or default mismatches.
- **23/23 Numeric RPC Error Codes:** `Protocol.swift:300-325` matches `RPC_ERROR_CODE` in `models.ts:1106-1130` 1:1.
- **Timestamp & Date Formats:** All timestamps emitted by Swift `BridgeDates.format(_:)` are canonical ISO-8601 UTC (`2026-12-11T08:26:56.961Z`), all civil dates are `YYYY-MM-DD`, and all clock times are `HH:mm`.
- **Hard Safety Guard (`CONTRACT.md`):** Live probe confirmed both `mail.delete` and `mail.trash` return `-32022 SAFETY_VIOLATION` (`"Woozy Mail never deletes email. Use mail.archive instead."`), and `client.ts:294` + `demoFallback.ts:374` enforce the same refusal client-side.
- **Zero Plaintext Secrets:** `BridgeScrub` (`Protocol.swift:371`) and `scrubLogLine` (`bridgeHost.ts:102`) redact passwords, bearer tokens, refresh/access tokens, and device codes; `SettingsStore.editAccountsJSON` strips any `"password"` key before writing `accounts.json` with private `0600` / Windows owner-only DACL permissions.
- **Project Icon Parity:** `normalizeProjectSymbol` (`windows/src/screens/tasks/tasksHelpers.ts:95`) properly maps all Swift `DemoData.swift` SF Symbols (`cpu`, `gamecontroller`, `paintbrush.pointed`, `graduationcap`, `house`, `camera`, `book` -> `books.vertical`).
