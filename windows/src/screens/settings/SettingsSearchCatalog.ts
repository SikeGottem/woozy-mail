// 50-entry multi-token scored search catalog spanning all 9 Settings tabs (including AI Connections, Smart Auto-Sort, Native Google OAuth, Updates, and Windows To-Do Bar).
import type { KitIconName } from './SettingsVisualKit';
import type { VisualSettingsTab } from './SettingsChrome';

export interface SettingsSearchEntry {
  readonly id: string;
  readonly tab: VisualSettingsTab;
  readonly tabTitle: string;
  readonly icon: KitIconName;
  readonly title: string;
  readonly subtitle: string;
  readonly keywords: readonly string[];
}

export const SETTINGS_SEARCH_CATALOG: readonly SettingsSearchEntry[] = [
  // General
  {
    id: 'general-opens-on',
    tab: 'general',
    tabTitle: 'General',
    icon: 'home',
    title: 'Opens on & Home screen',
    subtitle: 'Choose which place opens at launch and toggle Home, Calendar, or Tasks.',
    keywords: ['startup', 'launch', 'home', 'places', 'rail', 'opening'],
  },
  {
    id: 'general-login',
    tab: 'general',
    tabTitle: 'General',
    icon: 'monitor',
    title: 'Launch at Windows login & tray',
    subtitle: 'Start Woozy Mail quietly when signing in to Windows and configure tray behavior.',
    keywords: ['windows', 'login', 'autostart', 'boot', 'tray', 'system tray', 'startup'],
  },
  {
    id: 'general-notifications',
    tab: 'general',
    tabTitle: 'General',
    icon: 'bell',
    title: 'Notifications & quiet hours',
    subtitle: 'Windows toast scope, 24-hour quiet hours schedule, event & task reminders.',
    keywords: ['toasts', 'alerts', 'dnd', 'do not disturb', 'quiet', 'night', 'reminders'],
  },
  {
    id: 'general-taskbar-badge',
    tab: 'general',
    tabTitle: 'General',
    icon: 'inbox',
    title: 'Taskbar badge count',
    subtitle: 'Show Needs you count, all unread mail, or no badge on the Windows taskbar.',
    keywords: ['dock', 'badge', 'unread', 'counter', 'taskbar'],
  },
  {
    id: 'general-clock',
    tab: 'general',
    tabTitle: 'General',
    icon: 'clock',
    title: '12-hour or 24-hour clock',
    subtitle: 'Format times across Mail, Calendar, snooze presets, and quiet hours.',
    keywords: ['time', '24h', '12h', 'am', 'pm', 'format'],
  },
  {
    id: 'general-updates',
    tab: 'general',
    tabTitle: 'General',
    icon: 'download',
    title: 'Updates & GitHub Releases',
    subtitle: 'Check for new Windows releases automatically or check now with one-click download.',
    keywords: ['update', 'version', 'release', 'github', 'upgrade', 'installer', 'check'],
  },
  {
    id: 'general-ftue',
    tab: 'general',
    tabTitle: 'General',
    icon: 'sparkles',
    title: 'Replay Setup Wizard (FTUE)',
    subtitle: 'Walk through accounts, AI models, writing voice, and themes again.',
    keywords: ['onboarding', 'ftue', 'tour', 'wizard', 'setup', 'guide', 'run setup guide', 'welcome', 'replay'],
  },

  // Accounts
  {
    id: 'accounts-google-oauth',
    tab: 'accounts',
    tabTitle: 'Accounts',
    icon: 'accounts',
    title: 'Continue with Google (Native OAuth)',
    subtitle: 'One-click Gmail and Google Calendar sign-in with PKCE and Windows Credential Manager.',
    keywords: ['gmail', 'google', 'oauth', 'pkce', 'calendar', 'sign in', 'login'],
  },
  {
    id: 'accounts-outlook',
    tab: 'accounts',
    tabTitle: 'Accounts',
    icon: 'accounts',
    title: 'Microsoft Outlook / Entra OAuth',
    subtitle: 'Connect work, school, or personal Microsoft 365 mailboxes via device code sign-in.',
    keywords: ['outlook', 'microsoft', 'office365', 'entra', 'device code', 'uni', 'work'],
  },
  {
    id: 'accounts-imap',
    tab: 'accounts',
    tabTitle: 'Accounts',
    icon: 'shieldCheck',
    title: 'IMAP / SMTP (iCloud, Fastmail, Custom)',
    subtitle: 'Strict TLS 1.2+ / STARTTLS connections with passwords stored in Windows Credential Manager.',
    keywords: ['imap', 'smtp', 'icloud', 'fastmail', 'yahoo', 'tls', 'starttls', 'app password'],
  },
  {
    id: 'accounts-gog',
    tab: 'accounts',
    tabTitle: 'Accounts',
    icon: 'terminal',
    title: 'Legacy gog.exe CLI Gmail',
    subtitle: 'Fallback status and setup commands for existing gog.exe CLI accounts.',
    keywords: ['gog', 'gog.exe', 'cli', 'legacy', 'winget'],
  },
  {
    id: 'accounts-default-send',
    tab: 'accounts',
    tabTitle: 'Accounts',
    icon: 'send',
    title: 'Default send account & signatures',
    subtitle: 'Pick which account sends new emails, account colours, and per-account signatures.',
    keywords: ['from', 'signature', 'color', 'dot', 'rename', 'default'],
  },

  // AI Connections
  {
    id: 'ai-two-role',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'ai',
    title: 'Two-Role AI Routing (Fast Scanner vs Writer)',
    subtitle: 'Pair an ultra-fast sorter for inbox triage with a strong reasoning model for replies.',
    keywords: ['routing', 'scanner', 'writer', 'fast', 'reasoning', 'triage', 'model', 'roles'],
  },
  {
    id: 'ai-jev',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'sliders',
    title: 'Jev System 1 (TypeSafe AI)',
    subtitle: 'Calibrated $0.04/1M System 1 inbox sorter and labeler (scanner role only).',
    keywords: ['jev', 'typesafe', 'system 1', 'sorter', 'triage', 'cheap'],
  },
  {
    id: 'ai-groq',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'zap',
    title: 'Groq Free (~150ms)',
    subtitle: 'Free-tier ultra-fast Llama 3.1 8B scanner and Llama 3.3 70B writer.',
    keywords: ['groq', 'free', 'llama', 'fast', 'instant'],
  },
  {
    id: 'ai-gemini',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'sparkles',
    title: 'Google Gemini (Continue with Google / API key)',
    subtitle: '1M context Gemini 2.5 Flash-Lite scanner and Flash/Pro writer via Google OAuth or API key.',
    keywords: ['gemini', 'google', 'oauth', 'flash', 'pro', 'free'],
  },
  {
    id: 'ai-openai',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'zap',
    title: 'OpenAI (GPT-4.1 nano / mini)',
    subtitle: 'Direct OpenAI API key connection stored safely in Windows Credential Manager.',
    keywords: ['openai', 'gpt', 'chatgpt', 'api key', 'nano', 'mini'],
  },
  {
    id: 'ai-anthropic',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'wand',
    title: 'Anthropic API (Claude Haiku & Sonnet)',
    subtitle: 'Direct Claude API key for fast scanning and nuanced reply writing on Windows.',
    keywords: ['anthropic', 'claude', 'haiku', 'sonnet', 'api key'],
  },
  {
    id: 'ai-openrouter',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'globe',
    title: 'OpenRouter',
    subtitle: 'One API key for 100+ free and frontier cloud models.',
    keywords: ['openrouter', 'models', 'proxy', 'multi'],
  },
  {
    id: 'ai-ollama-lmstudio',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'hardDrive',
    title: 'Ollama & LM Studio (100% Local $0)',
    subtitle: 'Private localhost models on 127.0.0.1:11434 (Ollama) or 127.0.0.1:1234 (LM Studio).',
    keywords: ['ollama', 'lm studio', 'lmstudio', 'local', 'localhost', 'qwen', 'private', 'offline'],
  },
  {
    id: 'ai-cli-subscriptions',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'terminal',
    title: 'Claude Code, Codex & Gemini CLI Subscriptions',
    subtitle: 'Auto-detect existing AI subscriptions and sign in without separate API billing.',
    keywords: ['claude code', 'codex', 'cli', 'subscription', 'pro', 'plus', 'auth'],
  },
  {
    id: 'ai-health',
    tab: 'ai',
    tabTitle: 'AI Connections',
    icon: 'shieldCheck',
    title: 'AI Health Status & Test Connection',
    subtitle: 'Live provider latency checks, error alerts, and Credential Manager key storage.',
    keywords: ['health', 'test', 'latency', 'error', 'alert', 'status', 'credential manager'],
  },

  // Mail
  {
    id: 'mail-smart-autosort',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'tag',
    title: 'Smart Auto-Sort & custom labels',
    subtitle: 'Automatically classify mail into Finance, Meetings, Travel, Delivery, and custom labels.',
    keywords: ['auto-sort', 'autosort', 'smart', 'labels', 'triage', 'sort', 'rebrief', 're-sort'],
  },
  {
    id: 'mail-promo-fold',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'archive',
    title: 'Promo Auto-Fold guardrail',
    subtitle: 'Automatically fold low-importance promotional emails and newsletters out of your way.',
    keywords: ['promo', 'promotions', 'newsletter', 'bulk', 'fold', 'receipts', 'guardrail'],
  },
  {
    id: 'mail-undo-send',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'send',
    title: 'Undo send delay',
    subtitle: 'Hold outgoing replies for 5, 8, 15, or 30 seconds so you can pull them back.',
    keywords: ['undo', 'send', 'delay', 'cancel', 'seconds', 'toast'],
  },
  {
    id: 'mail-remote-images',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'shield',
    title: 'Remote images & tracking pixels',
    subtitle: 'Block remote web images by default and strip 1×1 tracking pixels before rendering.',
    keywords: ['privacy', 'images', 'remote', 'trackers', 'pixels', 'block', 'plain text'],
  },
  {
    id: 'mail-reply-default',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'replyAll',
    title: 'Reply default & after archiving',
    subtitle: 'Choose Reply vs Reply all on R and where focus moves after archiving.',
    keywords: ['reply', 'reply all', 'archive', 'next email', 'mark read', 'quoted'],
  },
  {
    id: 'mail-layout',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'columns',
    title: 'Inbox layout, second line & Today strip',
    subtitle: 'Toggle AI summary second line, Today schedule beside Mail, and sync frequency.',
    keywords: ['second line', 'today strip', 'layout', 'refresh', 'sync', 'opening filter'],
  },
  {
    id: 'mail-snooze',
    tab: 'mail',
    tabTitle: 'Mail',
    icon: 'clock',
    title: 'Snooze time presets',
    subtitle: 'Customize Tomorrow morning, This weekend, and Later today snooze times.',
    keywords: ['snooze', 'morning', 'weekend', 'later', 'remind'],
  },

  // Calendar
  {
    id: 'calendar-view',
    tab: 'calendar',
    tabTitle: 'Calendar',
    icon: 'calendar',
    title: 'Calendar view, week start & weekends',
    subtitle: 'Live mini-calendar preview for Day/Week/Month, Monday/Sunday start, and weekend toggle.',
    keywords: ['day', 'week', 'month', 'monday', 'sunday', 'weekends', 'schedule'],
  },
  {
    id: 'calendar-working-hours',
    tab: 'calendar',
    tabTitle: 'Calendar',
    icon: 'sun',
    title: 'Working hours & default event length',
    subtitle: 'Set day start hour, default new-event start hour, duration, and target calendar.',
    keywords: ['hours', 'event length', 'duration', 'default calendar', 'new event'],
  },
  {
    id: 'calendar-second-tz',
    tab: 'calendar',
    tabTitle: 'Calendar',
    icon: 'globe',
    title: 'Second time zone & dual clock',
    subtitle: 'Compare your local clock side-by-side with any IANA time zone and share free times.',
    keywords: ['timezone', 'time zone', 'second', 'dual clock', 'iana', 'utc', 'world'],
  },

  // Tasks
  {
    id: 'tasks-views',
    tab: 'tasks',
    tabTitle: 'Tasks',
    icon: 'tasks',
    title: 'Projects view, tree direction & table sort',
    subtitle: 'Pick Tree, Board, or Table view, Left-to-right vs Top-to-bottom flow, and default sort.',
    keywords: ['tree', 'board', 'table', 'flow', 'sort', 'projects', 'rail'],
  },
  {
    id: 'tasks-todobar',
    tab: 'tasks',
    tabTitle: 'Tasks',
    icon: 'zap',
    title: 'Floating To-Do Bar (Alt+Space) & Sticky Notes',
    subtitle: 'Global Windows quick capture, daily sticky notes, and shortcut conflict fallback.',
    keywords: ['todobar', 'to-do bar', 'floating', 'alt+space', 'sticky', 'capture', 'powertoys'],
  },

  // Writing
  {
    id: 'writing-profile',
    tab: 'writing',
    tabTitle: 'Writing',
    icon: 'writing',
    title: 'Name, sign-offs & writing identity',
    subtitle: 'Personalize your name, casual & formal sign-offs, and style notes.',
    keywords: ['name', 'sign-off', 'signoff', 'signature', 'profile', 'identity'],
  },
  {
    id: 'writing-tone-chips',
    tab: 'writing',
    tabTitle: 'Writing',
    icon: 'sparkles',
    title: 'Tone starter chips & live reply preview',
    subtitle: 'Pick Warm & concise, Direct & crisp, Friendly & detailed, or Formal & polished.',
    keywords: ['tone', 'style', 'chips', 'preview', 'casual', 'formal', 'voice'],
  },
  {
    id: 'writing-voice-matching',
    tab: 'writing',
    tabTitle: 'Writing',
    icon: 'userCheck',
    title: 'Sent-mail voice matching & cross-thread context',
    subtitle: 'Learn from your real sent replies and recent threads with the same contact.',
    keywords: ['voice', 'sent mail', 'samples', 'cross-thread', 'context', 'pre-draft'],
  },
  {
    id: 'writing-snippets',
    tab: 'writing',
    tabTitle: 'Writing',
    icon: 'message',
    title: 'Reply snippets (;shortcut)',
    subtitle: 'Create, edit, and delete reusable reply phrases stored in snippets.json.',
    keywords: ['snippets', 'templates', 'macros', 'shortcut', 'expand', ';cal'],
  },

  // Appearance
  {
    id: 'appearance-themes',
    tab: 'appearance',
    tabTitle: 'Appearance',
    icon: 'appearance',
    title: '20 curated themes & mood presets',
    subtitle: 'Live Studio preview across Glass, Editorial, Retro & Bold, and Clean & Dark themes.',
    keywords: ['theme', 'themes', 'mood', 'dark', 'light', 'system', 'bento', 'neubrutal'],
  },
  {
    id: 'appearance-accent',
    tab: 'appearance',
    tabTitle: 'Appearance',
    icon: 'appearance',
    title: 'Accent colour & custom theme overrides',
    subtitle: 'Choose from 10 accent swatches or override Background, Panels, Text, and Accent.',
    keywords: ['accent', 'color', 'colour', 'swatch', 'hex', 'custom'],
  },
  {
    id: 'appearance-craft',
    tab: 'appearance',
    tabTitle: 'Appearance',
    icon: 'sliders',
    title: 'Font, text size, surface, corners & contrast',
    subtitle: 'Fine-tune density, glass/solid surfaces, corner softness, and high-contrast mode.',
    keywords: ['font', 'text size', 'density', 'contrast', 'corners', 'surface', 'glass', 'wallpaper'],
  },

  // Shortcuts
  {
    id: 'shortcuts-reference',
    tab: 'shortcuts',
    tabTitle: 'Shortcuts',
    icon: 'shortcuts',
    title: 'Windows keyboard shortcuts (Ctrl / Alt / Shift)',
    subtitle: 'Searchable reference for Mail, Calendar, Tasks, Compose, and Floating To-Do Bar.',
    keywords: ['keyboard', 'shortcut', 'keys', 'ctrl', 'alt', 'shift', 'hotkeys', 'alt+space'],
  },
];

