// Inline column Banner and text-edge EmptyState matching Components.swift and docs/DESIGN.md.
import React, { type CSSProperties } from 'react';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { ICON_SIZE, SPACE, type CardTone } from '../../theme/types';
import { InfoCard, ProgressDot } from './Cards';
import { IconButton } from './IconButton';
import { MailIcon, type IconInput } from './Icons';
import { TextButton } from './TextButton';

export interface BannerProps {
  readonly tone?: CardTone;
  readonly text: string;
  /** Optional concise second-line explanation (e.g. AI health or sync details). */
  readonly detail?: string;
  /** Optional leading icon rendered beside the banner text. */
  readonly icon?: IconInput;
  readonly actionTitle?: string;
  readonly onAction?: () => void;
  /** Optional secondary quiet action (e.g. "Dismiss" next to "Fix AI"). */
  readonly secondaryActionTitle?: string;
  readonly onSecondaryAction?: () => void;
  /** Optional close xmark handler. */
  readonly onDismiss?: () => void;
  /** Aligns fill to Edge.box and puts tone dot in the 22px list margin. */
  readonly inMargin?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function Banner({
  tone = 'red',
  text,
  detail,
  icon,
  actionTitle,
  onAction,
  secondaryActionTitle,
  onSecondaryAction,
  onDismiss,
  inMargin = false,
  className,
  style,
}: BannerProps): React.ReactElement {
  const ink = useInk();
  const typo = resolveRoleTypography(ink, 'note', detail ? 500 : 400, 'body');
  const detailTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const iconToneColor =
    tone === 'red'
      ? ink.red
      : tone === 'amber'
        ? ink.amber
        : tone === 'green'
          ? ink.green
          : ink.secondary;

  return (
    <InfoCard tone={icon ? 'plain' : tone} inMargin={inMargin} className={className} style={style}>
      <div style={{ display: 'flex', alignItems: detail ? 'flex-start' : 'baseline', gap: SPACE.s }}>
        {icon !== undefined && (
          <span style={{ display: 'inline-flex', alignItems: 'center', marginTop: detail ? 2 : 0, flexShrink: 0 }}>
            <MailIcon icon={icon} size={ICON_SIZE.control} weight={600} color={rgbaToCss(iconToneColor)} />
          </span>
        )}
        <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
          <span
            style={{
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
          {detail && (
            <span
              style={{
                fontFamily: detailTypo.fontFamily,
                fontSize: detailTypo.fontSizePx,
                fontWeight: detailTypo.fontWeight,
                lineHeight: detailTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {detail}
            </span>
          )}
        </div>
        {(actionTitle || secondaryActionTitle || onDismiss) && (
          <span
            style={{
              flexShrink: 0,
              display: 'inline-flex',
              alignItems: 'center',
              gap: SPACE.m,
              marginTop: detail ? -2 : -SPACE.s,
              marginBottom: detail ? -2 : -SPACE.s,
            }}
          >
            {actionTitle && onAction && (
              <TextButton title={actionTitle} tone="accent" onClick={onAction} />
            )}
            {secondaryActionTitle && onSecondaryAction && (
              <TextButton title={secondaryActionTitle} tone="quiet" onClick={onSecondaryAction} />
            )}
            {onDismiss && (
              <IconButton
                icon="xmark"
                label="Dismiss"
                help="Dismiss"
                size="compact"
                onClick={onDismiss}
              />
            )}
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
