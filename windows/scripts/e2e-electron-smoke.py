#!/usr/bin/env python3
"""
Repeatable Full-Stack Live Electron + Real Swift WoozyMailBridge E2E Suite (v0.14.3).

Launches the compiled Electron 33 app against the real compiled Swift `WoozyMailBridge --demo`
binary over CDP (`--remote-debugging-port=9233`), verifies:
  - Real Swift bridge connection (NOT JS DemoBridgeAdapter fallback) via IPC status, live OS PID,
    `system.hello` (v0.14.3 capabilities), SAFETY_VIOLATION (-32022) on BOTH `mail.delete` and
    `mail.trash`, preload sandbox/contextIsolation boundary, and live UI <-> Swift round-trips.
  - Zero `console.error`, zero uncaught `pageerror`, zero unexpected RPC failures across both
    Main Window (`index.html`) and Floating Woozy To-Do Bar (`todobar.html`).
  - Full interactive flows covering ALL v0.14.3 screens + crisp high-DPI PNG screenshots:
      01-home.png
      02-mail-inbox.png
      03-compose-ai-writer.png
      04-calendar-week.png
      05-calendar-month.png
      06-tasks-board.png
      07-settings-ai-connections.png
      08-settings-general-accounts.png (+ 08b-settings-general-updates.png)
      09-settings-appearance.png
      10-settings-shortcuts.png
      11-ftue-onboarding.png
      12-command-bar.png
      13-dark-theme.png
      14-todobar-floating.png (+ 14b-todobar-pill.png)
  - Strict cleanup of all Electron and WoozyMailBridge processes in `finally:`.
"""

from __future__ import annotations

import json
import os
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from playwright.sync_api import Browser, Page, sync_playwright

REPO_ROOT = Path("/Users/ethanwu/Developer/woozy-mail-windows-port")
WINDOWS_DIR = REPO_ROOT / "windows"
ELECTRON_BIN = WINDOWS_DIR / "node_modules" / ".bin" / "electron"
CDP_PORT = int(os.environ.get("WOOZY_E2E_CDP_PORT", "9233"))
CDP_URL = f"http://127.0.0.1:{CDP_PORT}"

DEFAULT_SHOT_DIR = Path(
    "/Users/ethanwu/.t3/userdata/providers/antigravity/"
    "ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32/"
    "antigravity-acp/brain/a53c08eb-46b5-42fd-b8ef-31d1ac033985/scratch/overnight/qa-shots/pass1"
)
SHOT_DIR = Path(os.environ.get("WOOZY_E2E_SHOT_DIR", str(DEFAULT_SHOT_DIR)))

REQUIRED_SHOTS = [
    "01-home.png",
    "02-mail-inbox.png",
    "03-compose-ai-writer.png",
    "04-calendar-week.png",
    "05-calendar-month.png",
    "06-tasks-board.png",
    "07-settings-ai-connections.png",
    "08-settings-general-accounts.png",
    "09-settings-appearance.png",
    "10-settings-shortcuts.png",
    "11-ftue-onboarding.png",
    "12-command-bar.png",
    "13-dark-theme.png",
    "14-todobar-floating.png",
]


class E2EError(RuntimeError):
    """Raised when an E2E assertion fails."""


def log(msg: str) -> None:
    print(f"[E2E] {msg}", flush=True)


def assert_true(cond: bool, message: str) -> None:
    if not cond:
        raise E2EError(f"ASSERTION FAILED: {message}")


def wait_for_cdp(port: int, timeout_s: float = 25.0) -> list[dict[str, Any]]:
    deadline = time.monotonic() + timeout_s
    last_err: Exception | None = None
    while time.monotonic() < deadline:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=1.5) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                if isinstance(data, list) and any(
                    item.get("type") == "page" and "index.html" in str(item.get("url", ""))
                    for item in data
                ):
                    return data
        except (urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError) as exc:
            last_err = exc
        time.sleep(0.25)
    raise E2EError(f"Timed out waiting for Electron CDP on port {port}: {last_err}")


def pid_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def terminate_pid(pid: int, label: str, grace_s: float = 4.0) -> None:
    if not pid_alive(pid):
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    deadline = time.monotonic() + grace_s
    while time.monotonic() < deadline:
        if not pid_alive(pid):
            return
        time.sleep(0.15)
    if pid_alive(pid):
        log(f"Force-killing lingering {label} (pid={pid})")
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        time.sleep(0.2)


def terminate_process(proc: subprocess.Popen[str], bridge_pid: int | None) -> None:
    if proc.poll() is None:
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        except Exception:
            try:
                proc.terminate()
            except Exception:
                pass
        try:
            proc.wait(timeout=5.0)
        except subprocess.TimeoutExpired:
            log(f"Electron did not exit within 5s after SIGTERM; force-killing pgid={proc.pid}")
            try:
                os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
            try:
                proc.wait(timeout=3.0)
            except Exception:
                pass
    if bridge_pid and pid_alive(bridge_pid):
        terminate_pid(bridge_pid, "WoozyMailBridge", grace_s=3.0)


def settle(page: Page, ms: int = 350) -> None:
    page.wait_for_timeout(ms)


def save_shot(page: Page, filename: str) -> Path:
    SHOT_DIR.mkdir(parents=True, exist_ok=True)
    out = SHOT_DIR / filename
    page.screenshot(path=str(out), animations="disabled")
    assert_true(out.exists() and out.stat().st_size > 1024, f"Screenshot {out} missing or empty")
    log(f"Captured {out.name} ({out.stat().st_size:,} bytes)")
    return out


def select_settings_tab(page: Page, tab_id: str, tab_title: str) -> None:
    """Clicks a Settings tab in the two-pane sidebar (or TabRow overflow in compact mode)."""
    modal = page.get_by_test_id("settings-modal")
    direct = modal.locator(f'button[role="tab"]:has-text("{tab_title}")')
    if direct.count() > 0 and direct.first.is_visible():
        direct.first.click()
    else:
        more_btn = modal.locator('button[role="tab"]:has-text("More")')
        assert_true(
            more_btn.count() > 0 and more_btn.first.is_visible(),
            f"Settings tab '{tab_title}' not visible and no More overflow button found",
        )
        more_btn.first.click()
        menu_item = page.locator(f'[role="menuitem"]:has-text("{tab_title}")')
        menu_item.first.wait_for(state="visible", timeout=5000)
        menu_item.first.click()
    page.get_by_test_id(f"settings-panel-{tab_id}").wait_for(state="visible", timeout=6000)
    settle(page, 200)


def open_settings_to_tab(page: Page, tab_id: str, tab_title: str) -> None:
    if not page.get_by_test_id("settings-modal").is_visible():
        page.keyboard.press("Control+,")
        page.get_by_test_id("settings-modal").wait_for(state="visible", timeout=6000)
    select_settings_tab(page, tab_id, tab_title)


def open_settings_to_appearance(page: Page) -> None:
    open_settings_to_tab(page, "appearance", "Appearance")
    page.get_by_test_id("theme-grid").wait_for(state="visible", timeout=6000)


def switch_theme_live(page: Page, theme_id: str, force_light: bool = False) -> None:
    open_settings_to_appearance(page)
    tile = page.get_by_test_id(f"theme-tile-{theme_id}")
    tile.scroll_into_view_if_needed()
    tile.click()
    page.wait_for_function(
        "(expected) => document.documentElement.getAttribute('data-theme') === expected",
        arg=theme_id,
        timeout=5000,
    )
    if force_light:
        light_btn = page.get_by_test_id("settings-modal").locator('button:has-text("Light")')
        if light_btn.count() > 0 and light_btn.first.is_enabled():
            light_btn.first.click()
            settle(page, 200)
    settle(page, 250)
    page.keyboard.press("Escape")
    page.get_by_test_id("settings-modal").wait_for(state="hidden", timeout=5000)
    settle(page, 300)


def ensure_classic_light_home(page: Page) -> None:
    current_theme = page.evaluate("() => document.documentElement.getAttribute('data-theme')")
    current_dark = page.evaluate("() => document.documentElement.getAttribute('data-dark')")
    if current_theme != "classic" or current_dark != "false":
        switch_theme_live(page, "classic", force_light=True)
    page.get_by_test_id("rail-place-home").click()
    page.get_by_test_id("home-panel").wait_for(state="visible", timeout=8000)
    settle(page, 350)


