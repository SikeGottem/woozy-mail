// A large made-up inbox and a busy made-up calendar for the 'crowded' demo scenario, for judging how smoothly the app draws. example.com addresses only. Matches SampleCrowd.swift.
export const CROWD_PEOPLE = [
  'Ada', 'Bruno', 'Chidi', 'Dara', 'Elif', 'Farah', 'Goran', 'Hana',
  'Ivo', 'Jun', 'Kemi', 'Luca', 'Mina', 'Noor', 'Otto', 'Pia',
] as const;

export const CROWD_TOPICS = [
  'Signage proof for the north entrance',
  'Budget for the December shoot',
  'Room change on Thursday',
  'Contract with two small edits',
  'Photos from the weekend',
  'Question about the last invoice',
  'Notes from the call and what happens next',
  'Can we move the review?',
] as const;

export const CROWD_THREADS = 400;

export interface CrowdThread {
  readonly id: string;
  readonly name: string;
  readonly email: string;
  readonly subject: string;
  readonly minutesAgo: number;
  readonly body: string[];
  readonly unread: boolean;
  readonly bulk: boolean;
  readonly starred: boolean;
  readonly html?: string;
  readonly kind: 'needsYou' | 'fyi' | null;
}

/** Thread `index`, newest first: one in five is a designed email, two in three have a brief, one in four is unread. */
export function crowdThread(index: number): CrowdThread {
  const name = CROWD_PEOPLE[index % CROWD_PEOPLE.length];
  return {
    id: `crowd-${index}`,
    name: `${name} Example`,
    email: `${name.toLowerCase()}${index}@example.com`,
    subject: `${CROWD_TOPICS[index % CROWD_TOPICS.length]} ${index}`,
    minutesAgo: 20 + index * 47,
    body: [
      'Hi Alex,',
      ...Array.from(
        { length: 2 + (index % 5) },
        (_, n) =>
          `Paragraph ${n + 1}. It says enough to wrap over a few lines at the width of the reading pane, the way a real email does, and it ends here.`
      ),
      name,
    ],
    unread: index % 4 === 0,
    bulk: index % 11 === 5,
    starred: index % 13 === 0,
    html: index % 5 === 2 ? designedEmail(index) : undefined,
    kind: index % 3 === 1 ? null : index % 6 === 0 ? 'needsYou' : 'fyi',
  };
}

/** A long designed email: nested tables, a style sheet, colour blocks and pictures with no stated height, all inline. */
export function designedEmail(index: number): string {
  const rows = Array.from({ length: 12 + (index % 20) }, (_, n) => {
    const height = 60 + ((n * 37 + index * 13) % 160);
    const picture = `<svg xmlns='http://www.w3.org/2000/svg' width='220' height='${height}'><rect width='220' height='${height}' fill='%2388aacc'/></svg>`;
    return `<tr><td style="padding:16px 32px"><table width="100%" cellpadding="0" cellspacing="0"><tr>
<td width="50%" bgcolor="#efe7ff" class="p" style="padding:18px"><b>Item ${n}</b><br>Words about item ${n} that wrap over a couple of lines in a narrow cell.</td><td width="12"></td>
<td width="50%" class="p"><img alt="" style="max-width:100%" src="data:image/svg+xml;utf8,${picture}"></td>
</tr></table></td></tr>`;
  }).join('\n');
  return `<html><head><style>.h{font:700 26px Helvetica,Arial,sans-serif;color:#111}.p{font:15px/22px Helvetica,Arial,sans-serif;color:#444}</style></head>
<body style="margin:0;background:#f3f1ec"><table width="100%" cellpadding="0" cellspacing="0" bgcolor="#f3f1ec"><tr><td align="center" style="padding:24px 12px">
<table width="560" cellpadding="0" cellspacing="0" bgcolor="#ffffff"><tr><td class="h" style="padding:28px 32px 0">Issue ${index}</td></tr>
${rows}
</table></td></tr></table></body></html>`;
}

export interface CrowdEvent {
  /** Days from this week's Monday. */
  readonly day: number;
  readonly hour: number;
  readonly minute: number;
  readonly minutes: number;
  readonly title: string;
  readonly location?: string;
  /** Which of the three demo calendars it is on. */
  readonly calendar: number;
}

/** Twelve events a day over ten weeks, many overlapping. */
export function crowdEvents(): CrowdEvent[] {
  return Array.from({ length: 70 }, (_, index) => index - 28).flatMap((day) =>
    Array.from({ length: 12 }, (_, n) => ({
      day,
      hour: 7 + n,
      minute: (n % 2) * 30,
      minutes: 45 + (n % 4) * 30,
      title: CROWD_TOPICS[(n + Math.abs(day)) % CROWD_TOPICS.length],
      location: n % 3 === 0 ? `Room ${n}` : undefined,
      calendar: (n + Math.abs(day)) % 3,
    }))
  );
}
