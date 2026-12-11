// Comprehensive unit tests covering paneMath, htmlSanitizer (trackers, remote images, LinkSafety), dateParser, calendarLayout, flowLayout (horizontal & vertical DAG + 8px elbow routing), shortcuts, and BridgeClient/DemoBridgeAdapter invariants.
import { describe, expect, it } from 'vitest';
import { BridgeClient, DemoBridgeAdapter } from '../../bridge';
import {
  RPC_ERROR_CODE,
  type CalendarEvent,
  type ProjectDetail,
} from '../../types/models';
import {
  computeDayEventLayout,
  computeFreeTimes,
  formatSecondTimeZoneHour,
  LANE_CASCADE_STEP,
  LANE_MINIMUM_WIDTH,
  layoutDaySlots,
  placeDayEvents,
} from '../calendarLayout';
import {
  mentionsAttachment,
  parseCalendarQuickAdd,
  parseTaskQuickAdd,
  resolveCalendarQuickAdd,
} from '../dateParser';
import {
  buildRoundedElbowPath,
  computeFlowLayoutResult,
  planStepMove,
} from '../flowLayout';
import {
  blockRemoteImages,
  checkLinkSafety,
  enforceSafeAnchorTargets,
  isDesignedEmailHtml,
  isPunycodeHost,
  isRawIpHost,
  linkHoverLine,
  realHostOfUrl,
  registrableDomain,
  restoreBlockedImages,
  sanitizeEmailHtml,
  shownHostInWords,
  stripDangerousHtmlMarkup,
  stripTrackers,
  TRUSTED_BODY_HTML_PREFIX_RE,
} from '../htmlSanitizer';
import {
  loadPaneWidths,
  PaneMath,
  savePaneWidths,
  type StorageLike,
} from '../paneMath';
import {
  attachGlobalShortcutListener,
  formatShortcut,
  isInteractiveElementTarget,
  isPrimaryMod,
  resolveShortcutAction,
  type KeyboardEventLike,
  type ShortcutDispatchContext,
} from '../shortcuts';

// MARK: - 1. PaneMath Tests

describe('paneMath', () => {
  it('computes default widths matching PaneResize.swift formulas', () => {
    expect(PaneMath.defaultWidth('mailList', 1000)).toBe(340);
    expect(PaneMath.defaultWidth('mailList', 1500)).toBe(440);
    expect(PaneMath.defaultWidth('mailListWide', 1200)).toBe(360);
    expect(PaneMath.defaultWidth('todayStrip', 1200, { eventStrip: false })).toBe(212);
    expect(PaneMath.defaultWidth('todayStrip', 1200, { eventStrip: true })).toBe(252);
    expect(PaneMath.defaultWidth('calendarColumn', 1200, { emailBeside: false })).toBeCloseTo(324, 2);
    expect(PaneMath.defaultWidth('calendarColumn', 1200, { emailBeside: true })).toBe(300);
    expect(PaneMath.defaultWidth('projects', 1200)).toBeCloseTo(312, 2);
  });

  it('clamps stored widths against floor, cap, and sibling rest', () => {
    // Mail list floor is 340, rest is 380, cap is 0.6 * w
    expect(PaneMath.width('mailList', 900, 100)).toBe(340);
    // At w=900, room = 900 - 380 = 520, cap = 540 => max is 520
    expect(PaneMath.width('mailList', 900, 700)).toBe(520);
    // Calendar column cap is fixed at 520
    expect(PaneMath.width('calendarColumn', 1600, 900)).toBe(520);
  });

  it('computes three-pane wideMail keeping Today strip first and zeroing when disabled', () => {
    const withStrip = PaneMath.wideMail(1200, 450, 260, false, true);
    expect(withStrip.strip).toBe(260);
    // Remaining room for list: 1200 - 260 - 380 = 560, so 450 fits
    expect(withStrip.list).toBe(450);

    const cramped = PaneMath.wideMail(1000, 500, 260, false, true);
    expect(cramped.strip).toBe(260);
    // Remaining room for list: 1000 - 260 - 380 = 360
    expect(cramped.list).toBe(360);

    const noStrip = PaneMath.wideMail(1200, 450, 260, false, false);
    expect(noStrip.strip).toBe(0);
    expect(noStrip.list).toBe(450);
  });

  it('resolves compact, standard, and wide layout breakpoints', () => {
    expect(PaneMath.layoutMode(700)).toBe('compact');
    expect(PaneMath.layoutMode(900)).toBe('standard');
    expect(PaneMath.layoutMode(1167)).toBe('standard');
    expect(PaneMath.layoutMode(1168)).toBe('wide');
  });

  it('persists and safely restores valid finite pane widths', () => {
    const map = new Map<string, string>();
    const storage: StorageLike = {
      getItem: (k) => map.get(k) ?? null,
      setItem: (k, v) => {
        map.set(k, v);
      },
    };
    savePaneWidths({ mailList: 380, todayStrip: 240, projects: Number.NaN }, storage);
    const loaded = loadPaneWidths(storage);
    expect(loaded).toEqual({ mailList: 380, todayStrip: 240 });
  });
});

// MARK: - 2. HTML Sanitizer, Trackers, Remote Image Blocker & LinkSafety Tests