export function searchSettingsCatalog(rawQuery: string): SettingsSearchEntry[] {
  const tokens = rawQuery
    .trim()
    .toLowerCase()
    .split(/\s+/)
    .filter(Boolean);
  if (tokens.length === 0) return [];

  const scored: Array<{ entry: SettingsSearchEntry; score: number }> = [];

  for (const entry of SETTINGS_SEARCH_CATALOG) {
    const titleLower = entry.title.toLowerCase();
    const subtitleLower = entry.subtitle.toLowerCase();
    const tabLower = entry.tabTitle.toLowerCase();
    const kwLower = entry.keywords.map((k) => k.toLowerCase());

    let totalScore = 0;
    let allMatched = true;

    for (const tok of tokens) {
      let best = 0;
      if (titleLower === tok) best = Math.max(best, 100);
      else if (titleLower.startsWith(tok)) best = Math.max(best, 80);
      else if (titleLower.includes(tok)) best = Math.max(best, 60);

      for (const kw of kwLower) {
        if (kw === tok) best = Math.max(best, 90);
        else if (kw.startsWith(tok)) best = Math.max(best, 70);
        else if (kw.includes(tok)) best = Math.max(best, 48);
      }

      if (tabLower.startsWith(tok)) best = Math.max(best, 52);
      else if (tabLower.includes(tok)) best = Math.max(best, 36);

      if (subtitleLower.includes(tok)) best = Math.max(best, 30);

      if (best === 0) {
        allMatched = false;
        break;
      }
      totalScore += best;
    }

    if (allMatched && totalScore > 0) {
      scored.push({ entry, score: totalScore });
    }
  }

  scored.sort((a, b) => b.score - a.score || a.entry.title.localeCompare(b.entry.title));
  return scored.map((s) => s.entry);
}
