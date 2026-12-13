/**
 * Flat primary / accent / danger CTAs (no gradients). Uses atelier CSS variables
 * so light, dark, and color presets stay aligned.
 */

const primaryShell =
  "rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] text-[#f8fafc] shadow-sm transition-all duration-150 hover:-translate-y-[1px] hover:bg-[color:var(--atelier-primary-strong)] hover:shadow active:translate-y-px disabled:cursor-not-allowed disabled:opacity-60";

export const MC_CTA_PRIMARY_PILL = `inline-flex items-center justify-center gap-2 px-4 py-2 text-sm font-semibold leading-none ${primaryShell}`;

export const MC_CTA_PRIMARY_PILL_CENTERED = `inline-flex items-center justify-center gap-2 px-4 py-2 text-sm font-semibold ${primaryShell}`;

export const MC_CTA_PRIMARY_PILL_SM = `inline-flex items-center gap-2 px-3 py-1.5 text-xs font-semibold ${primaryShell}`;

/** `text-xs` with slightly taller hit target than `PILL_SM`. */
export const MC_CTA_PRIMARY_PILL_DENSE = `inline-flex items-center gap-2 px-3 py-2 text-xs font-semibold ${primaryShell}`;

/** Wider horizontal padding with `text-xs` (scope forms, dense toolbars). */
export const MC_CTA_PRIMARY_PILL_WIDE_XS = `inline-flex items-center gap-2 px-4 py-2 text-xs font-semibold ${primaryShell}`;

export const MC_CTA_PRIMARY_PILL_XS = `inline-flex items-center gap-2 px-3 py-1.5 text-xs font-semibold ${primaryShell}`;

const primaryIconShell =
  "inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] text-[#f8fafc] shadow-sm transition-all duration-150 hover:-translate-y-[1px] hover:bg-[color:var(--atelier-primary-strong)] hover:shadow active:translate-y-px disabled:cursor-not-allowed disabled:opacity-60";

export const MC_CTA_PRIMARY_ICON_BTN = `${primaryIconShell} text-lg font-semibold leading-none`;

export const MC_CTA_PRIMARY_ICON_BTN_SM = `${primaryIconShell} text-sm font-semibold`;

const accentShell =
  "rounded-full border border-[color:color-mix(in_srgb,var(--atelier-success)_38%,transparent)] bg-[color:var(--atelier-success)] text-[#f8fafc] shadow-sm transition-all duration-150 hover:-translate-y-[1px] hover:bg-[color:color-mix(in_srgb,var(--atelier-success)_88%,#000000)] hover:shadow active:translate-y-px disabled:cursor-not-allowed disabled:opacity-60";

export const MC_CTA_ACCENT_PILL = `inline-flex items-center justify-center gap-2 px-4 py-2 text-sm font-semibold leading-none ${accentShell}`;

export const MC_CTA_ACCENT_PILL_CENTERED = `inline-flex items-center justify-center gap-2 px-4 py-2 text-sm font-semibold ${accentShell}`;

export const MC_CTA_ACCENT_PILL_SM = `inline-flex items-center gap-2 px-3 py-1.5 text-xs font-semibold ${accentShell}`;

/** Tail for compact capability/status pills (caller supplies `inline-flex … rounded-full border px-3 py-1.5 text-xs …`). */
export const MC_CTA_ACCENT_COMPACT_TAIL =
  "border-[color:color-mix(in_srgb,var(--atelier-success)_38%,transparent)] bg-[color:var(--atelier-success)] text-[#f8fafc] shadow-sm hover:-translate-y-[1px] hover:bg-[color:color-mix(in_srgb,var(--atelier-success)_88%,#000000)] hover:shadow active:translate-y-px";

/** Selected segment / chip; add layout classes in caller. */
export const MC_CTA_PRIMARY_SELECTED =
  "border border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] text-[#f8fafc] shadow-sm hover:-translate-y-px hover:bg-[color:var(--atelier-primary-strong)] hover:shadow active:translate-y-px";

export const MC_CTA_PRIMARY_SELECTED_EMPHASIS =
  "border border-[color:color-mix(in_srgb,var(--atelier-primary)_42%,transparent)] bg-[color:var(--atelier-primary)] text-white shadow-sm hover:bg-[color:var(--atelier-primary-strong)]";

/** Dense status chip (11px, tight padding). */
export const MC_CTA_PRIMARY_BADGE =
  "rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] px-2.5 py-1 text-xs font-semibold text-[#f8fafc] shadow-sm transition-all duration-150 hover:bg-[color:var(--atelier-primary-strong)]";

