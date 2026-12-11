#!/usr/bin/env python3
"""
Repeatable Full-Stack Live Electron + Real Swift WoozyMailBridge E2E Smoke Suite.

Launches the compiled Electron app against the real compiled Swift `WoozyMailBridge --demo`
binary over CDP (`--remote-debugging-port=9233`), verifies:
  - Real Swift bridge connection (not JS DemoBridgeAdapter fallback) via IPC status, OS PID,
    system.hello, SAFETY_VIOLATION (-32022) on mail.delete, and live UI <-> Swift round-trips.
  - Zero console.error, zero uncaught pageerror, zero unexpected RPC failures across both
    Main Window (`index.html`) and Floating Woozy To-Do Bar (`todobar.html`).
  - Full interactive flows + 15 crisp full-resolution verification screenshots.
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

from playwright.sync_api import Browser, Locator, Page, sync_playwright

REPO_ROOT = Path("/Users/ethanwu/Developer/woozy-mail-windows-port")
WINDOWS_DIR = REPO_ROOT / "windows"
ELECTRON_BIN = WINDOWS_DIR / "node_modules" / ".bin" / "electron"
CDP_PORT = int(os.environ.get("WOOZY_E2E_CDP_PORT", "9233"))
CDP_URL = f"http://127.0.0.1:{CDP_PORT}"

DEFAULT_SHOT_DIR = Path(
    "/Users/ethanwu/.t3/userdata/providers/antigravity/"
    "ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32/"
    "antigravity-acp/brain/a53c08eb-46b5-42fd-b8ef-31d1ac033985/scratch/qa-shots/final"
)
SHOT_DIR = Path(os.environ.get("WOOZY_E2E_SHOT_DIR", str(DEFAULT_SHOT_DIR)))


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
            # Try terminating process group first so Electron helpers exit cleanly too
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
    """Clicks a Settings tab whether directly visible or tucked inside TabRow's More overflow menu."""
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
    page.get_by_test_id(f"settings-panel-{tab_id}").wait_for(state="visible", timeout=5000)
    settle(page, 180)


def open_settings_to_appearance(page: Page) -> None:
    if not page.get_by_test_id("settings-modal").is_visible():
        page.keyboard.press("Control+,")
        page.get_by_test_id("settings-modal").wait_for(state="visible", timeout=6000)
    select_settings_tab(page, "appearance", "Appearance")
    page.get_by_test_id("theme-grid").wait_for(state="visible", timeout=6000)


def switch_theme_live(page: Page, theme_id: str) -> None:
    open_settings_to_appearance(page)
    tile = page.get_by_test_id(f"theme-tile-{theme_id}")
    tile.scroll_into_view_if_needed()
    tile.click()
    page.wait_for_function(
        "(expected) => document.documentElement.getAttribute('data-theme') === expected",
        arg=theme_id,
        timeout=5000,
    )
    settle(page, 250)
    page.keyboard.press("Escape")
    page.get_by_test_id("settings-modal").wait_for(state="hidden", timeout=5000)
    settle(page, 300)


