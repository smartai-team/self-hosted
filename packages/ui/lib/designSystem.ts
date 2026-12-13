type ThemeScale = {
  bg: string;
  bgEnd: string;
  radialAccent: string;
  bgAlt: string;
  surface: string;
  surfaceMuted: string;
  surfaceOverlay: string;
  border: string;
  borderStrong: string;
  text: string;
  textMuted: string;
  textSoft: string;
  primary: string;
  primaryStrong: string;
  primarySoft: string;
  success: string;
  warning: string;
  danger: string;
  workflowOverlay: string;
  pillSecondaryBorder: string;
  pillSecondaryBg: string;
  pillSecondaryHoverBg: string;
  pillSecondaryText: string;
  segmentBg: string;
  segmentHoverBg: string;
  segmentHoverText: string;
  segmentActiveBg: string;
  segmentActiveText: string;
  hoverSoft: string;
  shadowSoft: string;
  shadowStrong: string;
  fieldBorder: string;
  fieldBorderStrong: string;
  fieldBg: string;
  fieldRing: string;
  fieldShadow: string;
  fieldInset: string;
  fieldInsetFocus: string;
  placeholder: string;
};

type FontPreset = {
  id: string;
  label: string;
  title: string;
  body: string;
  mono: string;
};

type ColorPreset = {
  id: string;
  label: string;
  light: Partial<ThemeScale>;
  dark: Partial<ThemeScale>;
};

type ThemeOverrides = {
  fonts?: Partial<Pick<FontPreset, "title" | "body" | "mono">>;
  light?: Partial<ThemeScale>;
  dark?: Partial<ThemeScale>;
};

export type ThemeColorCustomPalette = {
  primary: string;
  primaryStrong: string;
  primarySoft: string;
};

export type PersistedThemeColorSettings = {
  colorPresetId?: string | null;
  customColors?: Partial<ThemeColorCustomPalette> | null;
};

export type DesignSystemSelection = {
  fontPresetId?: string;
  colorPresetId?: string;
  overrides?: ThemeOverrides;
};

export type AppliedDesignSystem = {
  fontPresetId: FontPresetId;
  colorPresetId: ColorPresetId;
};

const FONT_PRESET_STORAGE_KEY = "mc.design.fontPreset.v1";
const COLOR_PRESET_STORAGE_KEY = "mc.design.colorPreset.v1";

const BASE_LIGHT_THEME: ThemeScale = {
  bg: "#f8fafc",
  bgEnd: "#ffffff",
  radialAccent: "rgba(99, 102, 241, 0.12)",
  bgAlt: "#eef2ff",
  surface: "#ffffff",
  surfaceMuted: "#f1f5f9",
  surfaceOverlay: "#f8fafc",
  border: "#e2e8f0",
  borderStrong: "#cbd5e1",
  text: "#0f172a",
  textMuted: "#475569",
  textSoft: "#64748b",
  primary: "#4f46e5",
  primaryStrong: "#4338ca",
  primarySoft: "#e0e7ff",
  success: "#059669",
  warning: "#d97706",
  danger: "#e11d48",
  workflowOverlay: "rgba(15, 23, 42, 0.34)",
  pillSecondaryBorder: "#e2e8f0",
  pillSecondaryBg: "#ffffff",
  pillSecondaryHoverBg: "#f8fafc",
  pillSecondaryText: "#334155",
  segmentBg: "#f8fafc",
  segmentHoverBg: "#e2e8f0",
  segmentHoverText: "#334155",
  segmentActiveBg: "#e0e7ff",
  segmentActiveText: "#4338ca",
  hoverSoft: "#e2e8f0",
  shadowSoft: "rgba(15, 23, 42, 0.05)",
  shadowStrong: "rgba(15, 23, 42, 0.08)",
  fieldBorder: "transparent",
  fieldBorderStrong: "transparent",
  /* Fallback before bootstrap; applyGlobalDesignSystem derives from bg */
  fieldBg: "color-mix(in srgb, #f8fafc 86%, #0f172a 14%)",
  fieldRing: "0 0 0 3px rgba(79, 70, 229, 0.18)",
  fieldShadow: "none",
  fieldInset: "transparent",
  fieldInsetFocus: "transparent",
  placeholder: "#64748b",
};

