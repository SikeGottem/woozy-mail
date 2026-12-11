// Inline column Banner and text-edge EmptyState matching Components.swift and docs/DESIGN.md.
import React, { type CSSProperties } from 'react';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, type CardTone } from '../../theme/types';
import { InfoCard, ProgressDot } from './Cards';
import { TextButton } from './TextButton';

export interface BannerProps {
  readonly tone?: CardTone;
  readonly text: string;
  readonly actionTitle?: string;
  readonly onAction?: () => void;
  /** Aligns fill to Edge.box and puts tone dot in the 22px list margin. */
  readonly inMargin?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function Banner({
  tone = 'red',
  text,
  actionTitle,
  onAction,
  inMargin = false,
  className,
  style,
}: BannerProps): React.ReactElement {
  const ink = useInk();
  const typo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <InfoCard tone={tone} inMargin={inMargin} className={className} style={style}>
      <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
        <span
          style={{
            flex: 1,
            minWidth: 0,
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: typo.fontWeight,
            lineHeight: typo.lineHeightCss,
            color: rgbaToCss(ink.primary),
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {text}
        </span>
        {actionTitle && onAction && (
          <span style={{ flexShrink: 0, marginTop: -SPACE.s, marginBottom: -SPACE.s }}>
            <TextButton title={actionTitle} tone="accent" onClick={onAction} />
          </span>
        )}
      </div>
    </InfoCard>
  );
}

export interface EmptyStateProps {
  readonly title: string;
  readonly detail?: string;
  readonly busy?: boolean;
  readonly actionTitle?: string;
  readonly onAction?: () => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function EmptyState({
  title,
  detail,
  busy = false,
  actionTitle,
  onAction,
  className,
  style,
}: EmptyStateProps): React.ReactElement {
  const ink = useInk();
  const typo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'flex-start',
        gap: SPACE.xs,
        width: '100%',
        ...style,
      }}
    >
      <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
        <span
          style={{
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: typo.fontWeight,
            lineHeight: typo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {title}
        </span>
        {busy && <ProgressDot />}
      </div>
      {detail && (
        <span
          style={{
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: typo.fontWeight,
            lineHeight: typo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {detail}
        </span>
      )}
      {actionTitle && onAction && (
        <TextButton title={actionTitle} tone="accent" onClick={onAction} />
      )}
    </div>
  );
}