describe('htmlSanitizer & trackers & linkSafety', () => {
  it('strips tracking pixels by dimension, hidden CSS, known host, and pixel path while keeping real images', () => {
    const html = [
      '<img src="https://example.com/hero.jpg" width="600" height="300" />',
      '<img src="https://example.com/divider.png" width="1" height="40" />',
      '<img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" width="1" height="1" />',
      '<img src="https://example.com/p.gif" width="1" height="1" />',
      '<img src="https://example.com/hidden.png" style="display: none;" />',
      '<img src="https://u123.ct.sendgrid.net/wf/open?upn=xyz" />',
      '<img src="https://track.hubspot.com/abc" />',
      '<img src="https://facebook.com/tr?id=123" />',
      '<img src="https://facebook.com/trophy.png" width="48" height="48" />',
      '<img src="https://cdn.example.org/assets/pixel.gif" />',
    ].join('\n');

    const res = stripTrackers(html);
    expect(res.count).toBe(6);
    expect(res.html).toContain('hero.jpg');
    expect(res.html).toContain('divider.png');
    expect(res.html).toContain('data:image/gif');
    expect(res.html).toContain('trophy.png');
    expect(res.html).not.toContain('sendgrid.net');
    expect(res.html).not.toContain('track.hubspot.com');
    expect(res.html).not.toContain('pixel.gif');
  });

  it('sanitizes scripts, iframes, forms, event handlers, and blocks/restores remote images cleanly', () => {
    const dirty = `
      <script>alert(1)</script>
      <iframe src="https://evil.example"></iframe>
      <form action="https://evil.example/steal"><button onclick="steal()">Go</button></form>
      <a href="javascript:alert(2)">Bad</a>
      <img src="https://images.example.com/photo.jpg" width="400" height="250" onerror="pwn()" />
      <img src="https://emltrk.com/open/99" width="1" height="1" />
    `;
    const blocked = sanitizeEmailHtml(dirty, { blockTrackers: true, loadRemoteImages: false });
    expect(blocked.sanitizedBody).not.toMatch(/<script/i);
    expect(blocked.sanitizedBody).not.toMatch(/<iframe/i);
    expect(blocked.sanitizedBody).not.toMatch(/<form/i);
    expect(blocked.sanitizedBody).not.toMatch(/onclick|onerror/i);
    expect(blocked.sanitizedBody).not.toMatch(/javascript:/i);
    expect(blocked.trackersBlocked).toBe(1);
    expect(blocked.trackerNote).toBe('Blocked 1 tracker');
    expect(blocked.blockedImageCount).toBe(1);
    expect(blocked.sanitizedBody).toContain('data-blocked-src="https://images.example.com/photo.jpg"');
    expect(blocked.documentHtml).toContain("default-src 'none'; img-src data:");

    const restored = restoreBlockedImages(blocked.documentHtml);
    expect(restored).toContain('src="https://images.example.com/photo.jpg"');
    expect(restored).toContain('img-src https: data:');
    expect(restored).not.toContain('emltrk.com');
  });

  it('detects designed table-layout emails and blockRemoteImages leaves data: URIs untouched', () => {
    const newsletter = '<table><tr><td><table><tr><td><table><tr><td bgcolor="#fff"><img src="https://cdn.example/a.png"/></td></tr></table></td></tr></table></td></tr></table>';
    expect(isDesignedEmailHtml(newsletter)).toBe(true);
    expect(isDesignedEmailHtml('<p>Plain note</p>')).toBe(false);

    const b = blockRemoteImages('<img src="data:image/png;base64,AAA" /><img src="https://a.example/b.png" />');
    expect(b.blockedCount).toBe(1);
    expect(b.html).toContain('src="data:image/png;base64,AAA"');
    expect(b.html).toContain('data-blocked-src="https://a.example/b.png"');
  });

  it('flags mismatched href/display domains, userinfo @ spoofs, punycode, raw IPs, and unsafe schemes', () => {
    // Mismatch
    const mismatch = checkLinkSafety('https://fastmail.com/billing', 'https://evil-check.example/login');
    expect(mismatch).not.toBeNull();
    expect(mismatch?.reason).toBe('mismatch');
    expect(mismatch?.sentence).toBe('This link goes to evil-check.example, not fastmail.com.');

    // Same registrable domain (ccTLD co.uk) -> safe
    expect(registrableDomain('mail.example.co.uk')).toBe('example.co.uk');
    expect(checkLinkSafety('login.example.co.uk', 'https://mail.example.co.uk/auth')).toBeNull();

    // Userinfo @ spoof
    expect(realHostOfUrl('https://bank.com@evil.example.org/login')).toBe('evil.example.org');
    const spoof = checkLinkSafety('https://bank.com', 'https://bank.com@evil.example.org/login');
    expect(spoof?.reason).toBe('mismatch');
    expect(spoof?.realHost).toBe('evil.example.org');

    // Punycode
    expect(isPunycodeHost('xn--pple-43d.com')).toBe(true);
    const puny = checkLinkSafety('Click here', 'https://xn--pple-43d.com/verify');
    expect(puny?.reason).toBe('punycode');

    // Raw IP
    expect(isRawIpHost('192.168.1.5')).toBe(true);
    expect(isRawIpHost('::1')).toBe(true);
    const ipWarn = checkLinkSafety('Open portal', 'http://198.51.100.12/login');
    expect(ipWarn?.reason).toBe('rawIp');

    // Safe mailto & non-host display words & filenames
    expect(checkLinkSafety('alex@example.com', 'mailto:alex@example.com')).toBeNull();
    expect(shownHostInWords('report.pdf')).toBeNull();
    expect(shownHostInWords('Click here')).toBeNull();
    expect(shownHostInWords('v2.0')).toBeNull();

    // Unsafe scheme
    const badScheme = checkLinkSafety('Open doc', 'ms-msdt:/id/PCWDiagnostic');
    expect(badScheme?.reason).toBe('unsafeScheme');

    // Hover line
    expect(linkHoverLine('https://example.com/sale/winter?utm_source=mail')).toBe('example.com/sale/winter?…');
    expect(linkHoverLine('mailto:sam@example.com?subject=Hi')).toBe('mailto:sam@example.com');
  });

  it('rejects spoofed CSP headers, strips noscript/unquoted handlers/data:text/html, and rewrites target=_self anchors', () => {
    const spoofed =
      '<!doctype html><html><head><meta http-equiv="Content-Security-Policy" content="default-src *"></head><body>hi</body></html>';
    expect(TRUSTED_BODY_HTML_PREFIX_RE.test(spoofed)).toBe(false);

    const trusted = sanitizeEmailHtml('<p>Hello</p>', { loadRemoteImages: false }).documentHtml;
    expect(TRUSTED_BODY_HTML_PREFIX_RE.test(trusted)).toBe(true);

    const dirty =
      '<noscript><img src="https://evil.example/px.gif"></noscript><img src="https://cdn.example/a.png" onload=pwn()><a href="data:text/html,<img src=https://evil.example/x>" target="_self" rel="opener">Click</a>';
    const stripped = stripDangerousHtmlMarkup(dirty);
    expect(stripped).not.toMatch(/<noscript/i);
    expect(stripped).not.toMatch(/onload=/i);
    expect(stripped).not.toMatch(/data:text\/html/i);

    const rewritten = enforceSafeAnchorTargets(
      '<a href="https://example.com" target="_self" rel="opener">Link</a>'
    );
    expect(rewritten).not.toMatch(/target="_self"/i);
    expect(rewritten).not.toMatch(/rel="opener"/i);
    expect(rewritten).toContain('target="_blank" rel="noopener noreferrer"');
  });
});