const BASE_DARK_THEME: ThemeScale = {
  bg: "#020617",
  bgEnd: "#0b1220",
  radialAccent: "rgba(45, 212, 191, 0.11)",
  bgAlt: "#111b2f",
  surface: "#0f172a",
  surfaceMuted: "#16233a",
  surfaceOverlay: "rgba(15, 23, 42, 0.82)",
  border: "#21324a",
  borderStrong: "#3a5274",
  text: "#e5ecf8",
  textMuted: "#aab8d1",
  textSoft: "#8ea0bd",
  primary: "#4f46e5",
  primaryStrong: "#4338ca",
  primarySoft: "rgba(99, 102, 241, 0.24)",
  success: "#059669",
  warning: "#f59e0b",
  danger: "#fb7185",
  workflowOverlay: "rgba(2, 6, 23, 0.72)",
  pillSecondaryBorder: "#324764",
  pillSecondaryBg: "#121f34",
  pillSecondaryHoverBg: "#1a2c47",
  pillSecondaryText: "#cbd5e1",
  segmentBg: "#121f34",
  segmentHoverBg: "#223755",
  segmentHoverText: "#e2e8f0",
  segmentActiveBg: "rgba(99, 102, 241, 0.24)",
  segmentActiveText: "#c7d2fe",
  hoverSoft: "#20324d",
  shadowSoft: "rgba(2, 6, 23, 0.45)",
  shadowStrong: "rgba(2, 6, 23, 0.6)",
  fieldBorder: "transparent",
  fieldBorderStrong: "transparent",
  /* Fallback before bootstrap; applyGlobalDesignSystem derives from bg */
  fieldBg: "color-mix(in srgb, #020617 82%, #e5ecf8 18%)",
  fieldRing: "0 0 0 3px rgba(79, 70, 229, 0.3)",
  fieldShadow: "none",
  fieldInset: "transparent",
  fieldInsetFocus: "transparent",
  placeholder: "#94a3b8",
};

const FONT_PRESETS = {
  inter: {
    id: "inter",
    label: "Inter Classic",
    title: '"Inter", "Plus Jakarta Sans", ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif',
    body: '"Inter", ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif',
    mono: '"JetBrains Mono", ui-monospace, "SFMono-Regular", Menlo, Monaco, Consolas, "Liberation Mono", "Courier New", monospace',
  },
  playfair: {
    id: "playfair",
    label: "Playfair + Jakarta",
    title: '"Playfair Display", "Source Serif 4", Georgia, serif',
    body: '"Plus Jakarta Sans", "Inter", ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif',
    mono: '"JetBrains Mono", ui-monospace, "SFMono-Regular", Menlo, Monaco, Consolas, "Liberation Mono", "Courier New", monospace',
  },
  sourceSerif: {
    id: "sourceSerif",
    label: "Source Serif Editorial",
    title: '"Source Serif 4", "Playfair Display", Georgia, serif',
    body: '"Source Serif 4", Georgia, serif',
    mono: '"IBM Plex Mono", "JetBrains Mono", ui-monospace, "SFMono-Regular", Menlo, Monaco, Consolas, "Liberation Mono", "Courier New", monospace',
  },
} as const satisfies Record<string, FontPreset>;

