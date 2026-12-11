// FTUE Step 4 (index 3: Look & Theme) reusing AppearanceLivePreview, MoodPresetStrip, Light/Dark/System, Surface, AccentPickerSection, and 20-theme gallery with live updates.
import React from 'react';
import { useApp } from '../../state/AppContext';
import { fixesLookPart } from '../../theme/themes';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import { SPACE, type AppearanceMood, type LookAppearance, type LookSurface } from '../../theme/types';
import type { ThemeId } from '../../types/models';
import {
  AccentPickerSection,
  AppearanceLivePreview,
  MoodPresetStrip,
  ThemeGalleryGrid,
} from '../settings/AppearanceTab';
import { SettingsCardSection, VisualPillBar } from '../settings/SettingsVisualKit';

export function FTUELookStep(): React.ReactElement {
  const ink = useInk();
  const { updateAppearance, updatePreferences } = useApp();
  const {
    theme,
    look,
    setThemeId,
    setCustomAccent,
    updateLook,
    applyMood,
  } = useTheme();
  const surfaceLocked = fixesLookPart(ink, 'surface');

  const handleApplyMood = (mood: AppearanceMood): void => {
    applyMood(mood);
    void updateAppearance({ theme: mood.themeID as ThemeId, accent: null });
    void updatePreferences({
      font: mood.font,
      corners: mood.corners,
      surface: mood.surface,
      selection: mood.selection,
      depth: mood.depth,
      dividers: mood.dividers,
    });
  };

  const handleSelectTheme = (id: ThemeId): void => {
    setThemeId(id);
    void updateAppearance({ theme: id });
  };

  const handleSelectAccent = (hex: string | null): void => {
    setCustomAccent(hex);
    void updateAppearance({ accent: hex });
  };

  const handleAppearanceMode = (mode: LookAppearance): void => {
    updateLook({ appearance: mode });
    void updatePreferences({ appearance: mode });
  };

  const handleSurfaceMode = (surface: LookSurface): void => {
    updateLook({ surface });
    void updatePreferences({ surface });
  };

  return (
    <div data-testid="ftue-step-content-look" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      <AppearanceLivePreview />

      <SettingsCardSection
        icon="sparkles"
        title="Quick mood presets"
        subtitle="One click sets theme, surface, and light/dark harmony."
      >
        <MoodPresetStrip onSelectMood={handleApplyMood} />
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
          <VisualPillBar<LookAppearance>
            label="Appearance mode"
            value={theme.alwaysDark ? 'dark' : look.appearance}
            disabled={theme.alwaysDark}
            options={[
              { value: 'system', label: 'System' },
              { value: 'light', label: 'Light' },
              { value: 'dark', label: 'Dark' },
            ]}
            onChange={handleAppearanceMode}
          />
          <VisualPillBar<LookSurface>
            label="Surface style"
            value={surfaceLocked ? 'theme' : look.surface}
            disabled={surfaceLocked}
            options={[
              { value: 'theme', label: 'Theme' },
              { value: 'solid', label: 'Clean' },
              { value: 'glass', label: 'Glass' },
              { value: 'ruled', label: 'Ruled' },
            ]}
            onChange={handleSurfaceMode}
          />
        </div>
      </SettingsCardSection>

      <SettingsCardSection icon="appearance" title="Accent colour">
        <AccentPickerSection onSelectAccent={handleSelectAccent} />
      </SettingsCardSection>

      <SettingsCardSection
        icon="appearance"
        title="Theme gallery (20 themes)"
        subtitle="Pick any theme — changes apply to Woozy Mail immediately."
      >
        <ThemeGalleryGrid onSelectTheme={handleSelectTheme} />
      </SettingsCardSection>
    </div>
  );
}