// MARK: - 3. Natural-Language Date & Recurrence Parser Tests

describe('dateParser', () => {
  // Fixed anchor: Wednesday, 2 Dec 2026 at 10:00 local time
  const anchor = new Date(2026, 11, 2, 10, 0, 0, 0);

  it('parses task quick-add dates, times, recurrences, durations, and preview chips', () => {
    const fri = parseTaskQuickAdd('Submit signage proof fri 5pm', anchor);
    expect(fri.title).toBe('Submit signage proof');
    expect(fri.dueDate).toBe('2026-12-04');
    expect(fri.dueTime).toBe('17:00');
    expect(fri.chips.some((c) => c.kind === 'date')).toBe(true);

    const tmrw = parseTaskQuickAdd('Call dentist tomorrow', anchor);
    expect(tmrw.title).toBe('Call dentist');
    expect(tmrw.dueDate).toBe('2026-12-03');
    expect(tmrw.dueLabel).toBe('Due tomorrow');

    const nextMon = parseTaskQuickAdd('Prep slides next mon', anchor);
    expect(nextMon.title).toBe('Prep slides');
    expect(nextMon.dueDate).toBe('2026-12-07');

    const everyTue = parseTaskQuickAdd('Water balcony plants every tue', anchor);
    expect(everyTue.title).toBe('Water balcony plants');
    expect(everyTue.recurring).toBe('weekly_tue');
    expect(everyTue.repeatWords).toBe('Repeats every Tuesday');
    expect(everyTue.dueDate).toBe('2026-12-08');

    const dec9 = parseTaskQuickAdd('Renew passport 9 dec', anchor);
    expect(dec9.title).toBe('Renew passport');
    expect(dec9.dueDate).toBe('2026-12-09');

    const withDur = parseTaskQuickAdd('Write architecture doc tomorrow 2h', anchor);
    expect(withDur.title).toBe('Write architecture doc');
    expect(withDur.dueDate).toBe('2026-12-03');
    expect(withDur.estimatedMinutes).toBe(120);
    expect(withDur.chips.some((c) => c.kind === 'duration' && c.label === '2h')).toBe(true);
  });

  it('respects binder words so title phrases like "Black Friday" are never stripped', () => {
    const bf = parseTaskQuickAdd('Plan sale for Black Friday', anchor);
    expect(bf.dueDate).toBeNull();
    expect(bf.title).toBe('Plan sale for Black Friday');

    const fromMon = parseTaskQuickAdd('Notes from monday', anchor);
    expect(fromMon.dueDate).toBeNull();
  });

  it('parses and resolves calendar quick-add lines including ranges, runs, repeats, and durations', () => {
    const range = parseCalendarQuickAdd('dentist tomorrow 3:30-4:15', anchor);
    expect(range.title).toBe('dentist');
    expect(range.day).toBe('2026-12-03');
    expect(range.startClock).toEqual({ hour: 15, minute: 30 });
    expect(range.endClock).toEqual({ hour: 16, minute: 15 });

    const resolved = resolveCalendarQuickAdd(range, { now: anchor });
    expect(resolved.isAllDay).toBe(false);
    expect(resolved.start.getHours()).toBe(15);
    expect(resolved.end.getMinutes()).toBe(15);

    const trip = parseCalendarQuickAdd('coastal trip 12-15 dec', anchor);
    expect(trip.title).toBe('coastal trip');
    expect(trip.day).toBe('2026-12-12');
    expect(trip.lastDay).toBe('2026-12-15');
    const tripRes = resolveCalendarQuickAdd(trip, { now: anchor });
    expect(tripRes.isAllDay).toBe(true);

    const standup = parseCalendarQuickAdd('standup weekdays 9am for 30 min', anchor);
    expect(standup.title).toBe('standup');
    expect(standup.repeatRule).toBe('weekdays');
    expect(standup.startClock).toEqual({ hour: 9, minute: 0 });
    expect(standup.durationMinutes).toBe(30);

    const twoHour = parseCalendarQuickAdd('design sprint fri 2pm 2h', anchor);
    expect(twoHour.title).toBe('design sprint');
    expect(twoHour.durationMinutes).toBe(120);
  });

  it('detects attachment mentions only in user-authored lines, ignoring quotes and forwards', () => {
    expect(mentionsAttachment("Hi Sam,\n\nI've attached the latest proof.\n\nCheers")).toBe(true);
    expect(mentionsAttachment('Looks great!\n\n> See the attached file below.')).toBe(false);
    expect(
      mentionsAttachment('FYI below.\n\n---------- Forwarded message ---------\nAttached is the PDF.')
    ).toBe(false);
  });
});