/** Informational pill (usage / model-weight hints); follows preset + light/dark via atelier tokens. */
export const MC_INFO_PRIMARY_PILL_SM =
  "inline-flex items-center gap-1.5 rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_32%,transparent)] bg-[color:color-mix(in_srgb,var(--atelier-primary)_12%,var(--atelier-surface))] px-3 py-1.5 text-xs font-semibold text-[color:var(--atelier-text)] shadow-sm transition-all duration-150 hover:-translate-y-[1px] hover:bg-[color:color-mix(in_srgb,var(--atelier-primary)_18%,var(--atelier-surface))] hover:shadow active:translate-y-px";

export const MC_CTA_ACCENT_SELECTED =
  "border border-[color:color-mix(in_srgb,var(--atelier-success)_38%,transparent)] bg-[color:var(--atelier-success)] text-[#f8fafc] shadow-sm hover:-translate-y-px hover:bg-[color:color-mix(in_srgb,var(--atelier-success)_88%,#000000)] hover:shadow active:translate-y-px";

const dangerShell =
  "rounded-full border border-[color:color-mix(in_srgb,var(--atelier-danger)_42%,transparent)] bg-[color:var(--atelier-danger)] text-[#f8fafc] shadow-sm transition-all duration-150 hover:-translate-y-[1px] hover:bg-[color:color-mix(in_srgb,var(--atelier-danger)_88%,#000000)] active:translate-y-px disabled:cursor-not-allowed disabled:opacity-60";

export const MC_CTA_DANGER_PILL = `inline-flex items-center gap-2 px-4 py-2 text-sm font-semibold ${dangerShell}`;

/** Chat bubbles and compact fills */
export const MC_CTA_PRIMARY_FILL =
  "border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] text-[#f8fafc]";

export const MC_CTA_SIDEBAR_INDIGO_ACTIVE =
  "rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] text-[#f8fafc] shadow-sm";

export const MC_CTA_SIDEBAR_INDIGO_INACTIVE =
  "rounded-full border border-transparent text-[color:var(--atelier-text-muted)] hover:border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] hover:bg-[color:var(--atelier-primary)] hover:text-[#f8fafc] hover:shadow-sm";

/** Sidebar channel list: flat dark chip (replaces slate-950 → slate-900 gradient). */
export const MC_CTA_SIDEBAR_CHANNEL_ACTIVE =
  "rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_25%,transparent)] bg-[color:color-mix(in_srgb,var(--atelier-primary)_22%,var(--atelier-surface))] text-[#f8fafc] shadow-sm";

export const MC_CTA_SIDEBAR_CHANNEL_INACTIVE =
  "rounded-full border border-transparent text-[color:var(--atelier-text-muted)] hover:border-[color:color-mix(in_srgb,var(--atelier-primary)_25%,transparent)] hover:bg-[color:color-mix(in_srgb,var(--atelier-primary)_22%,var(--atelier-surface))] hover:text-[#f8fafc] hover:shadow-sm";

/** Collapsed sidebar “New Task” */
export const MC_CTA_PRIMARY_NAV_BLOCK_BASE =
  "flex items-center justify-center rounded-full border border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] py-2.5 text-sm font-semibold text-[#f8fafc] shadow-sm transition-all duration-200 ease-linear hover:scale-[1.01] hover:bg-[color:var(--atelier-primary-strong)]";

/** Mobile header task shortcut */
export const MC_CTA_PRIMARY_MOBILE_HEADER =
  "relative inline-flex h-10 shrink-0 items-center justify-center overflow-hidden rounded-lg border border-[color:color-mix(in_srgb,var(--atelier-primary)_38%,transparent)] bg-[color:var(--atelier-primary)] px-3 text-[0px] leading-none text-[#f8fafc] shadow-sm transition-colors hover:bg-[color:var(--atelier-primary-strong)]";

/** `UiButton` primary variant (combined with shared shell + size classes). */
export const MC_CTA_PRIMARY_UI_BUTTON_INNER =
  "border-[color:color-mix(in_srgb,var(--atelier-primary)_30%,transparent)] bg-[color:var(--atelier-primary)] text-[#f8fafc] hover:-translate-y-[1px] hover:bg-[color:var(--atelier-primary-strong)] hover:shadow active:translate-y-px";

/** `UiButton` danger variant — solid rose fill so label stays readable in light and dark. */
export const MC_CTA_DANGER_UI_BUTTON_INNER =
  "border-[color:color-mix(in_srgb,var(--atelier-danger)_42%,transparent)] bg-[color:var(--atelier-danger)] text-[#f8fafc] hover:-translate-y-[1px] hover:bg-[color:color-mix(in_srgb,var(--atelier-danger)_88%,#000000)] hover:shadow active:translate-y-px";