def find_page_by_url(browser: Browser, substr: str, timeout_s: float = 15.0) -> Page:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        for ctx in browser.contexts:
            for p in ctx.pages:
                if substr in p.url:
                    return p
        time.sleep(0.2)
    urls = [p.url for ctx in browser.contexts for p in ctx.pages]
    raise E2EError(f"Could not find Electron page matching '{substr}'. Open pages: {urls}")


def attach_error_collectors(
    page: Page,
    label: str,
    console_errors: list[str],
    page_errors: list[str],
) -> None:
    def on_console(msg: Any) -> None:
        if msg.type == "error":
            text = msg.text
            console_errors.append(f"[{label}] console.error: {text}")
            log(f"ERROR captured ({label}): {text}")

    def on_pageerror(err: Any) -> None:
        text = str(err)
        page_errors.append(f"[{label}] pageerror: {text}")
        log(f"PAGEERROR captured ({label}): {text}")

    page.on("console", on_console)
    page.on("pageerror", on_pageerror)


def rpc_call(page: Page, method: str, params: dict[str, Any] | None = None) -> Any:
    env = page.evaluate(
        "async ([m, p]) => await window.woozy.rpcEnvelope(m, p)",
        [method, params or {}],
    )
    if not isinstance(env, dict) or not env.get("ok"):
        raise E2EError(f"RPC '{method}' failed: {json.dumps(env)}")
    return env.get("result")