// MARK: - 4. Calendar Cascading Overlap Layout, Free Times & Second Time Zone Tests

describe('calendarLayout', () => {
  const day = new Date(2026, 11, 4, 0, 0, 0, 0); // Friday 4 Dec 2026
  const dayEnd = new Date(2026, 11, 5, 0, 0, 0, 0);

  const mkEvent = (
    id: string,
    sh: number,
    sm: number,
    eh: number,
    em: number,
    opts: Partial<CalendarEvent> = {}
  ): CalendarEvent => ({
    id,
    eventId: id,
    calendarId: 'primary',
    accountEmail: 'alex@woozy.example',
    title: id,
    start: new Date(2026, 11, 4, sh, sm, 0, 0).toISOString(),
    end: new Date(2026, 11, 4, eh, em, 0, 0).toISOString(),
    isAllDay: false,
    location: null,
    notes: null,
    webUrl: null,
    isRecurring: false,
    originalStart: null,
    isFree: false,
    guestCount: 0,
    myResponse: null,
    meetingUrl: null,
    alertMinutes: 10,
    iCalUid: null,
    recurringEventId: null,
    canChange: true,
    ...opts,
  });

  it('lays out overlapping events side-by-side evenly when column is wide', () => {
    const events = [mkEvent('a', 10, 0, 11, 0), mkEvent('b', 10, 30, 11, 30)];
    const placed = placeDayEvents(events, day, dayEnd);
    const slots = layoutDaySlots(placed, 200, 2);
    expect(slots.a.liesOver).toBe(false);
    expect(slots.b.liesOver).toBe(false);
    expect(slots.a.width).toBeCloseTo(96, 1);
    expect(slots.b.x).toBeGreaterThan(slots.a.x + 90);
  });

  it('cascades by 16px when squeezed and overlapping starts are >= 30 min apart', () => {
    const events = [
      mkEvent('e1', 10, 0, 12, 0),
      mkEvent('e2', 10, 30, 12, 0),
      mkEvent('e3', 11, 0, 12, 0),
    ];
    const placed = placeDayEvents(events, day, dayEnd);
    // Column width 140 => 3 columns would be ~43px each (< 56px minimum) => squeezed!
    const slots = layoutDaySlots(placed, 140, 2);
    expect(slots.e1.liesOver).toBe(false);
    expect(slots.e1.x).toBe(2);
    expect(slots.e2.liesOver).toBe(true);
    expect(slots.e2.x).toBe(2 + LANE_CASCADE_STEP);
    expect(slots.e3.liesOver).toBe(true);
    expect(slots.e3.x).toBe(2 + 2 * LANE_CASCADE_STEP);
    expect(slots.e3.layer).toBeGreaterThan(slots.e2.layer);
    expect(slots.e2.layer).toBeGreaterThan(slots.e1.layer);
  });

  it('refuses to cascade and stays side-by-side at >= 56px when overlapping starts are < 30 min apart', () => {
    const events = [
      mkEvent('c1', 10, 0, 11, 0),
      mkEvent('c2', 10, 15, 11, 0), // only 15 min after c1!
      mkEvent('c3', 10, 45, 11, 30),
    ];
    const positioned = computeDayEventLayout(events, day, 140, { hourHeight: 50, inset: 2 });
    expect(positioned.length).toBe(3);
    for (const p of positioned) {
      expect(p.liesOver).toBe(false);
      expect(p.width).toBeGreaterThanOrEqual(LANE_MINIMUM_WIDTH);
    }
  });

  it('computes Free Times ignoring free/declined events and formats with optional second time zone', () => {
    const now = new Date(2026, 11, 4, 8, 0, 0, 0); // Friday 8:00am
    const events = [
      mkEvent('busy', 10, 0, 11, 0),
      mkEvent('free-hold', 12, 0, 13, 0, { isFree: true }),
      mkEvent('declined-meet', 14, 0, 15, 0, { myResponse: 'declined' }),
    ];
    const res = computeFreeTimes(events, {
      range: 'todayAndTomorrow',
      now,
      workStartHour: 9,
      workEndHour: 17,
      workEndMinute: 0,
      bufferMinutes: 15,
      minimumMinutes: 30,
      localTimeZone: 'UTC',
      secondTimeZone: 'America/New_York',
      clock: 'twelveHour',
    });
    expect(res.outcome).toBe('ready');
    // Friday has [9:00..9:45] (45m) and [11:15..17:00] (5h45m) because 10-11 busy gets ±15m buffer,
    // while free-hold and declined-meet do NOT block availability!
    const fridaySlots = res.slots.filter((s) => s.day === '2026-12-04');
    expect(fridaySlots.length).toBe(2);
    expect(res.formattedText).toContain("I'm free");
    expect(res.secondTimeZone).toBe('America/New_York');

    // Second time zone half-hour offset check (India UTC+05:30)
    const utcDay = new Date(Date.UTC(2026, 11, 4, 0, 0, 0));
    const indiaLabel = formatSecondTimeZoneHour(0, utcDay, 'Asia/Kolkata', 'twentyFourHour');
    expect(indiaLabel).toMatch(/^\d{2}:(00|30)$/);
  });
});