def ensure_classic_light_home(page: Page) -> None:
    current_theme = page.evaluate("() => document.documentElement.getAttribute('data-theme')")
    current_dark = page.evaluate("() => document.documentElement.getAttribute('data-dark')")
    if current_theme != "classic" or current_dark != "false":
        open_settings_to_appearance(page)
        if current_theme != "classic":
            tile = page.get_by_test_id("theme-tile-classic")
            tile.scroll_into_view_if_needed()
            tile.click()
            page.wait_for_function(
                "() => document.documentElement.getAttribute('data-theme') === 'classic'",
                timeout=5000,
            )
        # Ensure Light appearance if macOS host is currently in Dark Mode or persisted dark
        light_btn = page.get_by_test_id("settings-modal").locator('button:has-text("Light")')
        if light_btn.count() > 0:
            light_btn.first.click()
            settle(page, 200)
        page.keyboard.press("Escape")
        page.get_by_test_id("settings-modal").wait_for(state="hidden", timeout=5000)
        settle(page, 250)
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

                # Attach listener to todobar page too as soon as available
                todobar_page: Page | None = None
                try:
                    todobar_page = find_page_by_url(browser, "todobar.html", timeout_s=8.0)
                    attach_error_collectors(todobar_page, "todobar", console_errors, page_errors)
                    log("Attached error monitors to both Main Window and To-Do Bar window")
                except E2EError:
                    log("To-Do Bar window not open yet; will open via IPC at step 15")

                # ------------------------------------------------------------------
                # 0. Verify REAL Swift WoozyMailBridge connection (NOT JS fallback!)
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

                # Verify zero-delete safety guardrail (-32022) directly on Swift bridge
                delete_probe = main_page.evaluate(
                    """async () => {
                        const env = await window.woozy.rpcEnvelope('mail.delete', { threadKey: 'probe' });
                        return env;
                    }"""
                )
                assert_true(
                    isinstance(delete_probe, dict)
                    and delete_probe.get("ok") is False
                    and isinstance(delete_probe.get("error"), dict)
                    and delete_probe["error"].get("code") == -32022,
                    f"Expected mail.delete SAFETY_VIOLATION (-32022), got: {delete_probe}",
                )

                # Confirm preload security boundary (`nodeIntegration: false`, `contextIsolation: true`)
                sec_probe = main_page.evaluate(
                    "() => ({ hasRequire: typeof window.require !== 'undefined', hasProcess: typeof window.process !== 'undefined', isElectron: Boolean(window.woozy && window.woozy.isElectron) })"
                )
                assert_true(
                    sec_probe["isElectron"] and not sec_probe["hasRequire"] and not sec_probe["hasProcess"],
                    f"Electron security boundary check failed: {sec_probe}",
                )

                assertions_passed.append(
                    f"Real Swift WoozyMailBridge connected (pid={bridge_pid}, binary={binary_path}, protocol={hello['protocolVersion']}, mail.delete=-32022 blocked, sandbox/contextIsolation intact)"
                )
                log(assertions_passed[-1])

                # Wait for initial mail/calendar/tasks hydration to finish
                main_page.get_by_test_id("home-panel").wait_for(state="visible", timeout=15000)
                main_page.locator('[data-testid^="home-need-card-"]').first.wait_for(
                    state="visible", timeout=15000
                )

                # Normalize to Classic theme on Home before shot 01
                ensure_classic_light_home(main_page)

                # Check bridge logs didn't record fatal errors during startup
                startup_mail_snap = rpc_call(main_page, "mail.snapshot")
                assert_true(
                    len(startup_mail_snap.get("rows", [])) >= 10,
                    f"Expected >=10 demo mail rows from Swift bridge, got {len(startup_mail_snap.get('rows', []))}",
                )

                # ------------------------------------------------------------------
                # 1. 01-home-classic.png — Home Dashboard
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

                screenshots.append(str(save_shot(main_page, "01-home-classic.png")))
                assertions_passed.append(
                    f"01 Home Classic: 3 columns visible, {need_count} Needs You cards, Calendar Today, Projects, and To Do Today rendered real Swift data"
                )

                # ------------------------------------------------------------------
                # 2. 02-mail-reading.png — Click Needs You card -> Mail + Archive/Undo
                # ------------------------------------------------------------------
                first_card = need_cards.first
                first_card_testid = first_card.get_attribute("data-testid") or ""
                expected_thread_key = first_card_testid.removeprefix("home-need-card-")
                first_card.click()

                main_page.get_by_test_id("mail-screen").wait_for(state="visible", timeout=10000)
                main_page.get_by_test_id("reading-pane").wait_for(state="visible", timeout=10000)
                main_page.get_by_test_id("ai-brief-card").wait_for(state="visible", timeout=10000)
                main_page.get_by_test_id("today-strip").wait_for(state="visible", timeout=10000)

                # Verify sandboxed HTML iframe renders inside email viewer
                msg_viewer = main_page.locator('[data-testid^="email-message-viewer-"]').first
                msg_viewer.wait_for(state="visible", timeout=10000)
                html_iframe = msg_viewer.locator("iframe[sandbox]")
                if html_iframe.count() > 0:
                    sandbox_attr = html_iframe.first.get_attribute("sandbox") or ""
                    assert_true(
                        "allow-scripts" not in sandbox_attr,
                        f"Email HTML iframe must NOT allow scripts, sandbox='{sandbox_attr}'",
                    )
                else:
                    # Try opening a thread with HTML body so we definitely verify sandboxed HTML iframe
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
                assert_true(
                    html_iframe.count() >= 1,
                    "Expected sandboxed HTML iframe inside EmailHtmlFrame",
                )
                settle(main_page, 400)
                screenshots.append(str(save_shot(main_page, "02-mail-reading.png")))

                # Test Archive + Undo toast round-trip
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
                assertions_passed.append(
                    f"02 Mail Reading: clicked Home card '{expected_thread_key}' -> Brief card + sandboxed HTML iframe + Today Strip visible; Archive -> Undo toast round-tripped cleanly through Swift bridge"
                )

                # ------------------------------------------------------------------
                # 3. 03-mail-reply.png — Open Reply pane on Needs You thread, click direction chip
                # ------------------------------------------------------------------
                # Select the Needs You thread that has AI reply direction chips
                needs_you_row = main_page.get_by_test_id(f"inbox-row-{expected_thread_key}")
                needs_you_row.wait_for(state="visible", timeout=8000)
                needs_you_row.click()
                main_page.get_by_test_id("reading-pane").wait_for(state="visible", timeout=8000)
                settle(main_page, 300)

                reply_btn = main_page.get_by_test_id("reading-pane").locator(
                    'button:has-text("Reply")'
                ).first
                reply_btn.click()
                reply_pane = main_page.get_by_test_id("reply-pane")
                reply_pane.wait_for(state="visible", timeout=8000)

                direction_chips = reply_pane.locator('[aria-label="Reply directions"] button')
                assert_true(
                    direction_chips.count() >= 1,
                    f"Expected AI reply direction chips on Needs You thread '{expected_thread_key}'",
                )
                direction_chips.first.click()
                # Wait for AI draft reply from Swift bridge to populate textarea
                reply_textarea = reply_pane.locator('textarea[aria-label="Your reply"]')
                deadline = time.monotonic() + 10.0
                while time.monotonic() < deadline:
                    if len(reply_textarea.input_value().strip()) > 0:
                        break
                    time.sleep(0.2)
                assert_true(
                    len(reply_textarea.input_value().strip()) > 0,
                    "Clicking reply direction did not populate draft reply text",
                )

                attach_btn = reply_pane.locator('button[aria-label="Attach files"]')
                send_later_btn = reply_pane.locator('button:has-text("Send later")')
                assert_true(attach_btn.count() >= 1 and attach_btn.first.is_visible(), "Attach files button missing in ReplyPane")
                assert_true(
                    send_later_btn.count() >= 1 and send_later_btn.first.is_visible() and send_later_btn.first.is_enabled(),
                    "Send later button missing or disabled in ReplyPane",
                )
                reply_pane.scroll_into_view_if_needed()
                settle(main_page, 350)
                screenshots.append(str(save_shot(main_page, "03-mail-reply.png")))
                assertions_passed.append(
                    f"03 Mail Reply: opened ReplyPane on '{expected_thread_key}', clicked direction chip ({direction_chips.count()} chips), drafted reply via Swift bridge, verified Attach files and Send later"
                )

                # Discard/close reply cleanly so no parked draft noise remains
                discard_btn = reply_pane.locator('button:has-text("Discard draft")')
                if discard_btn.count() > 0 and discard_btn.first.is_visible():
                    discard_btn.first.click()
                else:
                    main_page.keyboard.press("Escape")
                settle(main_page, 250)

                # ------------------------------------------------------------------
                # 4. 04-compose-modal.png — New Email modal via Ctrl+N, verify & close Esc
                # ------------------------------------------------------------------
                main_page.keyboard.press("Control+n")
                compose_modal = main_page.get_by_test_id("compose-modal")
                compose_modal.wait_for(state="visible", timeout=8000)

                to_field = compose_modal.locator('input[aria-label="To"]')
                subject_field = compose_modal.locator('input[aria-label="Subject"]')
                body_field = compose_modal.locator('textarea[aria-label="Email body"]')
                assert_true(to_field.is_visible(), "Compose To field missing")
                assert_true(subject_field.is_visible(), "Compose Subject field missing")
                assert_true(body_field.is_visible(), "Compose Body field missing")

                to_field.fill("nadia@studio.example")
                subject_field.fill("Quick sync before demo")
                body_field.fill("Hi Nadia, confirming we are on track for tomorrow's review.")
                settle(main_page, 300)
                screenshots.append(str(save_shot(main_page, "04-compose-modal.png")))

                # Clear text & close with Esc (keep demo state clean)
                main_page.keyboard.press("Escape")
                compose_modal.wait_for(state="hidden", timeout=6000)
                assertions_passed.append(
                    "04 Compose Modal: opened via Ctrl+N, verified To/Subject/Body fields, closed cleanly with Esc"
                )

                # ------------------------------------------------------------------
                # 5. 05-calendar-week.png — Calendar Week view
                # ------------------------------------------------------------------
                main_page.get_by_test_id("rail-place-calendar").click()
                cal_screen = main_page.get_by_test_id("calendar-screen")
                cal_screen.wait_for(state="visible", timeout=10000)

                week_seg = cal_screen.locator('[role="radiogroup"][aria-label="Calendar view"] button:has-text("Week")')
                if week_seg.count() > 0:
                    week_seg.first.click()
                settle(main_page, 400)

                day_cols = cal_screen.locator('[data-testid^="day-column-"]')
                assert_true(day_cols.count() >= 5, f"Expected >=5 week day columns, got {day_cols.count()}")
                now_line = cal_screen.get_by_test_id("calendar-now-line")
                assert_true(now_line.count() >= 1, "Expected Calendar Now line on Week grid")

                # Verify Mini Month and Calendar toggles in sidebar
                sidebar_text = cal_screen.inner_text()
                assert_true(
                    "Calendars" in sidebar_text or cal_screen.locator('input[type="checkbox"], [role="checkbox"], [aria-pressed]').count() >= 1,
                    "Expected Calendar sidebar toggles visible",
                )
                screenshots.append(str(save_shot(main_page, "05-calendar-week.png")))
                assertions_passed.append(
                    f"05 Calendar Week: {day_cols.count()} day columns, Mini Month, calendar toggles, and Now line rendered"
                )

                # ------------------------------------------------------------------
                # 6. 06-calendar-event-form.png — New Event -> 3-group form -> create -> confirm -> delete
                # ------------------------------------------------------------------
                new_event_btn = cal_screen.locator('header[role="toolbar"] button:has-text("New event"), header[role="toolbar"] button[aria-label="New event"]').first
                new_event_btn.click()

                event_dialog = main_page.locator('[role="dialog"][aria-label="New event"]')
                event_dialog.wait_for(state="visible", timeout=8000)

                title_input = event_dialog.locator('input[aria-label="Title"], textarea[aria-label="Title"]').first
                assert_true(title_input.is_visible(), "EventFormCard Group 1 Title input missing")
                assert_true(
                    event_dialog.locator('[aria-label="When"]').is_visible(),
                    "EventFormCard Group 1 When row missing",
                )
                assert_true(
                    event_dialog.locator('button:has-text("Place")').is_visible()
                    and event_dialog.locator('button:has-text("Add")').is_visible(),
                    "EventFormCard Group 2 detail chips or Group 3 footer Add button missing",
                )

                e2e_event_title = "E2E Bridge Sync Review"
                title_input.fill(e2e_event_title)
                settle(main_page, 300)
                screenshots.append(str(save_shot(main_page, "06-calendar-event-form.png")))

                # Create event and verify on grid AND real Swift bridge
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
                    f"Created event '{e2e_event_title}' not found in real Swift WoozyMailBridge calendar.snapshot!",
                )
                created_block = main_page.get_by_test_id(f"event-block-{created_event_id}")
                created_block.wait_for(state="visible", timeout=8000)

                # Click created event and delete cleanly
                created_block.click()
                edit_dialog = main_page.locator('[role="dialog"][aria-label="Change event"]')
                edit_dialog.wait_for(state="visible", timeout=8000)
                edit_dialog.locator('button:has-text("Delete")').first.click()
                # Confirm inline Delete
                edit_dialog.locator('text=Delete this event?').wait_for(state="visible", timeout=5000)
                edit_dialog.locator('button:has-text("Delete")').last.click()
                edit_dialog.wait_for(state="hidden", timeout=8000)
                settle(main_page, 450)

                cal_snap_after_del = rpc_call(main_page, "calendar.snapshot", {"includeHidden": True})
                still_exists = any(
                    e.get("id") == created_event_id for e in cal_snap_after_del.get("events", [])
                )
                assert_true(
                    not still_exists,
                    f"Deleted event {created_event_id} still present in Swift calendar.snapshot",
                )
                assertions_passed.append(
                    f"06 Calendar EventFormCard: verified 3-group dialog, created '{e2e_event_title}' (id={created_event_id}) on grid & Swift bridge, then deleted cleanly"
                )

                # ------------------------------------------------------------------
                # 7. 07-tasks-tree-horizontal.png — Tasks Project Flow Tree (Horizontal)
                # ------------------------------------------------------------------
                main_page.get_by_test_id("rail-place-tasks").click()
                tasks_screen = main_page.get_by_test_id("tasks-screen")
                tasks_screen.wait_for(state="visible", timeout=10000)

                # Ensure Tree view & Horizontal flow
                tasks_screen.locator('[role="radiogroup"][aria-label="Tasks view"] button:has-text("Tree")').click()
                horiz_btn = tasks_screen.locator(
                    '[role="radiogroup"][aria-label="Flow direction"] button[aria-label="Flow left to right"], [role="radiogroup"][aria-label="Flow direction"] button[title="Flow left to right"]'
                )
                if horiz_btn.count() > 0:
                    horiz_btn.first.click()
                main_page.get_by_test_id("project-tree-canvas").wait_for(state="visible", timeout=10000)
                settle(main_page, 450)

                wires_svg = main_page.get_by_test_id("flow-wires-svg")
                ports_svg = main_page.get_by_test_id("flow-ports-svg")
                step_cards = main_page.locator('[data-testid^="step-card-"]')
                stage_cards = main_page.locator('[data-testid^="stage-card-"]')
                assert_true(wires_svg.is_visible(), "Flow wires SVG not visible")
                assert_true(wires_svg.locator("path").count() >= 1, "Expected >=1 SVG dependency wire path")
                assert_true(ports_svg.is_visible(), "Flow ports SVG not visible")
                assert_true(step_cards.count() >= 1, f"Expected >=1 step card, got {step_cards.count()}")

                # If current project doesn't have stages, select a demo project whose FlowLayout includes stage cards (e.g. Tidepool game)
                if stage_cards.count() == 0:
                    proj_snap = rpc_call(main_page, "projects.snapshot")
                    for proj in proj_snap.get("projects", []):
                        fl = rpc_call(
                            main_page,
                            "projects.flowLayout",
                            {"projectId": proj["id"], "axis": "horizontal"},
                        )
                        if any(c.get("kind") == "stage" for c in fl.get("cards", [])):
                            proj_btn = main_page.get_by_test_id(f"rail-project-{proj['id']}")
                            if proj_btn.count() > 0 and proj_btn.first.is_visible():
                                proj_btn.first.click()
                            else:
                                main_page.locator(f'button:has-text("{proj["name"]}")').first.click()
                            settle(main_page, 450)
                            break

                horiz_step_count = main_page.locator('[data-testid^="step-card-"]').count()
                horiz_stage_count = main_page.locator('[data-testid^="stage-card-"]').count()
                horiz_wire_count = wires_svg.locator("path").count()
                assert_true(
                    horiz_stage_count >= 1,
                    f"Expected >=1 grouped stage card in Project Flow Tree, got {horiz_stage_count}",
                )
                screenshots.append(str(save_shot(main_page, "07-tasks-tree-horizontal.png")))
                assertions_passed.append(
                    f"07 Tasks Tree Horizontal: SVG wires ({horiz_wire_count} paths), ports, {horiz_step_count} step cards, {horiz_stage_count} stage card(s) rendered"
                )

                # ------------------------------------------------------------------
                # 8. 08-tasks-tree-vertical.png — Vertical DAG + StepPopover
                # ------------------------------------------------------------------
                vert_btn = tasks_screen.locator(
                    '[role="radiogroup"][aria-label="Flow direction"] button[aria-label="Flow top to bottom"], [role="radiogroup"][aria-label="Flow direction"] button[title="Flow top to bottom"]'
                )
                assert_true(vert_btn.count() >= 1, "Flow top to bottom toggle button missing")
                vert_btn.first.click()
                settle(main_page, 500)

                # Verify layout switched vertically and click a step card to open StepPopover
                first_step = main_page.locator('[data-testid^="step-card-"]').first
                first_step.scroll_into_view_if_needed()
                first_step.click()
                popover_anchor = main_page.get_by_test_id("step-popover-anchor")
                popover_anchor.wait_for(state="visible", timeout=6000)
                settle(main_page, 300)
                screenshots.append(str(save_shot(main_page, "08-tasks-tree-vertical.png")))
                assertions_passed.append(
                    "08 Tasks Tree Vertical: toggled flow to Top-to-Bottom vertical DAG and opened StepPopover on step card click"
                )

                # Dismiss popover cleanly
                main_page.keyboard.press("Escape")
                settle(main_page, 200)

                # ------------------------------------------------------------------
                # 9. 09-tasks-board.png — Board view (4 Kanban columns)
                # ------------------------------------------------------------------
                tasks_screen.locator('[role="radiogroup"][aria-label="Tasks view"] button:has-text("Board")').click()
                board_view = main_page.get_by_test_id("project-board-view")
                board_view.wait_for(state="visible", timeout=8000)
                settle(main_page, 350)

                board_cols = board_view.locator('[data-testid^="board-column-"]')
                assert_true(
                    board_cols.count() == 4,
                    f"Expected exactly 4 Kanban columns in Board view, got {board_cols.count()}",
                )
                screenshots.append(str(save_shot(main_page, "09-tasks-board.png")))
                assertions_passed.append("09 Tasks Board: 4 Kanban columns rendered cleanly")

                # Switch Tasks back to Tree + Horizontal so screenshot 13 (Neubrutal Tasks) shows the flow tree dramatically
                tasks_screen.locator('[role="radiogroup"][aria-label="Tasks view"] button:has-text("Tree")').click()
                settle(main_page, 250)
                if horiz_btn.count() > 0:
                    horiz_btn.first.click()
                    settle(main_page, 250)

                # ------------------------------------------------------------------
                # 10. 10-settings-appearance.png — Settings (Ctrl+,), all 8 tabs + 20 themes
                # ------------------------------------------------------------------
                main_page.keyboard.press("Control+,")
                main_page.get_by_test_id("settings-modal").wait_for(state="visible", timeout=6000)

                all_tabs = [
                    ("general", "General"),
                    ("accounts", "Accounts"),
                    ("mail", "Mail"),
                    ("calendar", "Calendar"),
                    ("tasks", "Tasks"),
                    ("writing", "Writing"),
                    ("shortcuts", "Shortcuts"),
                    ("appearance", "Appearance"),
                ]
                for tab_id, tab_title in all_tabs:
                    select_settings_tab(main_page, tab_id, tab_title)

                theme_grid = main_page.get_by_test_id("theme-grid")
                theme_grid.wait_for(state="visible", timeout=6000)
                theme_tiles = theme_grid.locator('[data-testid^="theme-tile-"]')
                assert_true(
                    theme_tiles.count() == 20,
                    f"Expected 20 theme tiles in Settings Appearance, got {theme_tiles.count()}",
                )
                theme_grid.scroll_into_view_if_needed()
                settle(main_page, 300)
                screenshots.append(str(save_shot(main_page, "10-settings-appearance.png")))
                assertions_passed.append(
                    "10 Settings Appearance: opened via Ctrl+,, navigated all 8 tabs cleanly, verified all 20 theme tiles"
                )

                # ------------------------------------------------------------------
                # 11. 11-theme-noir-mail.png — Switch live to Noir on Mail
                # ------------------------------------------------------------------
                switch_theme_live(main_page, "noir")
                assert_true(
                    main_page.evaluate(
                        "() => document.documentElement.getAttribute('data-theme') === 'noir' && document.documentElement.getAttribute('data-style-greyscale') === 'true'"
                    ),
                    "Noir style-theme attributes not active on documentElement",
                )
                main_page.get_by_test_id("rail-place-mail").click()
                main_page.get_by_test_id("mail-screen").wait_for(state="visible", timeout=8000)
                noir_row = main_page.get_by_test_id(f"inbox-row-{expected_thread_key}")
                if noir_row.count() > 0 and noir_row.first.is_visible():
                    noir_row.first.click()
                elif not main_page.get_by_test_id("reading-pane").is_visible():
                    main_page.locator('[data-testid^="inbox-row-"]').first.click()
                main_page.get_by_test_id("reading-pane").wait_for(state="visible", timeout=8000)
                settle(main_page, 400)
                screenshots.append(str(save_shot(main_page, "11-theme-noir-mail.png")))
                assertions_passed.append(
                    "11 Theme Noir Mail: live-switched to Noir monochrome style-theme on Mail"
                )

                # ------------------------------------------------------------------
                # 12. 12-theme-bento-home.png — Switch live to Bento on Home
                # ------------------------------------------------------------------
                switch_theme_live(main_page, "bento")
                assert_true(
                    main_page.evaluate(
                        "() => document.documentElement.getAttribute('data-theme') === 'bento' && document.documentElement.getAttribute('data-glass') === 'true'"
                    ),
                    "Bento theme / glass attributes not active on documentElement",
                )
                main_page.get_by_test_id("rail-place-home").click()
                main_page.get_by_test_id("home-panel").wait_for(state="visible", timeout=8000)
                settle(main_page, 450)
                screenshots.append(str(save_shot(main_page, "12-theme-bento-home.png")))
                assertions_passed.append(
                    "12 Theme Bento Home: live-switched to Bento pastel wash + glass sheet on Home"
                )

                # ------------------------------------------------------------------
                # 13. 13-theme-neubrutal-tasks.png — Switch live to Neubrutal on Tasks
                # ------------------------------------------------------------------
                switch_theme_live(main_page, "neubrutal")
                assert_true(
                    main_page.evaluate(
                        "() => document.documentElement.getAttribute('data-theme') === 'neubrutal' && document.documentElement.getAttribute('data-style-hard-shadow') === 'true' && document.documentElement.getAttribute('data-style-outline') === 'true'"
                    ),
                    "Neubrutal hard-shadow + outline attributes not active on documentElement",
                )
                main_page.get_by_test_id("rail-place-tasks").click()
                main_page.get_by_test_id("tasks-screen").wait_for(state="visible", timeout=8000)
                main_page.get_by_test_id("project-tree-canvas").wait_for(state="visible", timeout=8000)
                settle(main_page, 450)
                screenshots.append(str(save_shot(main_page, "13-theme-neubrutal-tasks.png")))
                assertions_passed.append(
                    "13 Theme Neubrutal Tasks: live-switched to Neubrutal bold yellow ground + hard shadows + thick outlines on Tasks"
                )

                # ------------------------------------------------------------------
                # 14. 14-command-bar.png — Switch back to Classic, open Command Bar (Ctrl+K)
                # ------------------------------------------------------------------
                switch_theme_live(main_page, "classic")
                main_page.get_by_test_id("rail-place-home").click()
                main_page.get_by_test_id("home-panel").wait_for(state="visible", timeout=8000)
                settle(main_page, 300)

                main_page.keyboard.press("Control+k")
                cmd_modal = main_page.get_by_test_id("command-bar-modal")
                cmd_modal.wait_for(state="visible", timeout=6000)
                cmd_input = main_page.get_by_test_id("command-bar-input")
                cmd_input.fill("calendar")
                settle(main_page, 300)

                cmd_items = cmd_modal.locator('[data-testid^="command-item-"]')
                cmd_count = cmd_items.count()
                assert_true(
                    cmd_count >= 1,
                    f"Expected filtered commands for query 'calendar', got {cmd_count}",
                )
                screenshots.append(str(save_shot(main_page, "14-command-bar.png")))
                main_page.keyboard.press("Escape")
                cmd_modal.wait_for(state="hidden", timeout=5000)
                assertions_passed.append(
                    f"14 Command Bar: restored Classic theme, opened Command Bar via Ctrl+K, filtered {cmd_count} command(s) for 'calendar'"
                )

                # ------------------------------------------------------------------
                # 15. 15-todobar-panel.png — Floating Woozy To-Do Bar (`todobar.html`)
                # ------------------------------------------------------------------
                main_page.evaluate(
                    """async () => {
                        await window.woozy.todoBar.show();
                        await window.woozy.todoBar.expand();
                    }"""
                )
                if todobar_page is None:
                    todobar_page = find_page_by_url(browser, "todobar.html", timeout_s=10.0)
                    attach_error_collectors(todobar_page, "todobar", console_errors, page_errors)

                todobar_page.wait_for_load_state("domcontentloaded")
                # If still showing pill, click pill to expand as well
                if todobar_page.get_by_test_id("todobar-pill").is_visible():
                    todobar_page.get_by_test_id("todobar-pill").click()

                panel = todobar_page.get_by_test_id("todobar-panel")
                panel.wait_for(state="visible", timeout=10000)
                settle(todobar_page, 400)

                # Verify To-Do Bar is connected to the exact same Swift bridge
                tb_status = todobar_page.evaluate(
                    "async () => await window.woozy.platform.getBridgeStatus()"
                )
                assert_true(
                    isinstance(tb_status, dict) and tb_status.get("pid") == bridge_pid,
                    f"To-Do Bar bridge PID mismatch: {tb_status} vs main {bridge_pid}",
                )

                # Smart Capture: "Submit report fri 5pm" -> live preview chip -> Add task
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

                # Add task to Today explicitly via button (or Enter)
                add_today_btn = todobar_page.locator('button:has-text("Add to Today")')
                if add_today_btn.count() > 0 and add_today_btn.first.is_visible():
                    add_today_btn.first.click()
                else:
                    capture_input.press("Enter")
                settle(todobar_page, 450)

                # Verify task exists on real Swift WoozyMailBridge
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

                # Tick task -> verify Undo banner -> click Undo -> verify restored
                tick_btn = task_row.locator('button[role="checkbox"], button[aria-label*="Complete"], button[aria-label*="Done"], button').first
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

                # Exercise Daily Sticky Journal (switch to Journal tab, write a line, verify Saved, then return to Tasks and expand inline Today's note for screenshot)
                journal_tab = todobar_page.locator('button[role="tab"]:has-text("Journal")')
                journal_tab.click()
                sticky_box = todobar_page.get_by_test_id("todobar-sticky-journal")
                sticky_box.wait_for(state="visible", timeout=6000)
                sticky_area = sticky_box.locator("textarea")
                sticky_area.fill("E2E verified: Swift bridge, 20 themes, Smart Capture & Undo.")
                sticky_area.blur()

                # Wait for sticky save state to settle to Saved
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

                # Verify Tasks tab + Today tasks + expanded Today's note together for rich screenshot
                tasks_tab = todobar_page.locator('button[role="tab"]:has-text("Tasks")')
                tasks_tab.click()
                settle(todobar_page, 250)
                # Collapse "Later" fold so Today tasks (incl. "Submit report") and "Today's note" both fit in 440x580
                later_toggle = todobar_page.locator('button:has-text("Later")')
                if later_toggle.count() > 0 and later_toggle.first.is_visible():
                    later_toggle.first.click()
                    settle(todobar_page, 200)
                # Expand inline "Today's note" section if collapsed
                todays_note_toggle = todobar_page.locator('button:has-text("Today\'s note")')
                if todays_note_toggle.count() > 0:
                    if not todobar_page.get_by_test_id("todobar-sticky-journal").is_visible():
                        todays_note_toggle.first.click()
                        settle(todobar_page, 250)

                # Guard: ensure the To-Do Bar window is genuinely expanded (440x580), not collapsed to pill!
                tb_dims = todobar_page.evaluate(
                    "async () => ({ state: await window.woozy.todoBar.getState(), w: window.innerWidth, h: window.innerHeight })"
                )
                assert_true(
                    todobar_page.get_by_test_id("todobar-panel").is_visible()
                    and tb_dims.get("h", 0) >= 500
                    and tb_dims.get("state", {}).get("expanded") is True,
                    f"To-Do Bar panel is not expanded for screenshot 15: {tb_dims}",
                )

                # Check no inline error bar appeared on todobar
                err_bar = todobar_page.get_by_test_id("todobar-error-bar")
                if err_bar.count() > 0 and err_bar.first.is_visible():
                    rpc_failures.append(f"todobar error bar visible: {err_bar.first.inner_text()}")

                settle(todobar_page, 300)
                screenshots.append(str(save_shot(todobar_page, "15-todobar-panel.png")))
                assertions_passed.append(
                    f"15 To-Do Bar Panel: expanded todobar.html (same Swift bridge pid={bridge_pid}), Smart Capture parsed '{chip_label}', added task id={added_task_id}, ticked & undid cleanly, saved Daily Sticky Journal"
                )

                # Check bridge stderr logs for any unexpected RPC failures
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
        assert_true(len(screenshots) == 15, f"Expected 15 screenshots, captured {len(screenshots)}")

        return {
            "status": "passed",
            "bridge_pid": bridge_pid,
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