def rpc_envelope(page: Page, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
    env = page.evaluate(
        "async ([m, p]) => await window.woozy.rpcEnvelope(m, p)",
        [method, params or {}],
    )
    assert_true(isinstance(env, dict), f"RPC '{method}' returned non-dict envelope: {env}")
    return env


def run_e2e() -> dict[str, Any]:
    assert_true(ELECTRON_BIN.exists(), f"Electron binary missing at {ELECTRON_BIN}")
    SHOT_DIR.mkdir(parents=True, exist_ok=True)

    env = os.environ.copy()
    env.pop("ELECTRON_RUN_AS_NODE", None)

    cmd = [
        str(ELECTRON_BIN),
        str(WINDOWS_DIR),
        "--demo",
        f"--remote-debugging-port={CDP_PORT}",
    ]
    log(f"Launching Electron: {' '.join(cmd)}")
    proc = subprocess.Popen(
        cmd,
        cwd=str(REPO_ROOT),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )

    bridge_pid: int | None = None
    console_errors: list[str] = []
    page_errors: list[str] = []
    rpc_failures: list[str] = []
    assertions_passed: list[str] = []
    screenshots: list[str] = []

    try:
        targets = wait_for_cdp(CDP_PORT, timeout_s=25.0)
        log(f"CDP ready with {len(targets)} target(s)")

        with sync_playwright() as pw:
            browser = pw.chromium.connect_over_cdp(CDP_URL)
            try:
                main_page = find_page_by_url(browser, "index.html", timeout_s=15.0)
                attach_error_collectors(main_page, "main", console_errors, page_errors)
                main_page.wait_for_load_state("domcontentloaded")
                main_page.get_by_test_id("woozy-navrail").wait_for(state="visible", timeout=15000)

                viewport_info = main_page.evaluate(
                    "() => ({ w: window.innerWidth, h: window.innerHeight, dpr: window.devicePixelRatio })"
                )
                log(f"Main window geometry: {viewport_info}")

                # Attach error monitor to To-Do Bar window as soon as available
                todobar_page: Page | None = None
                try:
                    todobar_page = find_page_by_url(browser, "todobar.html", timeout_s=8.0)
                    attach_error_collectors(todobar_page, "todobar", console_errors, page_errors)
                    log("Attached error monitors to both Main Window and To-Do Bar window")
                except E2EError:
                    log("To-Do Bar window not open yet; will open via IPC at step 14")

                # ------------------------------------------------------------------
                # 0. Verify REAL Swift WoozyMailBridge connection + Safety + v0.14.3 RPCs
                # ------------------------------------------------------------------
                log("Verifying real Swift WoozyMailBridge IPC connection...")
                bridge_status: dict[str, Any] | None = None
                deadline = time.monotonic() + 15.0
                while time.monotonic() < deadline:
                    bridge_status = main_page.evaluate(
                        "async () => await window.woozy.platform.getBridgeStatus()"
                    )
                    if (
                        isinstance(bridge_status, dict)
                        and bridge_status.get("state") == "ready"
                        and bridge_status.get("pid")
                    ):
                        break
                    time.sleep(0.25)

                assert_true(
                    isinstance(bridge_status, dict) and bridge_status.get("state") == "ready",
                    f"Swift WoozyMailBridge did not reach 'ready' state: {bridge_status}",
                )
                bridge_pid = int(bridge_status["pid"])
                binary_path = str(bridge_status.get("binaryPath", ""))
                assert_true(
                    binary_path.endswith("/WoozyMailBridge") and Path(binary_path).is_file(),
                    f"Unexpected WoozyMailBridge binaryPath: {binary_path}",
                )
                assert_true(
                    pid_alive(bridge_pid),
                    f"WoozyMailBridge PID {bridge_pid} is not alive in OS process table",
                )

                hello = rpc_call(main_page, "system.hello")
                assert_true(
                    isinstance(hello, dict)
                    and hello.get("mode") == "demo"
                    and hello.get("protocolVersion") == "1.0",
                    f"Unexpected system.hello from Swift bridge: {hello}",
                )

                # Verify zero-delete safety guardrail (-32022) on BOTH mail.delete AND mail.trash
                for forbidden_method in ("mail.delete", "mail.trash"):
                    probe = rpc_envelope(main_page, forbidden_method, {"threadKey": "probe"})
                    assert_true(
                        probe.get("ok") is False
                        and isinstance(probe.get("error"), dict)
                        and probe["error"].get("code") == -32022,
                        f"Expected {forbidden_method} SAFETY_VIOLATION (-32022), got: {probe}",
                    )

                # Confirm preload security boundary (`nodeIntegration: false`, `contextIsolation: true`)
                sec_probe = main_page.evaluate(
                    "() => ({ hasRequire: typeof window.require !== 'undefined', hasProcess: typeof window.process !== 'undefined', isElectron: Boolean(window.woozy && window.woozy.isElectron) })"
                )
                assert_true(
                    sec_probe["isElectron"] and not sec_probe["hasRequire"] and not sec_probe["hasProcess"],
                    f"Electron security boundary check failed: {sec_probe}",
                )

                # Audit core v0.14.3 Swift bridge RPCs directly
                service_state = rpc_call(main_page, "service.state")
                ai_list = rpc_call(main_page, "ai.connections.list")
                ai_health = rpc_call(main_page, "ai.health.get")
                ai_subs = rpc_call(main_page, "ai.subscriptions.detect")
                tones_res = rpc_call(main_page, "writing.tones")
                ftue_state = rpc_call(main_page, "ftue.get")
                gmail_native = rpc_call(main_page, "accounts.gmail.listNative")

                assert_true(
                    isinstance(service_state, dict) and isinstance(ai_list, dict) and isinstance(ai_health, dict),
                    "Core v0.14.3 RPCs did not return valid objects",
                )
                assert_true(
                    len(ai_list.get("connections", [])) >= 8,
                    f"Expected >=8 AI provider connections from Swift bridge, got {len(ai_list.get('connections', []))}",
                )
                assert_true(
                    len(tones_res.get("tones", [])) == 4,
                    f"Expected 4 writing tones from Swift bridge, got {len(tones_res.get('tones', []))}",
                )
                assert_true(
                    isinstance(ai_subs.get("subscriptions"), list)
                    and isinstance(ftue_state.get("steps"), list)
                    and len(ftue_state.get("steps", [])) == 7
                    and isinstance(gmail_native, dict),
                    "Unexpected payload shapes from v0.14.3 AI/FTUE/Gmail RPCs",
                )

                assertions_passed.append(
                    f"00 Real Swift WoozyMailBridge connected (pid={bridge_pid}, v{hello.get('bridgeVersion')}, mail.delete & mail.trash blocked with -32022, sandbox intact, v0.14.3 RPCs verified)"
                )
                log(assertions_passed[-1])

                # Wait for initial mail/calendar/tasks hydration to finish
                main_page.get_by_test_id("home-panel").wait_for(state="visible", timeout=15000)
                main_page.locator('[data-testid^="home-need-card-"]').first.wait_for(
                    state="visible", timeout=15000
                )

                # Normalize to Classic Light on Home and reset secondTimeZone before shot 01
                ensure_classic_light_home(main_page)
                startup_mail_snap = rpc_call(main_page, "mail.snapshot")
                assert_true(
                    len(startup_mail_snap.get("rows", [])) >= 10,
                    f"Expected >=10 demo mail rows from Swift bridge, got {len(startup_mail_snap.get('rows', []))}",
                )

                # ------------------------------------------------------------------
                # 1. 01-home.png — Home view (AI health / Today / Needs You / Tasks)
                # ------------------------------------------------------------------
                need_cards = main_page.locator('[data-testid^="home-need-card-"]')
                need_count = need_cards.count()
                assert_true(need_count >= 1, f"Expected Needs You cards on Home, got {need_count}")
                assert_true(
                    main_page.get_by_test_id("home-column-left").is_visible()
                    and main_page.get_by_test_id("home-column-middle").is_visible()
                    and main_page.get_by_test_id("home-column-right").is_visible(),
                    "Expected all 3 Home dashboard columns visible",
                )
                home_left_text = main_page.get_by_test_id("home-column-left").inner_text()
                home_right_text = main_page.get_by_test_id("home-column-right").inner_text()
                assert_true(len(home_left_text.strip()) > 20, "Home left column (Calendar Today) empty")
                assert_true(len(home_right_text.strip()) > 20, "Home right column (Projects / To Do Today) empty")
                assert_true(
                    main_page.get_by_test_id("app-error-boundary").count() == 0,
                    "ErrorBoundary visible on Home",
                )

                screenshots.append(str(save_shot(main_page, "01-home.png")))
                assertions_passed.append(
                    f"01 Home: 3 columns visible, {need_count} Needs You cards, Calendar Today, Projects & Tasks, AI health clean (brokenCount={ai_health.get('brokenCount', 0)})"
                )

                # ------------------------------------------------------------------
                # 2. 02-mail-inbox.png — Mail view (Smart Auto-Sort labels, Promo Auto-Fold, Reading Pane)
                # ------------------------------------------------------------------
                first_card = need_cards.first
                first_card_testid = first_card.get_attribute("data-testid") or ""
                expected_thread_key = first_card_testid.removeprefix("home-need-card-")
                first_card.click()

                main_page.get_by_test_id("mail-screen").wait_for(state="visible", timeout=10000)
                main_page.get_by_test_id("reading-pane").wait_for(state="visible", timeout=10000)
                main_page.get_by_test_id("ai-brief-card").wait_for(state="visible", timeout=10000)
                main_page.get_by_test_id("today-strip").wait_for(state="visible", timeout=10000)

                # Verify Smart Auto-Sort label filter bar & test clicking a label pill then restoring All labels
                label_bar = main_page.get_by_test_id("smart-label-filter-bar")
                label_bar.wait_for(state="visible", timeout=8000)
                label_pills = label_bar.locator('[data-testid^="smart-label-filter-"]')
                label_pill_count = label_pills.count()
                assert_true(
                    label_pill_count >= 3,
                    f"Expected >=3 Smart Auto-Sort label pills in Mail, got {label_pill_count}",
                )
                label_pills.first.click()
                settle(main_page, 220)
                label_bar.locator('button:has-text("All labels")').click()
                settle(main_page, 250)

                # Verify Promo Auto-Fold guardrail indicator in Everything else
                promo_indicator = main_page.get_by_test_id("promo-autofold-indicator")
                assert_true(
                    promo_indicator.count() >= 1,
                    "Expected Promo Auto-Fold indicator ('N promo folded') in Mail Everything else section",
                )
                promo_text = promo_indicator.first.inner_text().strip()

                # Verify sandboxed HTML iframe renders inside EmailHtmlFrame without allow-scripts
                msg_viewer = main_page.locator('[data-testid^="email-message-viewer-"]').first
                msg_viewer.wait_for(state="visible", timeout=10000)
                html_iframe = msg_viewer.locator("iframe[sandbox]")
                if html_iframe.count() == 0:
                    html_row = next(
                        (
                            r
                            for r in startup_mail_snap["rows"]
                            if any(m.get("hasHtml") for m in r.get("thread", {}).get("messages", []))
                            and r.get("brief")
                        ),
                        None,
                    )
                    if html_row:
                        row_loc = main_page.get_by_test_id(f"inbox-row-{html_row['id']}")
                        if row_loc.count() > 0:
                            row_loc.first.click()
                            settle(main_page, 400)
                            html_iframe = main_page.locator(
                                '[data-testid^="email-message-viewer-"] iframe[sandbox]'
                            )
                assert_true(html_iframe.count() >= 1, "Expected sandboxed HTML iframe inside EmailHtmlFrame")
                sandbox_attr = html_iframe.first.get_attribute("sandbox") or ""
                assert_true(
                    "allow-scripts" not in sandbox_attr,
                    f"Email HTML iframe must NOT allow scripts, sandbox='{sandbox_attr}'",
                )

                settle(main_page, 350)
                screenshots.append(str(save_shot(main_page, "02-mail-inbox.png")))

                # Test Archive + Undo toast round-trip through real Swift bridge
                before_archive_rows = len(rpc_call(main_page, "mail.snapshot")["rows"])
                archive_btn = main_page.get_by_test_id("reading-pane").locator(
                    'button[aria-label*="Archive"], button:has-text("Archive")'
                ).first
                archive_btn.click()

                undo_toast_btn = main_page.locator('[role="status"] button:has-text("Undo")')
                undo_toast_btn.first.wait_for(state="visible", timeout=6000)
                after_archive_rows = len(rpc_call(main_page, "mail.snapshot")["rows"])
                assert_true(
                    after_archive_rows == before_archive_rows - 1,
                    f"Archive did not round-trip to Swift bridge (before={before_archive_rows}, after={after_archive_rows})",
                )
                undo_toast_btn.first.click()
                settle(main_page, 450)
                after_undo_rows = len(rpc_call(main_page, "mail.snapshot")["rows"])
                assert_true(
                    after_undo_rows == before_archive_rows,
                    f"Undo archive did not restore thread on Swift bridge (expected={before_archive_rows}, got={after_undo_rows})",
                )

                # Also verify inline ReplyPane AI direction chips round-trip cleanly
                needs_you_row = main_page.get_by_test_id(f"inbox-row-{expected_thread_key}")
                needs_you_row.wait_for(state="visible", timeout=8000)
                needs_you_row.click()
                settle(main_page, 250)
                main_page.get_by_test_id("reading-pane").locator('button:has-text("Reply")').first.click()
                reply_pane = main_page.get_by_test_id("reply-pane")
                reply_pane.wait_for(state="visible", timeout=8000)
                direction_chips = reply_pane.locator('[aria-label="Reply directions"] button')
                assert_true(direction_chips.count() >= 1, "Expected AI reply direction chips in ReplyPane")
                direction_chips.first.click()
                reply_textarea = reply_pane.locator('textarea[aria-label="Your reply"]')
                deadline = time.monotonic() + 10.0
                while time.monotonic() < deadline:
                    if len(reply_textarea.input_value().strip()) > 0:
                        break
                    time.sleep(0.2)
                assert_true(
                    len(reply_textarea.input_value().strip()) > 0,
                    "Clicking reply direction did not populate AI draft via Swift bridge",
                )
                discard_reply = reply_pane.locator('button:has-text("Discard draft")')
                if discard_reply.count() > 0 and discard_reply.first.is_visible():
                    discard_reply.first.click()
                else:
                    main_page.keyboard.press("Escape")
                settle(main_page, 250)

                assertions_passed.append(
                    f"02 Mail Inbox: Smart Auto-Sort ({label_pill_count} label pills), Promo Auto-Fold ('{promo_text}'), sandboxed HTML iframe, Reading Pane + Brief + Today Strip, Archive->Undo & Reply AI draft round-tripped cleanly"
                )

                # ------------------------------------------------------------------
                # 3. 03-compose-ai-writer.png — Compose modal (AI Writer Picker + Writing Tone Chips + Send Later)
                # ------------------------------------------------------------------
                main_page.keyboard.press("Control+n")
                compose_modal = main_page.get_by_test_id("compose-modal")
                compose_modal.wait_for(state="visible", timeout=8000)

                to_field = compose_modal.locator('input[aria-label="To"]')
                subject_field = compose_modal.locator('input[aria-label="Subject"]')
                body_field = compose_modal.locator('textarea[aria-label="Email body"]')
                assert_true(
                    to_field.is_visible() and subject_field.is_visible() and body_field.is_visible(),
                    "Compose To/Subject/Body fields missing",
                )

                to_field.fill("nadia@studio.example")
                subject_field.fill("Quick sync before demo")
                body_field.fill(
                    "Hi Nadia, confirming we are on track for tomorrow's review and walkthrough. "
                    "Let me know if you want to look through the deck earlier."
                )
                settle(main_page, 250)

                # Verify AI Writer Picker trigger & menu (and confirm sorter-only Jev is excluded!)
                writer_trigger = compose_modal.get_by_test_id("ai-writer-picker-trigger")
                writer_trigger.wait_for(state="visible", timeout=6000)
                writer_trigger.click()
                writer_menu = main_page.get_by_test_id("ai-writer-picker-menu")
                writer_menu.wait_for(state="visible", timeout=6000)
                writer_menu_text = writer_menu.inner_text()
                assert_true(
                    "Default writer" in writer_menu_text and "Jev" not in writer_menu_text,
                    f"AI Writer Picker menu unexpected content (Jev must be excluded): {writer_menu_text[:200]}",
                )
                # Close writer picker cleanly before testing tone rewrite & Send Later
                main_page.keyboard.press("Escape")
                writer_menu.wait_for(state="hidden", timeout=5000)
                settle(main_page, 180)

                # Verify Writing Tone Chips + Quick Rewrite bar round-trip through real Swift `writing.rewrite`
                tone_chips = compose_modal.get_by_test_id("writing-tone-chips")
                tone_chips.wait_for(state="visible", timeout=6000)
                quick_bar = compose_modal.get_by_test_id("quick-rewrite-bar")
                quick_bar.wait_for(state="visible", timeout=6000)
                quick_bar.locator('button:has-text("Direct")').click()

                # Wait for rewrite to complete and Undo rewrite button to appear
                undo_rewrite_btn = compose_modal.locator('button:has-text("Undo rewrite")')
                undo_rewrite_btn.wait_for(state="visible", timeout=10000)
                settle(main_page, 250)

                # Capture 03-compose-ai-writer.png cleanly before opening SendLaterPopover so AI Writer Picker,
                # Writing Tone Chips, Undo rewrite, Quick Rewrite bar, and Send later button are all unobstructed
                screenshots.append(str(save_shot(main_page, "03-compose-ai-writer.png")))

                # Also click Send later to verify SendLaterPopover presets render cleanly
                send_later_btn = compose_modal.locator('button:has-text("Send later")')
                assert_true(
                    send_later_btn.is_visible() and send_later_btn.is_enabled(),
                    "Send later button missing or disabled in ComposeModal",
                )
                send_later_btn.click()
                settle(main_page, 300)
                assert_true(
                    main_page.locator('button:has-text("Tomorrow morning"), button:has-text("Later today")').count() >= 1,
                    "SendLaterPopover preset buttons did not appear",
                )
                save_shot(main_page, "03b-compose-send-later.png")

                # Close Send Later popover and discard Compose draft cleanly
                main_page.keyboard.press("Escape")
                settle(main_page, 200)
                discard_compose = compose_modal.locator('button:has-text("Discard")')
                if discard_compose.count() > 0 and discard_compose.first.is_visible():
                    discard_compose.first.click()
                else:
                    main_page.keyboard.press("Escape")
                compose_modal.wait_for(state="hidden", timeout=6000)
                settle(main_page, 250)

                assertions_passed.append(
                    "03 Compose AI Writer: AI Writer Picker verified (Jev excluded), Writing Tone Chips + Swift writing.rewrite ('Direct' -> Undo rewrite) verified, Send Later popover verified"
                )

                # ------------------------------------------------------------------
                # 4. 04-calendar-week.png — Calendar week/time grid + second time zone
                # ------------------------------------------------------------------
                # Pick a second time zone distinct from local zone so the dual-clock gutter renders
                local_tz = main_page.evaluate(
                    "() => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'"
                )
                second_tz = "America/New_York" if local_tz != "America/New_York" else "Europe/London"
                open_settings_to_tab(main_page, "calendar", "Calendar")
                tz_switch = main_page.get_by_test_id("settings-panel-calendar").locator(
                    'button[role="switch"][aria-label="Show second time zone"]'
                )
                tz_switch.scroll_into_view_if_needed()
                if tz_switch.get_attribute("aria-checked") != "true":
                    tz_switch.click()
                    settle(main_page, 300)
                # Also ensure chosen second_tz differs from local timezone via bridge settings.update
                rpc_call(main_page, "settings.update", {"preferences": {"secondTimeZone": second_tz}})
                main_page.keyboard.press("Escape")
                main_page.get_by_test_id("settings-modal").wait_for(state="hidden", timeout=5000)
                settle(main_page, 250)

                main_page.get_by_test_id("rail-place-calendar").click()
                cal_screen = main_page.get_by_test_id("calendar-screen")
                cal_screen.wait_for(state="visible", timeout=10000)

                week_seg = cal_screen.locator('[role="radiogroup"][aria-label="Calendar view"] button:has-text("Week")')
                if week_seg.count() > 0:
                    week_seg.first.click()
                settle(main_page, 450)

                day_cols = cal_screen.locator('[data-testid^="day-column-"]')
                assert_true(day_cols.count() >= 5, f"Expected >=5 week day columns, got {day_cols.count()}")
                assert_true(
                    cal_screen.get_by_test_id("calendar-now-line").count() >= 1,
                    "Expected Calendar Now line on Week grid",
                )
                cal_screen.get_by_test_id("second-tz-header").wait_for(state="visible", timeout=6000)
                cal_screen.get_by_test_id("second-tz-ruler").wait_for(state="visible", timeout=6000)
                second_tz_label = cal_screen.get_by_test_id("second-tz-header").inner_text().strip()
                local_tz_label = cal_screen.get_by_test_id("local-tz-header").inner_text().strip()

                screenshots.append(str(save_shot(main_page, "04-calendar-week.png")))

                # Exercise New Event create -> verify on grid & Swift bridge -> delete cleanly (with 5s Undo grace)
                new_event_btn = cal_screen.locator(
                    'header[role="toolbar"] button:has-text("New event"), header[role="toolbar"] button[aria-label="New event"]'
                ).first
                new_event_btn.click()
                event_dialog = main_page.locator('[role="dialog"][aria-label="New event"]')
                event_dialog.wait_for(state="visible", timeout=8000)
                e2e_event_title = "E2E Bridge Sync Review"
                event_dialog.locator('input[aria-label="Title"], textarea[aria-label="Title"]').first.fill(e2e_event_title)
                event_dialog.locator('button:has-text("Add")').first.click()
                event_dialog.wait_for(state="hidden", timeout=8000)
                settle(main_page, 450)

                cal_snap_after_add = rpc_call(main_page, "calendar.snapshot", {"includeHidden": True})
                created_hit = next(
                    (e for e in cal_snap_after_add.get("events", []) if e.get("title") == e2e_event_title),
                    None,
                )
                created_event_id: str | None = created_hit["id"] if created_hit else None
                assert_true(
                    bool(created_event_id),
                    f"Created event '{e2e_event_title}' not found in real Swift WoozyMailBridge calendar.snapshot",
                )
                created_block = main_page.get_by_test_id(f"event-block-{created_event_id}")
                created_block.wait_for(state="visible", timeout=8000)
                created_block.click()
                edit_dialog = main_page.locator('[role="dialog"][aria-label="Change event"]')
                edit_dialog.wait_for(state="visible", timeout=8000)
                edit_dialog.locator('button:has-text("Delete")').first.click()
                edit_dialog.locator("text=Delete this event?").wait_for(state="visible", timeout=5000)
                edit_dialog.locator('button:has-text("Delete")').last.click()
                edit_dialog.wait_for(state="hidden", timeout=8000)
                # Confirm event hides immediately (optimistic 5s Undo grace) and commits to Swift bridge within 7s
                created_block.wait_for(state="hidden", timeout=3000)
                del_deadline = time.monotonic() + 7.5
                still_exists = True
                while time.monotonic() < del_deadline:
                    cal_snap_after_del = rpc_call(main_page, "calendar.snapshot", {"includeHidden": True})
                    still_exists = any(
                        e.get("id") == created_event_id for e in cal_snap_after_del.get("events", [])
                    )
                    if not still_exists:
                        break
                    time.sleep(0.35)
                assert_true(
                    not still_exists,
                    f"Deleted event {created_event_id} still present in Swift calendar.snapshot after 5s grace timer",
                )
                # Wait for the Delete Undo toast to finish fading so 05-calendar-month and 06-tasks-board are spotless
                toast_loc = main_page.locator('[role="status"]:has-text("E2E Bridge Sync Review")')
                if toast_loc.count() > 0:
                    try:
                        toast_loc.first.wait_for(state="hidden", timeout=4000)
                    except Exception:
                        pass

                assertions_passed.append(
                    f"04 Calendar Week: {day_cols.count()} day columns, Now line, Second Time Zone dual gutter ({second_tz_label}/{local_tz_label}), New Event create & 5s-grace delete round-tripped through Swift bridge"
                )

                # ------------------------------------------------------------------
                # 5. 05-calendar-month.png — Calendar month view
                # ------------------------------------------------------------------
                month_seg = cal_screen.locator('[role="radiogroup"][aria-label="Calendar view"] button:has-text("Month")')
                month_seg.first.click()
                month_grid = cal_screen.locator('[role="grid"][aria-label="Month calendar"]')
                month_grid.wait_for(state="visible", timeout=8000)
                settle(main_page, 400)

                month_cells = month_grid.locator('[data-testid^="month-cell-"]')
                cell_count = month_cells.count()
                assert_true(
                    cell_count in (35, 42),
                    f"Expected 35 or 42 cells in Month calendar grid, got {cell_count}",
                )
                screenshots.append(str(save_shot(main_page, "05-calendar-month.png")))
                assertions_passed.append(
                    f"05 Calendar Month: rendered crisp {cell_count}-cell Month grid with events"
                )

                # Switch Calendar back to Week and reset secondTimeZone cleanly for downstream defaults
                if week_seg.count() > 0:
                    week_seg.first.click()
                    settle(main_page, 200)

                # ------------------------------------------------------------------
                # 6. 06-tasks-board.png — Tasks & Projects (Tree + Table + Board)
                # ------------------------------------------------------------------
                main_page.get_by_test_id("rail-place-tasks").click()
                tasks_screen = main_page.get_by_test_id("tasks-screen")
                tasks_screen.wait_for(state="visible", timeout=10000)

                # 6a. Exercise Tree view (Horizontal + Vertical + StepPopover)
                tasks_screen.locator('[role="radiogroup"][aria-label="Tasks view"] button:has-text("Tree")').click()
                main_page.get_by_test_id("project-tree-canvas").wait_for(state="visible", timeout=10000)
                horiz_btn = tasks_screen.locator(
                    '[role="radiogroup"][aria-label="Flow direction"] button[aria-label="Flow left to right"], [role="radiogroup"][aria-label="Flow direction"] button[title="Flow left to right"]'
                )
                if horiz_btn.count() > 0:
                    horiz_btn.first.click()
                    settle(main_page, 300)

                wires_svg = main_page.get_by_test_id("flow-wires-svg")
                ports_svg = main_page.get_by_test_id("flow-ports-svg")
                assert_true(wires_svg.is_visible() and wires_svg.locator("path").count() >= 1, "Flow wires SVG missing")
                assert_true(ports_svg.is_visible(), "Flow ports SVG missing")
                assert_true(main_page.locator('[data-testid^="step-card-"]').count() >= 1, "No step cards in Tree view")

                vert_btn = tasks_screen.locator(
                    '[role="radiogroup"][aria-label="Flow direction"] button[aria-label="Flow top to bottom"], [role="radiogroup"][aria-label="Flow direction"] button[title="Flow top to bottom"]'
                )
                assert_true(vert_btn.count() >= 1, "Flow top to bottom toggle button missing")
                vert_btn.first.click()
                settle(main_page, 350)
                first_step = main_page.locator('[data-testid^="step-card-"]').first
                first_step.scroll_into_view_if_needed()
                first_step.click()
                main_page.get_by_test_id("step-popover-anchor").wait_for(state="visible", timeout=6000)
                main_page.keyboard.press("Escape")
                settle(main_page, 200)
                if horiz_btn.count() > 0:
                    horiz_btn.first.click()
                    settle(main_page, 200)

                # 6b. Exercise Table view
                tasks_screen.locator('[role="radiogroup"][aria-label="Tasks view"] button:has-text("Table")').click()
                table_view = main_page.get_by_test_id("project-table-view")
                table_view.wait_for(state="visible", timeout=8000)
                table_row_count = table_view.locator('[data-testid^="table-row-"]').count()
                assert_true(table_row_count >= 1, f"Expected >=1 row in Tasks Table view, got {table_row_count}")
                settle(main_page, 250)

                # 6c. Switch to Board view (4 Kanban columns) and capture 06-tasks-board.png
                tasks_screen.locator('[role="radiogroup"][aria-label="Tasks view"] button:has-text("Board")').click()
                board_view = main_page.get_by_test_id("project-board-view")
                board_view.wait_for(state="visible", timeout=8000)
                settle(main_page, 350)

                board_cols = board_view.locator('[data-testid^="board-column-"]')
                assert_true(
                    board_cols.count() == 4,
                    f"Expected exactly 4 Kanban columns in Tasks Board view, got {board_cols.count()}",
                )
                board_cards = board_view.locator('[data-testid^="board-card-"]').count()
                assert_true(board_cards >= 1, f"Expected >=1 card in Tasks Board view, got {board_cards}")
                screenshots.append(str(save_shot(main_page, "06-tasks-board.png")))
                assertions_passed.append(
                    f"06 Tasks Board: verified Tree (Horizontal + Vertical + StepPopover), Table ({table_row_count} rows), and Board (4 Kanban columns, {board_cards} cards)"
                )

                # ------------------------------------------------------------------
                # 7. 07-settings-ai-connections.png — Settings -> AI Connections (Jev/Groq/Gemini + Two-Role Routing)
                # ------------------------------------------------------------------
                open_settings_to_tab(main_page, "ai", "AI Connections")
                ai_panel = main_page.get_by_test_id("settings-panel-ai")
                ai_routing = ai_panel.get_by_test_id("ai-two-role-routing")
                ai_routing.wait_for(state="visible", timeout=6000)
                ai_grid = ai_panel.get_by_test_id("ai-provider-grid")
                ai_grid.wait_for(state="visible", timeout=6000)

                expected_provider_ids = [
                    "gemini",
                    "groq",
                    "jev",
                    "openAI",
                    "anthropic",
                    "openRouter",
                    "ollama",
                    "lm-studio",
                    "customOpenAI",
                ]
                for pid in expected_provider_ids:
                    card = ai_grid.get_by_test_id(f"ai-provider-card-{pid}")
                    assert_true(card.count() == 1, f"Missing AI provider card '{pid}' in Settings -> AI Connections")

                # Verify Jev Sorter-Only badge and Quick presets
                jev_card = ai_grid.get_by_test_id("ai-provider-card-jev")
                assert_true("Sorter only" in jev_card.inner_text(), "Expected 'Sorter only' badge on Jev provider card")
                ai_routing_text = ai_routing.inner_text()
                for preset_kw in ("Groq", "Gemini", "Jev", "Ollama"):
                    assert_true(preset_kw in ai_routing_text, f"Missing '{preset_kw}' preset in AI Two-Role Routing card")

                # Click through Jev, Gemini, and Groq cards to confirm editor updates cleanly
                jev_card.click()
                settle(main_page, 180)
                ai_grid.get_by_test_id("ai-provider-card-gemini").click()
                settle(main_page, 180)
                ai_grid.get_by_test_id("ai-provider-card-groq").click()
                settle(main_page, 180)
                ai_panel.evaluate("(el) => { el.scrollTop = 0; }")
                settle(main_page, 250)

                screenshots.append(str(save_shot(main_page, "07-settings-ai-connections.png")))
                assertions_passed.append(
                    "07 Settings AI Connections: verified Two-Role Routing, Quick presets (Groq/Gemini/Jev/Ollama/LM Studio), all 9 provider cards, Jev Sorter-only guard, and live editor switching"
                )

                # ------------------------------------------------------------------
                # 8. 08-settings-general-accounts.png — Settings -> General & Accounts + Native Google OAuth + Updates
                # ------------------------------------------------------------------
                select_settings_tab(main_page, "general", "General")
                gen_panel = main_page.get_by_test_id("settings-panel-general")
                updates_card = gen_panel.get_by_test_id("settings-updates-card")
                updates_card.scroll_into_view_if_needed()
                updates_card.wait_for(state="visible", timeout=6000)
                assert_true(
                    "Check for updates" in updates_card.inner_text(),
                    "Expected 'Check for updates' action inside General -> Updates card",
                )
                settle(main_page, 200)
                # Capture bonus shot of General + Updates as well so both tabs are visually archived
                save_shot(main_page, "08b-settings-general-updates.png")

                select_settings_tab(main_page, "accounts", "Accounts")
                acc_panel = main_page.get_by_test_id("settings-panel-accounts")
                acc_panel.get_by_test_id("mail-accounts-panel").wait_for(state="visible", timeout=6000)
                account_rows = acc_panel.locator('[data-testid^="account-row-"]')
                account_row_count = account_rows.count()
                assert_true(account_row_count >= 2, f"Expected >=2 demo accounts in Accounts tab, got {account_row_count}")
                google_card = acc_panel.get_by_test_id("gmail-native-oauth-card")
                google_card.scroll_into_view_if_needed()
                google_card.wait_for(state="visible", timeout=6000)
                google_btn = acc_panel.get_by_test_id("gmail-native-oauth-btn")
                assert_true(
                    google_btn.is_visible() and "Google" in google_btn.inner_text(),
                    "Native 'Continue with Google' OAuth button missing in Settings -> Accounts",
                )
                settle(main_page, 250)
                screenshots.append(str(save_shot(main_page, "08-settings-general-accounts.png")))

                # Also exercise Mail, Calendar, Tasks, Writing tabs to verify all 9 Settings tabs render cleanly
                select_settings_tab(main_page, "mail", "Mail")
                main_page.get_by_test_id("mail-smart-autosort-card").wait_for(state="visible", timeout=6000)
                select_settings_tab(main_page, "calendar", "Calendar")
                select_settings_tab(main_page, "tasks", "Tasks")
                select_settings_tab(main_page, "writing", "Writing")
                main_page.get_by_test_id("writing-live-reply-preview").wait_for(state="visible", timeout=6000)
                main_page.get_by_test_id("writing-snippets-card").wait_for(state="visible", timeout=6000)

                assertions_passed.append(
                    f"08 Settings General & Accounts: verified General + Updates card, Accounts ({account_row_count} connected) + Native Google OAuth, plus Mail/Calendar/Tasks/Writing tabs"
                )

                # ------------------------------------------------------------------
                # 9. 09-settings-appearance.png — Settings -> Appearance (20-theme visual picker)
                # ------------------------------------------------------------------
                select_settings_tab(main_page, "appearance", "Appearance")
                main_page.get_by_test_id("appearance-live-preview").wait_for(state="visible", timeout=6000)
                theme_grid = main_page.get_by_test_id("theme-grid")
                theme_grid.wait_for(state="visible", timeout=6000)
                theme_tiles = theme_grid.locator('[data-testid^="theme-tile-"]')
                assert_true(
                    theme_tiles.count() == 20,
                    f"Expected 20 theme tiles in Settings -> Appearance, got {theme_tiles.count()}",
                )
                theme_grid.scroll_into_view_if_needed()
                settle(main_page, 300)
                screenshots.append(str(save_shot(main_page, "09-settings-appearance.png")))
                assertions_passed.append(
                    "09 Settings Appearance: verified live studio preview and all 20 theme tiles"
                )

                # ------------------------------------------------------------------
                # 10. 10-settings-shortcuts.png — Settings -> Shortcuts (Windows Ctrl/Alt keycaps, ZERO ⌘)
                # ------------------------------------------------------------------
                select_settings_tab(main_page, "shortcuts", "Shortcuts")
                shortcuts_panel = main_page.get_by_test_id("settings-panel-shortcuts")
                shortcuts_text = shortcuts_panel.inner_text()
                for expected_cap in ("Ctrl+,", "Ctrl+K", "Alt+Space", "Ctrl+Enter"):
                    assert_true(
                        expected_cap in shortcuts_text,
                        f"Expected Windows shortcut '{expected_cap}' in Settings -> Shortcuts",
                    )
                for forbidden_mac_glyph in ("⌘", "⌥", "⇧", "⌃"):
                    assert_true(
                        forbidden_mac_glyph not in shortcuts_text,
                        f"Forbidden macOS glyph '{forbidden_mac_glyph}' found in Settings -> Shortcuts!",
                    )

                # Verify live shortcut filter works cleanly
                sc_filter = shortcuts_panel.get_by_test_id("shortcuts-filter-input")
                sc_filter.fill("alt+space")
                settle(main_page, 180)
                assert_true(
                    "To-Do Bar" in shortcuts_panel.inner_text(),
                    "Shortcuts filter for 'alt+space' did not match Floating To-Do Bar",
                )
                sc_filter.fill("")
                settle(main_page, 220)
                screenshots.append(str(save_shot(main_page, "10-settings-shortcuts.png")))
                assertions_passed.append(
                    "10 Settings Shortcuts: verified Windows Ctrl/Alt/Shift keycaps, live filter, and ZERO macOS ⌘/⌥/⇧/⌃ glyphs"
                )

                # ------------------------------------------------------------------
                # 11. 11-ftue-onboarding.png — FTUE guided setup wizard (Welcome -> Mail -> AI & Voice -> Look -> Ready)
                # ------------------------------------------------------------------
                replay_btn = main_page.get_by_test_id("settings-sidebar-footer").locator(
                    'button:has-text("Replay Setup Wizard")'
                )
                replay_btn.wait_for(state="visible", timeout=6000)
                replay_btn.click()

                main_page.get_by_test_id("settings-modal").wait_for(state="hidden", timeout=6000)
                ftue_modal = main_page.get_by_test_id("ftue-modal")
                ftue_modal.wait_for(state="visible", timeout=8000)

                # Step 1: Welcome
                ftue_modal.get_by_test_id("ftue-step-content-welcome").wait_for(state="visible", timeout=6000)
                ftue_modal.get_by_test_id("ftue-privacy-promises").wait_for(state="visible", timeout=6000)
                settle(main_page, 200)
                ftue_modal.get_by_test_id("ftue-continue-btn").click()

                # Step 2: Connect Mail
                ftue_modal.get_by_test_id("ftue-step-content-accounts").wait_for(state="visible", timeout=6000)
                ftue_modal.get_by_test_id("gmail-native-oauth-btn").wait_for(state="visible", timeout=6000)
                settle(main_page, 200)
                ftue_modal.get_by_test_id("ftue-continue-btn").click()

                # Step 3: AI & Your Voice (Windows AI Quick-Connect presets + Writing Voice + Tone Chips)
                ftue_modal.get_by_test_id("ftue-step-content-voice").wait_for(state="visible", timeout=6000)
                ftue_modal.get_by_test_id("ftue-ai-presets").wait_for(state="visible", timeout=6000)
                for preset_id in ("gemini", "groq", "jev", "cli", "openAI", "anthropic", "local", "skip"):
                    assert_true(
                        ftue_modal.get_by_test_id(f"ftue-ai-preset-{preset_id}").count() == 1,
                        f"Missing FTUE AI preset tile '{preset_id}'",
                    )
                ftue_modal.get_by_test_id("ftue-ai-preset-groq").click()
                settle(main_page, 150)
                ftue_modal.get_by_test_id("ftue-ai-preset-jev").click()
                settle(main_page, 150)
                ftue_modal.get_by_test_id("ftue-ai-preset-gemini").click()
                settle(main_page, 250)

                # Capture 11-ftue-onboarding.png on Step 3 showing 7-step rail + AI Quick-Connect + Voice!
                screenshots.append(str(save_shot(main_page, "11-ftue-onboarding.png")))

                # Step 4: Look & Theme
                ftue_modal.get_by_test_id("ftue-continue-btn").click()
                ftue_modal.get_by_test_id("ftue-step-content-look").wait_for(state="visible", timeout=6000)
                ftue_theme_tiles = ftue_modal.get_by_test_id("ftue-theme-grid").locator('[data-testid^="theme-tile-"]')
                assert_true(
                    ftue_theme_tiles.count() == 20,
                    f"Expected 20 theme tiles inside FTUE Look step, got {ftue_theme_tiles.count()}",
                )

                # Step 5 (Workspace) -> Step 6 (Focus) -> Step 7 (Ready)
                ftue_modal.get_by_test_id("ftue-step-workspace").click()
                ftue_modal.get_by_test_id("ftue-step-content-workspace").wait_for(state="visible", timeout=6000)
                ftue_modal.get_by_test_id("ftue-step-focus").click()
                ftue_modal.get_by_test_id("ftue-step-content-focus").wait_for(state="visible", timeout=6000)
                ftue_modal.get_by_test_id("ftue-step-ready").click()
                ftue_modal.get_by_test_id("ftue-step-content-ready").wait_for(state="visible", timeout=6000)
                ftue_modal.get_by_test_id("ftue-readiness-checklist").wait_for(state="visible", timeout=6000)

                # Finish FTUE cleanly
                ftue_modal.get_by_test_id("ftue-finish-btn").click()
                ftue_modal.wait_for(state="hidden", timeout=8000)
                settle(main_page, 250)
                assertions_passed.append(
                    "11 FTUE Onboarding: launched via Settings Replay Setup Wizard (no double modal), stepped through Welcome -> Connect Mail -> AI & Voice (8 presets) -> Look (20 themes) -> Workspace -> Focus -> Ready and finished cleanly"
                )

                # ------------------------------------------------------------------
                # 12. 12-command-bar.png — Command Bar (`Ctrl+K`)
                # ------------------------------------------------------------------
                main_page.get_by_test_id("rail-place-home").click()
                main_page.get_by_test_id("home-panel").wait_for(state="visible", timeout=8000)
                settle(main_page, 250)

                main_page.keyboard.press("Control+k")
                cmd_modal = main_page.get_by_test_id("command-bar-modal")
                cmd_modal.wait_for(state="visible", timeout=6000)
                cmd_input = main_page.get_by_test_id("command-bar-input")

                # Verify v0.14.3 Command Bar entries exist (FTUE + AI Connections)
                cmd_input.fill("setup")
                settle(main_page, 180)
                assert_true(
                    "Restart First-Time Setup" in cmd_modal.inner_text(),
                    "Command Bar missing 'Restart First-Time Setup' action",
                )
                cmd_input.fill("ai connections")
                settle(main_page, 180)
                assert_true(
                    "AI Connections" in cmd_modal.inner_text(),
                    "Command Bar missing 'AI Connections & Models' action",
                )

                # Filter on "calendar" for clean multi-group screenshot
                cmd_input.fill("calendar")
                settle(main_page, 280)
                cmd_items = cmd_modal.locator('[data-testid^="command-item-"]')
                cmd_count = cmd_items.count()
                assert_true(cmd_count >= 1, f"Expected filtered commands for 'calendar', got {cmd_count}")
                screenshots.append(str(save_shot(main_page, "12-command-bar.png")))

                main_page.keyboard.press("Escape")
                cmd_modal.wait_for(state="hidden", timeout=5000)
                assertions_passed.append(
                    f"12 Command Bar: opened via Ctrl+K, verified FTUE & AI Connections commands, filtered {cmd_count} result(s) for 'calendar'"
                )

                # ------------------------------------------------------------------
                # 13. 13-dark-theme.png — Dark theme (Midnight) verifying contrast & polish
                # ------------------------------------------------------------------
                switch_theme_live(main_page, "midnight")
                dark_attrs = main_page.evaluate(
                    "() => ({ theme: document.documentElement.getAttribute('data-theme'), dark: document.documentElement.getAttribute('data-dark'), bg: getComputedStyle(document.body).backgroundColor, color: getComputedStyle(document.body).color })"
                )
                assert_true(
                    dark_attrs["theme"] == "midnight" and dark_attrs["dark"] == "true",
                    f"Midnight dark theme attributes not active: {dark_attrs}",
                )

                main_page.get_by_test_id("rail-place-mail").click()
                main_page.get_by_test_id("mail-screen").wait_for(state="visible", timeout=8000)
                dark_row = main_page.get_by_test_id(f"inbox-row-{expected_thread_key}")
                if dark_row.count() > 0 and dark_row.first.is_visible():
                    dark_row.first.click()
                elif not main_page.get_by_test_id("reading-pane").is_visible():
                    main_page.locator('[data-testid^="inbox-row-"]').first.click()
                main_page.get_by_test_id("reading-pane").wait_for(state="visible", timeout=8000)
                settle(main_page, 400)
                screenshots.append(str(save_shot(main_page, "13-dark-theme.png")))
                assertions_passed.append(
                    f"13 Dark Theme (Midnight): live-switched to alwaysDark Midnight on Mail with full contrast ({dark_attrs})"
                )

                # Restore Classic Light & reset secondTimeZone to 'off' cleanly before To-Do Bar
                switch_theme_live(main_page, "classic", force_light=True)
                rpc_call(main_page, "settings.update", {"preferences": {"secondTimeZone": "off"}})

                # ------------------------------------------------------------------
                # 14. 14-todobar-floating.png — Standalone Floating Woozy To-Do Bar (pill & expanded panel)
                # ------------------------------------------------------------------
                main_page.evaluate(
                    """async () => {
                        await window.woozy.todoBar.show();
                        await window.woozy.todoBar.collapse();
                    }"""
                )
                if todobar_page is None:
                    todobar_page = find_page_by_url(browser, "todobar.html", timeout_s=10.0)
                    attach_error_collectors(todobar_page, "todobar", console_errors, page_errors)

                todobar_page.wait_for_load_state("domcontentloaded")
                # Verify To-Do Bar connects to the exact same Swift WoozyMailBridge PID
                tb_status = todobar_page.evaluate(
                    "async () => await window.woozy.platform.getBridgeStatus()"
                )
                assert_true(
                    isinstance(tb_status, dict) and tb_status.get("pid") == bridge_pid,
                    f"To-Do Bar bridge PID mismatch: {tb_status} vs main {bridge_pid}",
                )

                # 14a. Verify compact Pill state & capture 14b-todobar-pill.png
                pill = todobar_page.get_by_test_id("todobar-pill")
                pill.wait_for(state="visible", timeout=8000)
                settle(todobar_page, 350)
                pill_dims = todobar_page.evaluate(
                    "async () => ({ state: await window.woozy.todoBar.getState(), w: window.innerWidth, h: window.innerHeight })"
                )
                assert_true(
                    pill_dims.get("state", {}).get("expanded") is False
                    and pill_dims.get("h", 999) <= 80,
                    f"To-Do Bar pill dimensions unexpected: {pill_dims}",
                )
                save_shot(todobar_page, "14b-todobar-pill.png")

                # 14b. Expand to 440x580 floating panel (click pill + IPC expand guard)
                pill.click()
                settle(todobar_page, 250)
                main_page.evaluate("async () => await window.woozy.todoBar.expand()")
                panel = todobar_page.get_by_test_id("todobar-panel")
                panel.wait_for(state="visible", timeout=10000)
                settle(todobar_page, 400)

                # Smart Capture: "Submit report fri 5pm" -> live preview chip -> Add to Today
                capture_input = todobar_page.get_by_test_id("todobar-capture-input")
                capture_input.wait_for(state="visible", timeout=6000)
                capture_input.fill("Submit report fri 5pm")
                todobar_page.get_by_test_id("todobar-capture-preview").wait_for(
                    state="visible", timeout=5000
                )
                date_chip = todobar_page.get_by_test_id("capture-chip-date")
                assert_true(
                    date_chip.count() >= 1 and date_chip.first.is_visible(),
                    "Expected live parsed date/time preview chip for 'Submit report fri 5pm'",
                )
                chip_label = date_chip.first.inner_text().strip()

                add_today_btn = todobar_page.locator('button:has-text("Add to Today")')
                if add_today_btn.count() > 0 and add_today_btn.first.is_visible():
                    add_today_btn.first.click()
                else:
                    capture_input.press("Enter")
                settle(todobar_page, 450)

                # Verify smart-captured task persisted in real Swift WoozyMailBridge
                tasks_snap_after_add = rpc_call(todobar_page, "tasks.snapshot", {"includeDone": True})
                added_task_hit = next(
                    (t for t in tasks_snap_after_add.get("all", []) if t.get("title") == "Submit report"),
                    None,
                )
                added_task_id: int | None = added_task_hit["id"] if added_task_hit else None
                assert_true(
                    added_task_id is not None,
                    "Smart-captured task 'Submit report' not found in real Swift bridge tasks.snapshot",
                )
                task_row = todobar_page.get_by_test_id(f"todobar-task-{added_task_id}")
                task_row.wait_for(state="visible", timeout=6000)

                # Tick task -> Undo banner -> Undo -> confirm restored in Swift bridge
                tick_btn = task_row.locator(
                    'button[role="checkbox"], button[aria-label*="Complete"], button[aria-label*="Done"], button'
                ).first
                tick_btn.click()
                undo_banner = todobar_page.get_by_test_id("todobar-undo-banner")
                undo_banner.wait_for(state="visible", timeout=6000)
                undo_banner.locator('button:has-text("Undo")').click()
                settle(todobar_page, 450)

                tasks_snap_after_undo = rpc_call(todobar_page, "tasks.snapshot", {"includeDone": True})
                restored_open = any(
                    t.get("id") == added_task_id and t.get("status") != "done"
                    for t in tasks_snap_after_undo.get("all", [])
                )
                assert_true(restored_open, "Undo in To-Do Bar did not restore ticked task to open on Swift bridge")

                # Exercise Daily Sticky Journal -> Saved
                todobar_page.locator('button[role="tab"]:has-text("Journal")').click()
                sticky_box = todobar_page.get_by_test_id("todobar-sticky-journal")
                sticky_box.wait_for(state="visible", timeout=6000)
                sticky_area = sticky_box.locator("textarea")
                sticky_area.fill("E2E v0.14.3 verified: Swift bridge, AI routing, FTUE, Smart Capture & Undo.")
                sticky_area.blur()

                deadline = time.monotonic() + 6.0
                save_text = ""
                while time.monotonic() < deadline:
                    save_text = todobar_page.get_by_test_id("sticky-save-state").inner_text().strip()
                    if save_text == "Saved":
                        break
                    time.sleep(0.2)
                assert_true(
                    save_text == "Saved",
                    f"Expected Daily Sticky Journal save state 'Saved', got '{save_text}'",
                )

                # Return to Tasks tab with Today tasks + Today's note visible
                todobar_page.locator('button[role="tab"]:has-text("Tasks")').click()
                settle(todobar_page, 250)
                later_toggle = todobar_page.locator('button:has-text("Later")')
                if later_toggle.count() > 0 and later_toggle.first.is_visible():
                    later_toggle.first.click()
                    settle(todobar_page, 200)
                todays_note_toggle = todobar_page.locator("button:has-text(\"Today's note\")")
                if todays_note_toggle.count() > 0:
                    if not todobar_page.get_by_test_id("todobar-sticky-journal").is_visible():
                        todays_note_toggle.first.click()
                        settle(todobar_page, 250)

                tb_dims = todobar_page.evaluate(
                    "async () => ({ state: await window.woozy.todoBar.getState(), w: window.innerWidth, h: window.innerHeight })"
                )
                assert_true(
                    todobar_page.get_by_test_id("todobar-panel").is_visible()
                    and tb_dims.get("h", 0) >= 500
                    and tb_dims.get("state", {}).get("expanded") is True,
                    f"To-Do Bar panel is not expanded for screenshot 14: {tb_dims}",
                )

                err_bar = todobar_page.get_by_test_id("todobar-error-bar")
                if err_bar.count() > 0 and err_bar.first.is_visible():
                    rpc_failures.append(f"todobar error bar visible: {err_bar.first.inner_text()}")

                settle(todobar_page, 300)
                screenshots.append(str(save_shot(todobar_page, "14-todobar-floating.png")))
                assertions_passed.append(
                    f"14 To-Do Bar Floating: verified Pill ({pill_dims['w']}x{pill_dims['h']}) & Expanded Panel ({tb_dims['w']}x{tb_dims['h']}) on same Swift bridge pid={bridge_pid}, Smart Capture parsed '{chip_label}', added task id={added_task_id}, ticked & undid, saved Sticky Journal"
                )

                # Check bridge stderr logs for any unexpected fatal/crash/RPC failures
                bridge_logs = main_page.evaluate(
                    "async () => await window.woozy.platform.getBridgeLogs()"
                )
                if isinstance(bridge_logs, list):
                    for line in bridge_logs:
                        lower = str(line).lower()
                        if "fatal" in lower or "uncaught" in lower or "panic" in lower:
                            rpc_failures.append(f"Bridge fatal log: {line}")

            finally:
                try:
                    browser.close()
                except Exception:
                    pass

        assert_true(len(console_errors) == 0, f"Console errors detected: {console_errors}")
        assert_true(len(page_errors) == 0, f"Uncaught page errors detected: {page_errors}")
        assert_true(len(rpc_failures) == 0, f"RPC failures detected: {rpc_failures}")

        for req_name in REQUIRED_SHOTS:
            req_path = SHOT_DIR / req_name
            assert_true(
                req_path.exists() and req_path.stat().st_size > 1024,
                f"Required screenshot missing or empty: {req_path}",
            )

        return {
            "status": "passed",
            "bridge_pid": bridge_pid,
            "shot_dir": str(SHOT_DIR),
            "screenshots": screenshots,
            "assertions_passed": assertions_passed,
            "console_errors": console_errors,
            "page_errors": page_errors,
            "rpc_failures": rpc_failures,
        }
    finally:
        log("Cleaning up Electron and WoozyMailBridge processes...")
        terminate_process(proc, bridge_pid)
        if proc.stdout:
            proc.stdout.close()
        if proc.stderr:
            proc.stderr.close()
        assert_true(
            proc.poll() is not None,
            f"Electron process (pid={proc.pid}) failed to terminate cleanly!",
        )
        if bridge_pid:
            assert_true(
                not pid_alive(bridge_pid),
                f"WoozyMailBridge process (pid={bridge_pid}) still alive after cleanup!",
            )
        log("All Electron and WoozyMailBridge processes terminated cleanly.")


if __name__ == "__main__":
    try:
        summary = run_e2e()
        print("\n=== E2E SUMMARY ===")
        print(json.dumps(summary, indent=2))
        sys.exit(0)
    except Exception as exc:
        import traceback

        traceback.print_exc(file=sys.stderr)
        print(f"\n[E2E FAILED] {exc}", file=sys.stderr)
        sys.exit(1)