// MARK: - 5. FlowLayout & FlowGeometry (Horizontal + Vertical DAG + 8px Elbow Routing) Tests

describe('flowLayout', () => {
  const sampleDetail: ProjectDetail = {
    project: {
      id: 1,
      name: 'Robot arm',
      icon: 'cpu',
      color: '#3b82f6',
      status: 'active',
      openCount: 5,
      doneCount: 1,
      nowTitle: 'Wire driver',
      canStartCount: 1,
    },
    steps: [
      { id: 1, title: 'Pick servos', status: 'done', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 0, after: [], isIdea: false, projectId: 1 },
      // Steps 2 & 3 share identical upstream [1] and downstream [4] => MUST collapse into a stage card!
      { id: 2, title: 'Print arm link A', status: 'todo', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 1, after: [1], isIdea: false, projectId: 1 },
      { id: 3, title: 'Print arm link B', status: 'todo', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 2, after: [1], isIdea: false, projectId: 1 },
      // Step 4 waits on 2, 3, AND 1 (1 is transitive => impliedLink!)
      { id: 4, title: 'Wire driver', status: 'in_progress', priority: 'high', dueDate: null, dueTime: null, sortOrder: 3, after: [1, 2, 3], isIdea: false, projectId: 1 },
      // Step 5 waits on external task 99
      { id: 5, title: 'Mount gripper', status: 'todo', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 4, after: [99], isIdea: false, projectId: 1 },
      // Goal step 6 waits on 4 & 5
      { id: 6, title: 'Pick up cup', status: 'todo', priority: 'high', dueDate: '2026-12-20', dueTime: null, sortOrder: 5, after: [4, 5], isIdea: false, projectId: 1 },
      // Idea step should be excluded from flow graph
      { id: 7, title: 'Voice control?', status: 'todo', priority: 'low', dueDate: null, dueTime: null, sortOrder: 6, after: [], isIdea: true, projectId: 1 },
    ],
    external: [{ id: 99, title: 'Buy bench supply', status: 'todo', projectName: 'Workshop' }],
  };

  it('computes topological columns, outside-stub shift, stage collapsing, transitive reduction, and goal', () => {
    const res = computeFlowLayoutResult(sampleDetail, {
      axis: 'horizontal',
      labels: { 2: '3D Prints', 3: '3D Prints' },
      includeGeometry: true,
      availableWidth: 1200,
    });

    // Idea #7 excluded
    expect(res.nodes.some((n) => n.stepId === 7)).toBe(false);
    // Goal is sink #6
    expect(res.goalId).toBe(6);
    // Transitive edge 1 -> 4 is marked isImplied
    expect(res.links.some((l) => l.fromStepId === 1 && l.toStepId === 4 && l.isImplied)).toBe(true);
    // Steps 2 & 3 collapsed into a single stage card with label "3D Prints"
    const stageCard = res.cards.find((c) => c.kind === 'stage');
    expect(stageCard).toBeDefined();
    expect(stageCard?.id).toBe('stage-2-3');
    expect(stageCard?.stepIds).toEqual([2, 3]);
    expect(stageCard?.label).toBe('3D Prints');
    // Outside stub card exists in column 0 because step #5 had depth 0 + external dependency
    const outsideCard = res.cards.find((c) => c.kind === 'outside');
    expect(outsideCard?.id).toBe('outside-99');
    expect(outsideCard?.column).toBe(0);

    // Horizontal geometry: cards progress left-to-right and wires have 8px rounded elbow paths
    expect(res.geometry).not.toBeNull();
    const geom = res.geometry!;
    const c1 = geom.frames['step-1'];
    const cStage = geom.frames['stage-2-3'];
    const cGoal = geom.frames['step-6'];
    expect(cStage.x).toBeGreaterThan(c1.x);
    expect(cGoal.x).toBeGreaterThan(cStage.x);
    expect(c1.outPort.x).toBe(c1.x + c1.width);
    expect(cStage.inPort.x).toBe(cStage.x);
    expect(geom.linkPaths.length).toBeGreaterThan(0);
    for (const wire of geom.linkPaths) {
      expect(wire.points.length).toBeGreaterThanOrEqual(2);
      expect(wire.svgPath).toMatch(/^M /);
    }
  });

  it('computes vertical top-to-bottom geometry cleanly with bottom-to-top ports', () => {
    const res = computeFlowLayoutResult(sampleDetail, {
      axis: 'vertical',
      includeGeometry: true,
      availableWidth: 1000,
    });
    expect(res.axis).toBe('vertical');
    const geom = res.geometry!;
    const c1 = geom.frames['step-1'];
    const cStage = geom.frames['stage-2-3'];
    const cGoal = geom.frames['step-6'];
    expect(cStage.y).toBeGreaterThan(c1.y);
    expect(cGoal.y).toBeGreaterThan(cStage.y);
    expect(c1.outPort.y).toBe(c1.y + c1.height);
    expect(c1.outPort.x).toBeCloseTo(c1.x + c1.width / 2, 1);
    expect(cStage.inPort.y).toBe(cStage.y);
  });

  it('builds 8px rounded orthogonal elbow SVG paths and validates StepMove cycles', () => {
    const svg = buildRoundedElbowPath(
      [
        { x: 0, y: 20 },
        { x: 50, y: 20 },
        { x: 50, y: 100 },
        { x: 100, y: 100 },
      ],
      8
    );
    expect(svg).toBe('M 0 20 L 42 20 Q 50 20 50 28 L 50 92 Q 50 100 58 100 L 100 100');

    // StepMove checks
    expect(planStepMove(1, 2, sampleDetail.steps)).toMatchObject({ allowed: false, reason: 'notOpen' });
    expect(planStepMove(4, 4, sampleDetail.steps)).toMatchObject({ allowed: false, reason: 'itself' });
    // Moving 2 after 6 would create a cycle (6 waits on 4 waits on 2)
    expect(planStepMove(2, 6, sampleDetail.steps)).toMatchObject({ allowed: false, reason: 'loop' });
    // Moving 5 after 4 is allowed
    const okMove = planStepMove(5, 4, sampleDetail.steps);
    expect(okMove.allowed).toBe(true);
    if (okMove.allowed) {
      expect(okMove.add).toEqual([{ fromStepId: 4, toStepId: 5 }]);
    }
  });

  it('breaks cycles deterministically into ignoredLinks and routes multi-column pass-through wires', () => {
    const cyclicAndSkip: ProjectDetail = {
      project: { ...sampleDetail.project, id: 2, name: 'Cyclic & Skip' },
      steps: [
        // 3-step cycle 10 -> 11 -> 12 -> 10 (DFS drops back-edge into ignoredLinks)
        { id: 10, title: 'Start', status: 'done', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 0, after: [12], isIdea: false, projectId: 2 },
        { id: 11, title: 'Middle A', status: 'todo', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 1, after: [10], isIdea: false, projectId: 2 },
        { id: 12, title: 'Middle B', status: 'todo', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 2, after: [11], isIdea: false, projectId: 2 },
        // Independent branch starting at col 0 that feeds directly into Finish (col 3), skipping cols 1 and 2
        { id: 13, title: 'Parallel prep', status: 'todo', priority: 'medium', dueDate: null, dueTime: null, sortOrder: 3, after: [], isIdea: false, projectId: 2 },
        { id: 14, title: 'Finish', status: 'todo', priority: 'high', dueDate: null, dueTime: null, sortOrder: 4, after: [10, 13], isIdea: false, projectId: 2 },
      ],
      external: [],
    };
    const res = computeFlowLayoutResult(cyclicAndSkip, { axis: 'horizontal', includeGeometry: true });
    expect(res.links.some((l) => l.isIgnored)).toBe(true);
    // 11(0)->12(1)->10(2)->14(3) and 13(0)->14(3), so link 13->14 skips columns 1 and 2 via pass-through slots!
    const skipLink = res.links.find((l) => l.fromStepId === 13 && l.toStepId === 14 && !l.isImplied && !l.isIgnored);
    expect(skipLink?.passThroughColumns).toEqual([1, 2]);
    expect(Object.keys(res.geometry?.passes ?? {}).length).toBeGreaterThan(0);
  });
});