const COLOR_PRESETS = {
  atelier: {
    id: "atelier",
    label: "Atelier Indigo",
    light: {},
    dark: {},
  },
  aurora: {
    id: "aurora",
    label: "Aurora Cyan",
    light: {
      radialAccent: "rgba(6, 182, 212, 0.18)",
      bgAlt: "#e6fffa",
      primary: "#0891b2",
      primaryStrong: "#0e7490",
      primarySoft: "#cffafe",
      segmentActiveBg: "#cffafe",
      segmentActiveText: "#155e75",
      fieldBorderStrong: "rgba(14, 116, 144, 0.42)",
      fieldRing: "0 0 0 3px rgba(8, 145, 178, 0.22)",
    },
    dark: {
      radialAccent: "rgba(6, 182, 212, 0.2)",
      bgAlt: "#082f35",
      primary: "#0891b2",
      primaryStrong: "#0e7490",
      primarySoft: "rgba(34, 211, 238, 0.24)",
      segmentActiveBg: "rgba(34, 211, 238, 0.22)",
      segmentActiveText: "#a5f3fc",
      fieldBorderStrong: "rgba(14, 116, 144, 0.52)",
      fieldRing: "0 0 0 3px rgba(8, 145, 178, 0.32)",
    },
  },
  ember: {
    id: "ember",
    label: "Ember Rose",
    light: {
      radialAccent: "rgba(244, 63, 94, 0.16)",
      bgAlt: "#ffe4e6",
      primary: "#e11d48",
      primaryStrong: "#be123c",
      primarySoft: "#ffe4e6",
      segmentActiveBg: "#ffe4e6",
      segmentActiveText: "#9f1239",
      fieldBorderStrong: "rgba(190, 24, 93, 0.38)",
      fieldRing: "0 0 0 3px rgba(225, 29, 72, 0.18)",
    },
    dark: {
      radialAccent: "rgba(251, 113, 133, 0.2)",
      bgAlt: "#321022",
      primary: "#e11d48",
      primaryStrong: "#be123c",
      primarySoft: "rgba(251, 113, 133, 0.22)",
      segmentActiveBg: "rgba(251, 113, 133, 0.2)",
      segmentActiveText: "#fecdd3",
      fieldBorderStrong: "rgba(190, 18, 60, 0.5)",
      fieldRing: "0 0 0 3px rgba(225, 29, 72, 0.3)",
    },
  },
  /** Beige / ash + glaucous — parity with www.smartaiteam sage tokens */
  sage: {
    id: "sage",
    label: "Sage Glaucous",
    light: {
      bg: "#e6eed6",
      bgEnd: "#f1f4e8",
      radialAccent: "rgba(120, 128, 181, 0.14)",
      bgAlt: "#dde2c6",
      surface: "#f1f4e8",
      surfaceMuted: "#e2e8d4",
      surfaceOverlay: "#eef2e6",
      border: "#c5cea8",
      borderStrong: "#9aa88a",
      text: "#2f342a",
      textMuted: "#4a5240",
      textSoft: "#5c6650",
      primary: "#7880b5",
      primaryStrong: "#5c6494",
      primarySoft: "#dde2c6",
      success: "#0d8a5f",
      warning: "#b45309",
      danger: "#c41e3a",
      workflowOverlay: "rgba(47, 52, 42, 0.34)",
      pillSecondaryBorder: "#c5cea8",
      pillSecondaryBg: "#f1f4e8",
      pillSecondaryHoverBg: "#e6eed6",
      pillSecondaryText: "#2f342a",
      segmentBg: "#e2e8d4",
      segmentHoverBg: "#d5ddc6",
      segmentHoverText: "#2f342a",
      segmentActiveBg: "#dde2c6",
      segmentActiveText: "#3d4260",
      hoverSoft: "#dde8c8",
      shadowSoft: "rgba(47, 52, 42, 0.06)",
      shadowStrong: "rgba(47, 52, 42, 0.1)",
      fieldBorder: "transparent",
      fieldBorderStrong: "transparent",
      fieldRing: "0 0 0 3px rgba(120, 128, 181, 0.22)",
      fieldShadow: "none",
      fieldInset: "transparent",
      fieldInsetFocus: "transparent",
      placeholder: "#5c6650",
    },
    dark: {
      bg: "#090c02",
      bgEnd: "#0d1009",
      radialAccent: "rgba(120, 128, 181, 0.18)",
      bgAlt: "#12150e",
      surface: "#12150e",
      surfaceMuted: "#0d1009",
      surfaceOverlay: "rgba(18, 22, 14, 0.88)",
      border: "#2a3220",
      borderStrong: "#3d4a30",
      text: "#cfd6bf",
      textMuted: "#a8b096",
      textSoft: "#8a9278",
      primary: "#5c6494",
      primaryStrong: "#4a5278",
      primarySoft: "rgba(120, 128, 181, 0.24)",
      success: "#0d8a5f",
      warning: "#f59e0b",
      danger: "#fb7185",
      workflowOverlay: "rgba(0, 0, 0, 0.72)",
      pillSecondaryBorder: "#3d4a30",
      pillSecondaryBg: "#12150e",
      pillSecondaryHoverBg: "#1a1f12",
      pillSecondaryText: "#cfd6bf",
      segmentBg: "#0d1009",
      segmentHoverBg: "#1f2418",
      segmentHoverText: "#e2e8d0",
      segmentActiveBg: "rgba(120, 128, 181, 0.22)",
      segmentActiveText: "#e6ead8",
      hoverSoft: "#1f2418",
      shadowSoft: "rgba(0, 0, 0, 0.45)",
      shadowStrong: "rgba(0, 0, 0, 0.55)",
      fieldBorder: "transparent",
      fieldBorderStrong: "transparent",
      fieldRing: "0 0 0 3px rgba(92, 100, 148, 0.32)",
      fieldShadow: "none",
      fieldInset: "transparent",
      fieldInsetFocus: "transparent",
      placeholder: "#8a9278",
    },
  },
} as const satisfies Record<string, ColorPreset>;

export type FontPresetId = keyof typeof FONT_PRESETS;
export type ColorPresetId = keyof typeof COLOR_PRESETS;

