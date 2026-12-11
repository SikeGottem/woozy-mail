// Inline v0.14.3 AI Health alert banner mirroring macOS Panes.swift:377-400 & SettingsAIConnections.swift:56-109.
import React, { type CSSProperties } from 'react';
import { AlertTriangle } from 'lucide-react';
import { TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { resolveRoleTypography, rgbaToCss, withAlpha } from '../../theme';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, type HomeLook } from '../../theme/types';
import { useAiHealthAlert, type AIHealthAlert } from './v14WritingBridge';

export interface AIHealthAlertBannerProps {
  /** Optional explicit alert override (defaults to live bridge `ai.health.get` / `ai.healthChanged`). */
  readonly alert?: AIHealthAlert | null;
  /** Visual variant adapting spacing and contrast to Home, Inbox, or Compose/Reply surfaces. */
  readonly variant?: 'default' | 'compact' | 'home';
  /** Required when `variant === 'home'` so text stays WCAG >= 4.5:1 over deep color or wallpaper. */
  readonly homeLook?: HomeLook;
  /** Override action when clicking "Fix AI" (defaults to opening Settings -> Writing). */
  readonly onFixAi?: () => void;
  /** Override action when clicking "Dismiss". */
  readonly onDismiss?: (id?: string) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function AIHealthAlertBanner({
  alert: alertProp,
  variant = 'default',
  homeLook,
  onFixAi,
  onDismiss,
  className,
  style,
}: AIHealthAlertBannerProps): React.ReactElement | null {
  const ink = useInk();
  const { openSettings } = useApp();
  const { alert, dismiss } = useAiHealthAlert(alertProp, onDismiss);

  if (!alert) return null;

  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const smallBoldTypo = resolveRoleTypography(ink, 'small', 600, 'body');
  const toneColor = alert.fellBackToOnDevice ? ink.amber : ink.red;

  const handleFix = (): void => {
    if (onFixAi) {
      onFixAi();
    } else {
      openSettings('writing');
    }
  };

  if (variant === 'home' && homeLook) {
    const fgCss = rgbaToCss(withAlpha(homeLook.words, homeLook.words.a * 0.94));
    const quietCss = rgbaToCss(withAlpha(homeLook.words, homeLook.words.a * 0.72));
    const bgCss = rgbaToCss(withAlpha(homeLook.card, Math.min(1, homeLook.card.a + 0.08)));
    const borderCss = rgbaToCss(withAlpha(homeLook.words, 0.22));
    const isRuled = ink.style.cards === 'ruled';
    const textCss = isRuled ? fgCss : rgbaToCss(ink.primary);
    const subCss = isRuled ? quietCss : rgbaToCss(ink.secondary);

    return (
      <div
        role="alert"
        data-testid="ai-health-alert-banner"
        data-severity={alert.fellBackToOnDevice ? 'warning' : 'error'}
        className={className}
        style={{
          display: 'flex',
          alignItems: 'center',
          flexWrap: 'wrap',
          gap: SPACE.s,
          padding: `${SPACE.s}px ${SPACE.m}px`,
          borderRadius: ink.style.squareShapes ? 0 : ink.radius.control,
          backgroundColor: isRuled ? 'transparent' : bgCss,
          border: `1px solid ${borderCss}`,
          ...style,
        }}
      >
        <AlertTriangle
          size={14}
          strokeWidth={2}
          color={rgbaToCss(toneColor)}
          aria-hidden="true"
          style={{ flexShrink: 0 }}
        />
        <span
          style={{
            flex: 1,
            minWidth: 160,
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            lineHeight: smallTypo.lineHeightCss,
            color: textCss,
          }}
        >
          {alert.summary}
          {alert.fellBackToOnDevice && alert.detail ? (
            <span style={{ color: subCss }}> · {alert.detail}</span>
          ) : null}
        </span>
        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.m, flexShrink: 0 }}>
          <button
            type="button"
            onClick={handleFix}
            className="home-focus-ring"
            style={{
              border: 'none',
              background: 'transparent',
              padding: '2px 4px',
              cursor: 'pointer',
              fontFamily: smallBoldTypo.fontFamily,
              fontSize: smallBoldTypo.fontSizePx,
              fontWeight: 600,
              color: isRuled ? fgCss : rgbaToCss(ink.accentText),
              textDecoration: isRuled ? 'underline' : 'none',
            }}
          >
            Fix AI
          </button>
          <button
            type="button"
            onClick={() => void dismiss()}
            className="home-focus-ring"
            style={{
              border: 'none',
              background: 'transparent',
              padding: '2px 4px',
              cursor: 'pointer',
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: subCss,
            }}
          >
            Dismiss
          </button>
        </div>
      </div>
    );
  }

  return (
    <div
      role="alert"
      data-testid="ai-health-alert-banner"
      data-severity={alert.fellBackToOnDevice ? 'warning' : 'error'}
      className={className}
      style={{
        display: 'flex',
        alignItems: 'flex-start',
        gap: SPACE.s,
        padding: variant === 'compact' ? `${SPACE.xs + 2}px ${SPACE.s}px` : `${SPACE.s}px ${SPACE.m}px`,
        borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
        backgroundColor: rgbaToCss(withAlpha(toneColor, ink.isDark ? 0.16 : 0.1)),
        border: `var(--ink-hairline) solid ${rgbaToCss(withAlpha(toneColor, 0.42))}`,
        ...style,
      }}
    >
      <AlertTriangle
        size={13}
        strokeWidth={2}
        color={rgbaToCss(toneColor)}
        aria-hidden="true"
        style={{ flexShrink: 0, marginTop: 2 }}
      />
      <div
        style={{
          flex: 1,
          minWidth: 0,
          display: 'flex',
          flexDirection: 'column',
          gap: 2,
        }}
      >
        <span
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            lineHeight: smallTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          {alert.summary}
        </span>
        {variant === 'default' && alert.detail && alert.detail !== alert.summary && (
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              lineHeight: smallTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {alert.detail}
          </span>
        )}
      </div>
      <div
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: SPACE.s,
          flexShrink: 0,
        }}
      >
        <TextButton
          title="Fix AI"
          tone="accent"
          size="compact"
          help="Open AI connection settings"
          onClick={handleFix}
        />
        <TextButton
          title="Dismiss"
          tone="quiet"
          size="compact"
          help="Dismiss this AI health alert"
          onClick={() => void dismiss()}
        />
      </div>
    </div>
  );
}