// MARK: - 6. Shortcuts Formatter & Global Dispatch Guard Tests

describe('shortcuts', () => {
  const baseCtx: ShortcutDispatchContext = {
    platform: 'windows',
    activePlace: 'mail',
    setupOpen: false,
    linkWarningOpen: false,
    settingsOpen: false,
    accountsModalOpen: false,
    shortcutsOpen: false,
    commandBarOpen: false,
    composeOpen: false,
    openThreadKey: 'studio@woozy.example/nadia',
    hasMailCursor: true,
    activeReadingPane: 'none',
    calendarFormOpen: false,
    calendarEventSelected: false,
    hasUndoableToast: true,
  };

  const makeKey = (overrides: Partial<KeyboardEventLike>): KeyboardEventLike => ({
    key: '',
    ctrlKey: false,
    metaKey: false,
    altKey: false,
    shiftKey: false,
    isComposing: false,
    target: null,
    preventDefault: () => {},
    ...overrides,
  });

  it('formats platform-aware shortcuts (Ctrl on Windows/Linux, ⌘ on macOS)', () => {
    expect(formatShortcut('Mod+K', 'windows')).toBe('Ctrl+K');
    expect(formatShortcut('Mod+K', 'linux')).toBe('Ctrl+K');
    expect(formatShortcut('Mod+K', 'macos')).toBe('⌘K');
    expect(formatShortcut('Mod+Shift+Enter', 'windows')).toBe('Ctrl+Shift+Enter');
    expect(formatShortcut('Mod+Shift+Enter', 'macos')).toBe('⌘⇧↵');
  });

  it('respects typing inputs, IME composition, and modal priority hierarchy', () => {
    const inputTarget = { tagName: 'INPUT' } as unknown as EventTarget;

    // Single-key 'e' archives when not typing, ignored inside <input>
    expect(resolveShortcutAction(makeKey({ key: 'e' }), baseCtx)).toEqual({ type: 'mailArchive' });
    expect(resolveShortcutAction(makeKey({ key: 'e', target: inputTarget }), baseCtx)).toBeNull();

    // Ctrl+Z triggers undo toast ONLY outside text inputs
    expect(resolveShortcutAction(makeKey({ key: 'z', ctrlKey: true }), baseCtx)).toEqual({
      type: 'undoToast',
    });
    expect(
      resolveShortcutAction(makeKey({ key: 'z', ctrlKey: true, target: inputTarget }), baseCtx)
    ).toBeNull();

    // IME composing blocks EVERY shortcut including Escape
    expect(
      resolveShortcutAction(makeKey({ key: 'Escape', isComposing: true }), baseCtx)
    ).toBeNull();

    // Setup card blocks everything; LinkWarning captures Escape
    expect(
      resolveShortcutAction(makeKey({ key: 'k', ctrlKey: true }), { ...baseCtx, setupOpen: true })
    ).toBeNull();
    expect(
      resolveShortcutAction(makeKey({ key: 'Escape' }), { ...baseCtx, linkWarningOpen: true })
    ).toEqual({ type: 'dismissLinkWarning' });
  });

  it('accepts both Cmd and Ctrl on macOS preview (UX-021), avoids hijacking bare Enter on buttons/tabs (UX-023), and skips defaultPrevented events (UX-022)', () => {
    // UX-021: macOS preview accepts both Cmd and Ctrl
    expect(isPrimaryMod(makeKey({ key: 'k', metaKey: true }), 'macos')).toBe(true);
    expect(isPrimaryMod(makeKey({ key: 'k', ctrlKey: true }), 'macos')).toBe(true);
    expect(isPrimaryMod(makeKey({ key: 'k', ctrlKey: true }), 'windows')).toBe(true);
    expect(isPrimaryMod(makeKey({ key: 'k', metaKey: true }), 'windows')).toBe(false);

    expect(
      resolveShortcutAction(makeKey({ key: 'k', ctrlKey: true }), { ...baseCtx, platform: 'macos' })
    ).toEqual({ type: 'toggleCommandBar' });
    expect(
      resolveShortcutAction(makeKey({ key: 'k', metaKey: true }), { ...baseCtx, platform: 'macos' })
    ).toEqual({ type: 'toggleCommandBar' });

    // UX-023: bare Enter on focused interactive controls must NOT be hijacked by global shortcuts
    const btnTarget = {
      tagName: 'BUTTON',
      getAttribute: () => null,
      closest: (sel: string) => (sel.includes('button') ? ({} as Element) : null),
    } as unknown as EventTarget;
    const tabTarget = {
      tagName: 'DIV',
      getAttribute: (name: string) => (name === 'role' ? 'tab' : null),
      closest: () => null,
    } as unknown as EventTarget;

    expect(isInteractiveElementTarget(btnTarget)).toBe(true);
    expect(isInteractiveElementTarget(tabTarget)).toBe(true);
    expect(isInteractiveElementTarget(null)).toBe(false);
    expect(resolveShortcutAction(makeKey({ key: 'Enter', target: btnTarget }), { ...baseCtx, openThreadKey: null })).toBeNull();
    expect(resolveShortcutAction(makeKey({ key: 'Enter', target: tabTarget }), { ...baseCtx, activePlace: 'home' })).toBeNull();
    expect(resolveShortcutAction(makeKey({ key: 'Enter', target: null }), { ...baseCtx, openThreadKey: null })).toEqual({
      type: 'mailOpenSelected',
    });

    // UX-022: attachGlobalShortcutListener ignores events already consumed via event.preventDefault()
    const actions: string[] = [];
    const detach = attachGlobalShortcutListener(
      () => baseCtx,
      (action) => {
        actions.push(action.type);
      }
    );
    try {
      const consumed = new KeyboardEvent('keydown', { key: 'e', cancelable: true });
      consumed.preventDefault();
      window.dispatchEvent(consumed);
      expect(actions).toEqual([]);

      const fresh = new KeyboardEvent('keydown', { key: 'e', cancelable: true });
      window.dispatchEvent(fresh);
      expect(actions).toEqual(['mailArchive']);
    } finally {
      detach();
    }
  });
});