export const FONT_PRESET_OPTIONS = Object.values(FONT_PRESETS).map(({ id, label }) => ({ id, label }));
export const COLOR_PRESET_OPTIONS = Object.values(COLOR_PRESETS).map(({ id, label }) => ({ id, label }));

export const DEFAULT_FONT_PRESET_ID: FontPresetId = "playfair";
/** Matches marketing default (www.smartaiteam); use atelier / ?colorPreset=atelier for indigo. */
export const DEFAULT_COLOR_PRESET_ID: ColorPresetId = "sage";

const THEME_SCALE_KEYS = Object.keys(BASE_LIGHT_THEME) as Array<keyof ThemeScale>;

function toKebabCase(input: string): string {
  return input.replace(/[A-Z]/g, (letter) => "-" + letter.toLowerCase());
}

export function isFontPresetId(value: string | null | undefined): value is FontPresetId {
  return value != null && value in FONT_PRESETS;
}

export function isColorPresetId(value: string | null | undefined): value is ColorPresetId {
  return value != null && value in COLOR_PRESETS;
}

export function resolveFontPresetId(value: string | null | undefined): FontPresetId {
  return isFontPresetId(value) ? value : DEFAULT_FONT_PRESET_ID;
}

export function resolveColorPresetId(value: string | null | undefined): ColorPresetId {
  return isColorPresetId(value) ? value : DEFAULT_COLOR_PRESET_ID;
}

