// The Windows minimise, maximise and close buttons at the end of the top bar, and what a double click on the bar does.
import React, { useCallback, useEffect, useState, type CSSProperties } from 'react';
import { rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { WinCloseGlyph, WinMaximizeGlyph, WinMinimizeGlyph, WinRestoreGlyph } from '../shell/shellChrome';
import { UNFOLD } from './unfoldStyle';

export type DragCss = CSSProperties & { WebkitAppRegion?: 'drag' | 'no-drag' };

export function useWindowControls(): {
  readonly maximized: boolean;
  readonly minimize: () => void;
  readonly toggleMaximize: () => void;
  readonly close: () => void;
} {
  const [maximized, setMaximized] = useState(false);

  useEffect(() => {
    const controls = typeof window !== 'undefined' ? window.woozy?.windowControls : undefined;
    if (!controls) return;
    let alive = true;
    void controls
      .isMaximized()
      .then((on) => {
        if (alive) setMaximized(Boolean(on));
      })
      .catch(() => {});
    const stop = controls.onMaximizedChange?.((on) => setMaximized(Boolean(on)));
    return () => {
      alive = false;
      stop?.();
    };
  }, []);

  const minimize = useCallback(() => {
    if (window.woozy?.windowControls?.minimize) void window.woozy.windowControls.minimize();
    else void window.woozy?.windowControl?.('minimize');
  }, []);

  const toggleMaximize = useCallback(() => {
    if (window.woozy?.windowControls?.toggleMaximize) {
      void window.woozy.windowControls
        .toggleMaximize()
        .then((on) => setMaximized(Boolean(on)))
        .catch(() => {});
    } else {
      void window.woozy?.windowControl?.('maximize');
      setMaximized((on) => !on);
    }
  }, []);

  const close = useCallback(() => {
    if (window.woozy?.windowControls?.close) void window.woozy.windowControls.close();
    else void window.woozy?.windowControl?.('close');
  }, []);

  return { maximized, minimize, toggleMaximize, close };
}

function CaptionButton({
  label,
  danger = false,
  onClick,
  children,
}: {
  readonly label: string;
  readonly danger?: boolean;
  readonly onClick: () => void;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const [pressed, setPressed] = useState(false);
  const hot = hovering || pressed;
  // Close turns Windows' own red, as every window's does.
  const fill = danger ? (pressed ? '#B22A1E' : '#C42B1C') : rgbaToCss(pressed ? ink.selection : ink.buttonFill);
  const style: DragCss = {
    WebkitAppRegion: 'no-drag',
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    width: UNFOLD.bar,
    height: UNFOLD.bar - 1,
    padding: 0,
    border: 'none',
    backgroundColor: hot ? fill : 'transparent',
    color: hot && danger ? '#FFFFFF' : rgbaToCss(hot ? ink.primary : ink.secondary),
    cursor: 'default',
    flexShrink: 0,
  };
  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => {
        setHovering(false);
        setPressed(false);
      }}
      onMouseDown={() => setPressed(true)}
      onMouseUp={() => setPressed(false)}
      className="woozy-focusable unfold-inset"
      style={style}
    >
      {children}
    </button>
  );
}

export function WindowControls({ controls }: { readonly controls: ReturnType<typeof useWindowControls> }): React.ReactElement {
  return (
    <div role="group" aria-label="Window controls" style={{ display: 'inline-flex', alignSelf: 'flex-start', flexShrink: 0 }}>
      <CaptionButton label="Minimize" onClick={controls.minimize}>
        <WinMinimizeGlyph />
      </CaptionButton>
      <CaptionButton label={controls.maximized ? 'Restore' : 'Maximize'} onClick={controls.toggleMaximize}>
        {controls.maximized ? <WinRestoreGlyph /> : <WinMaximizeGlyph />}
      </CaptionButton>
      <CaptionButton label="Close" danger onClick={controls.close}>
        <WinCloseGlyph />
      </CaptionButton>
    </div>
  );
}