// MARK: - 7. BridgeClient & DemoBridgeAdapter End-to-End Safety & RPC Tests

describe('BridgeClient & DemoBridgeAdapter', () => {
  it('falls back seamlessly to DemoBridgeAdapter in browser and enforces CONTRACT.md safety rules', async () => {
    const client = new BridgeClient({ preferredMode: 'auto', preload: null });
    const hello = await client.connect();
    expect(client.mode).toBe('demo');
    expect(hello.mode).toBe('demo');

    // Never delete mail!
    await expect(client.rpc('mail.delete', { threadKey: 'studio@woozy.example/nadia' })).rejects.toMatchObject({
      code: RPC_ERROR_CODE.SAFETY_VIOLATION,
    });

    // Archive + unarchive + push event
    let updatedCount = 0;
    const unsub = client.on('mail.updated', () => {
      updatedCount += 1;
    });
    const before = await client.mail.snapshot();
    const firstKey = before.rows[0].id;
    await client.mail.archive(firstKey);
    const afterArchive = await client.mail.snapshot();
    expect(afterArchive.rows.some((r) => r.id === firstKey)).toBe(false);
    await client.mail.unarchive(firstKey);
    const afterUndo = await client.mail.snapshot();
    expect(afterUndo.rows.some((r) => r.id === firstKey)).toBe(true);
    expect(updatedCount).toBeGreaterThanOrEqual(2);
    unsub();

    // IMAP security guards: OAuth-only domain refused & guessed servers need confirmation
    await expect(
      client.accounts.testImap({ email: 'user@gmail.com', password: 'secret' })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.OAUTH_REQUIRED });
    await expect(
      client.accounts.testImap({ email: 'user@custom-studio.example', password: 'secret' })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.GUESSED_SERVERS_UNCONFIRMED });

    // Tasks add + complete + undo
    const added = await client.tasks.add({ title: 'Verify Windows port tests' });
    expect(added.changeId).toBeTruthy();
    const done = await client.tasks.complete(added.task.id);
    expect(done.ok).toBe(true);
    await client.tasks.undo(done.changeId!);

    // Projects FlowLayout & Sticky 3-way merge
    const layout = await client.projects.flowLayout(1, { axis: 'vertical', includeGeometry: true });
    expect(layout.axis).toBe('vertical');
    expect(layout.geometry?.linkPaths.length).toBeGreaterThan(0);

    const adapter = new DemoBridgeAdapter();
    const s1 = await adapter.rpc<{ content: string; base: string }>('tasks.sticky.get');
    await adapter.rpc('tasks.sticky.save', { base: s1.base, content: `${s1.content}\n- Line A` });
    const merged = await adapter.rpc<{ mergedContent: string; hadConcurrentMerge: boolean }>(
      'tasks.sticky.save',
      { base: s1.base, content: `${s1.content}\n- Line B` }
    );
    expect(merged.hadConcurrentMerge).toBe(true);
    expect(merged.mergedContent).toContain('- Line A');
    expect(merged.mergedContent).toContain('- Line B');

    // Scheduled send CRUD + past-time rejection
    const futureIso = new Date(Date.now() + 3_600_000).toISOString();
    const pastIso = new Date(Date.now() - 60_000).toISOString();
    await expect(
      client.mail.scheduledCreate({
        sendAt: pastIso,
        accountId: 'studio@woozy.example',
        threadKey: null,
        to: ['sam@example.com'],
        subject: 'Past',
        body: 'Should fail',
        name: 'Sam',
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.INVALID_PARAMS });

    const createdSched = await client.mail.scheduledCreate({
      sendAt: futureIso,
      accountId: 'studio@woozy.example',
      threadKey: null,
      to: ['sam@example.com'],
      subject: 'Hello later',
      body: 'Scheduled body',
      name: 'Sam',
    });
    expect(createdSched.item.state).toBe('waiting');
    const cancelledSched = await client.mail.scheduledCancel(createdSched.item.id, true);
    expect(cancelledSched.cancelled).toBe(true);

    // Calendar guest-event protection (-32018)
    const calSnap = await client.calendar.snapshot();
    const guestEv = calSnap.events.find((e) => e.guestCount > 0);
    expect(guestEv).toBeDefined();
    await expect(
      client.calendar.deleteEvent(guestEv!.id)
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.CANNOT_EDIT_GUEST_EVENT });

    // Outlook device code start + 2 polls -> completed
    const deviceStart = await client.accounts.outlookDeviceStart({ label: 'Work Outlook' });
    const poll1 = await client.accounts.outlookDevicePoll(deviceStart.sessionId);
    expect(poll1.status).toBe('pending');
    const poll2 = await client.accounts.outlookDevicePoll(deviceStart.sessionId);
    expect(poll2.status).toBe('completed');
    expect(poll2.account?.kind).toBe('outlook');

    // Settings update + tab reset
    await client.settings.update({ preferences: { undoSendSeconds: 15 } });
    const afterUpdate = await client.settings.get();
    expect(afterUpdate.preferences.undoSendSeconds).toBe(15);
    const afterReset = await client.settings.resetTab('mail');
    expect(afterReset.preferences.undoSendSeconds).toBe(8);
  });

  it('uses Electron preload when handshake succeeds and falls back to Demo when handshake fails', async () => {
    const notifListeners: Array<(ev: { method: string; params?: Record<string, unknown> }) => void> = [];
    const mockPreload = {
      isElectron: true as const,
      platformName: 'win32',
      rpc: async <T,>(method: string): Promise<T> => {
        if (method === 'system.hello') {
          return {
            bridgeVersion: '0.1.0',
            protocolVersion: '1.0',
            mode: 'live',
            demoScenario: null,
            platform: 'windows',
            homeDir: 'C:\\Users\\ethan\\AppData\\Local\\WoozyMail',
            todoBackend: 'sqlite',
            timeZone: 'Australia/Sydney',
            capabilities: {
              localAi: false,
              claudeCli: true,
              gmailGog: true,
              outlookGraph: true,
              imapSmtp: true,
              progressiveSearch: true,
            },
            seq: 1,
          } as T;
        }
        return { pong: true, nonce: 'ok', uptimeSeconds: 1, serverTime: new Date().toISOString() } as T;
      },
      onNotification: (cb: (ev: { method: string; params?: Record<string, unknown> }) => void) => {
        notifListeners.push(cb);
        return () => {
          const idx = notifListeners.indexOf(cb);
          if (idx >= 0) notifListeners.splice(idx, 1);
        };
      },
    };

    const electronClient = new BridgeClient({ preferredMode: 'auto', preload: mockPreload });
    const hello = await electronClient.connect();
    expect(electronClient.mode).toBe('electron');
    expect(hello.mode).toBe('live');

    let receivedStatus = false;
    electronClient.on('status.changed', () => {
      receivedStatus = true;
    });
    for (const listener of notifListeners) {
      listener({ method: 'status.changed', params: { seq: 2, timestamp: new Date().toISOString(), status: {} } });
    }
    expect(receivedStatus).toBe(true);
    electronClient.dispose();

    // Failed Electron handshake falls back cleanly to DemoBridgeAdapter
    const brokenPreload = {
      rpc: async () => {
        throw new Error('Bridge binary not found');
      },
    };
    const fallbackClient = new BridgeClient({ preferredMode: 'auto', preload: brokenPreload });
    const fbHello = await fallbackClient.connect();
    expect(fallbackClient.mode).toBe('demo');
    expect(fbHello.mode).toBe('demo');
  });
});