function normalizeHexColor(value: string): string | null {
  const normalized = String(value || "").trim().toLowerCase();
  if (/^#[0-9a-f]{6}$/.test(normalized)) return normalized;
  const short = normalized.match(/^#([0-9a-f]{3})$/);
  if (!short) return null;
  const [a, b, c] = short[1].split("");
  return `#${a}${a}${b}${b}${c}${c}`;
}

export function normalizeThemeColorCustomPalette(
  input: Partial<ThemeColorCustomPalette> | null | undefined,
): ThemeColorCustomPalette | null {
  if (!input) return null;
  const primary = normalizeHexColor(String(input.primary || ""));
  const primaryStrong = normalizeHexColor(String(input.primaryStrong || ""));
  const primarySoft = normalizeHexColor(String(input.primarySoft || ""));
  if (!primary || !primaryStrong || !primarySoft) return null;
  return { primary, primaryStrong, primarySoft };
}

function buildThemeOverridesFromCustomColors(
  customColors: Partial<ThemeColorCustomPalette> | null | undefined,
): ThemeOverrides | undefined {
  const normalized = normalizeThemeColorCustomPalette(customColors);
  if (!normalized) return undefined;
  return {
    light: {
      primary: normalized.primary,
      primaryStrong: normalized.primaryStrong,
      primarySoft: normalized.primarySoft,
      segmentActiveBg: normalized.primarySoft,
      segmentActiveText: normalized.primaryStrong,
      radialAccent: `color-mix(in srgb, ${normalized.primary} 20%, transparent)`,
      fieldBorderStrong: `color-mix(in srgb, ${normalized.primary} 40%, transparent)`,
      fieldRing: `0 0 0 3px color-mix(in srgb, ${normalized.primary} 24%, transparent)`,
    },
    dark: {
      primary: normalized.primary,
      primaryStrong: normalized.primaryStrong,
      primarySoft: normalized.primarySoft,
      segmentActiveBg: normalized.primarySoft,
      segmentActiveText: normalized.primaryStrong,
      radialAccent: `color-mix(in srgb, ${normalized.primary} 22%, transparent)`,
      fieldBorderStrong: `color-mix(in srgb, ${normalized.primary} 56%, transparent)`,
      fieldRing: `0 0 0 3px color-mix(in srgb, ${normalized.primary} 36%, transparent)`,
    },
  };
}

export function buildDesignSystemSelectionFromThemeSettings(
  settings: PersistedThemeColorSettings,
): DesignSystemSelection {
  return {
    colorPresetId: resolveColorPresetId(settings.colorPresetId ?? undefined),
    overrides: buildThemeOverridesFromCustomColors(settings.customColors ?? null),
  };
}

function readStorage(key: string): string | null {
  try {
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

function writeStorage(key: string, value: string): void {
  try {
    window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage write failures; theme still applies for the active session.
  }
}

function applyScaleVariables(root: HTMLElement, mode: "light" | "dark", scale: ThemeScale): void {
  for (const key of THEME_SCALE_KEYS) {
    root.style.setProperty(`--mc-${mode}-${toKebabCase(key)}`, scale[key]);
  }
}

/** Field fill = page bg, ~1–2 shades darker (light) or slightly raised (dark) in the same hue family. */
function fieldBgFromPageBackground(bg: string, mode: "light" | "dark", text: string): string {
  if (mode === "light") {
    return `color-mix(in srgb, ${bg} 86%, ${text} 14%)`;
  }
  // Mix ink, not white — white wash turns dark fields milky gray.
  return `color-mix(in srgb, ${bg} 82%, ${text} 18%)`;
}

export function applyGlobalDesignSystem(selection: DesignSystemSelection = {}): AppliedDesignSystem {
  if (typeof document === "undefined") {
    return {
      fontPresetId: resolveFontPresetId(selection.fontPresetId),
      colorPresetId: resolveColorPresetId(selection.colorPresetId),
    };
  }

  const root = document.documentElement;
  const fontPresetId = resolveFontPresetId(selection.fontPresetId);
  const colorPresetId = resolveColorPresetId(selection.colorPresetId);
  const fontPreset = FONT_PRESETS[fontPresetId];
  const colorPreset = COLOR_PRESETS[colorPresetId];

  root.style.setProperty("--mc-font-title", selection.overrides?.fonts?.title ?? fontPreset.title);
  root.style.setProperty("--mc-font-body", selection.overrides?.fonts?.body ?? fontPreset.body);
  root.style.setProperty("--mc-font-mono", selection.overrides?.fonts?.mono ?? fontPreset.mono);

  const resolvedLightTheme = { ...BASE_LIGHT_THEME, ...colorPreset.light, ...selection.overrides?.light };
  const resolvedDarkTheme = { ...BASE_DARK_THEME, ...colorPreset.dark, ...selection.overrides?.dark };
  // Always track site bg so fields stay on-hue (no purple/green drift from hardcoded fills).
  resolvedLightTheme.fieldBg = fieldBgFromPageBackground(resolvedLightTheme.bg, "light", resolvedLightTheme.text);
  resolvedDarkTheme.fieldBg = fieldBgFromPageBackground(resolvedDarkTheme.bg, "dark", resolvedDarkTheme.text);

  applyScaleVariables(root, "light", resolvedLightTheme);
  applyScaleVariables(root, "dark", resolvedDarkTheme);

  root.dataset.fontPreset = fontPresetId;
  root.dataset.colorPreset = colorPresetId;

  return { fontPresetId, colorPresetId };
}

export function bootstrapGlobalDesignSystem(): AppliedDesignSystem {
  if (typeof window === "undefined") {
    return applyGlobalDesignSystem();
  }

  const urlParams = new URLSearchParams(window.location.search);
  const queryFontPreset = urlParams.get("fontPreset");
  const queryColorPreset = urlParams.get("colorPreset") || urlParams.get("scheme");
  const storedFontPreset = readStorage(FONT_PRESET_STORAGE_KEY);
  const storedColorPreset = readStorage(COLOR_PRESET_STORAGE_KEY);

  const fontPresetId = resolveFontPresetId(queryFontPreset || storedFontPreset);
  const colorPresetId = resolveColorPresetId(queryColorPreset || storedColorPreset);

  writeStorage(FONT_PRESET_STORAGE_KEY, fontPresetId);
  writeStorage(COLOR_PRESET_STORAGE_KEY, colorPresetId);

  return applyGlobalDesignSystem({ fontPresetId, colorPresetId });
}

export function setGlobalDesignSystem(selection: DesignSystemSelection, options: { persist?: boolean } = {}): AppliedDesignSystem {
  const resolvedFontPreset =
    selection.fontPresetId != null
      ? resolveFontPresetId(selection.fontPresetId)
      : typeof document !== "undefined"
        ? resolveFontPresetId(document.documentElement.dataset.fontPreset ?? null)
        : DEFAULT_FONT_PRESET_ID;

  const resolvedColorPreset =
    selection.colorPresetId != null
      ? resolveColorPresetId(selection.colorPresetId)
      : typeof document !== "undefined"
        ? resolveColorPresetId(document.documentElement.dataset.colorPreset ?? null)
        : DEFAULT_COLOR_PRESET_ID;

  const applied = applyGlobalDesignSystem({
    ...selection,
    fontPresetId: resolvedFontPreset,
    colorPresetId: resolvedColorPreset,
  });

  if (options.persist ?? true) {
    writeStorage(FONT_PRESET_STORAGE_KEY, applied.fontPresetId);
    writeStorage(COLOR_PRESET_STORAGE_KEY, applied.colorPresetId);
  }

  return applied;
}
