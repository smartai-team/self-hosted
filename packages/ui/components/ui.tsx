import { type ButtonHTMLAttributes, type KeyboardEvent as ReactKeyboardEvent, type ReactNode, useEffect, useId, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { McPortal, MC_MODAL_SCRIM_CLASS, MC_MODAL_SCROLL_SHELL_CLASS } from "../lib/mcPortal";

export {
  McModalScrim,
  McModalScrollOverlay,
  McPortal,
  MC_MODAL_SCRIM_CLASS,
  MC_MODAL_SCROLL_SHELL_CLASS,
} from "../lib/mcPortal";
import { MC_CTA_DANGER_UI_BUTTON_INNER, MC_CTA_PRIMARY_UI_BUTTON_INNER } from "../lib/mcCtaClasses";

export function cn(...xs: Array<string | undefined | null | false>) {
  return xs.filter(Boolean).join(" ");
}

/** Pill dropdowns on tenant: `--atelier-*` tracks `data-theme` + color preset (smartai-color-schemes). */
const ATELIER_PILL_SELECT_TRIGGER =
  "inline-flex w-full min-h-[2.75rem] items-center justify-between gap-2 rounded-xl border-0 text-left font-semibold outline-none transition-colors disabled:cursor-not-allowed disabled:opacity-60 [background:var(--atelier-field-bg)] text-[color:var(--atelier-text)] hover:[background:var(--atelier-surface-muted)] focus:shadow-[var(--atelier-field-ring)]";

const ATELIER_PILL_SELECT_TRIGGER_MD = "gap-2.5 px-4 py-3 text-sm";
const ATELIER_PILL_SELECT_TRIGGER_SM = "min-h-[2.75rem] gap-1.5 px-3.5 py-2 text-sm";

/** Portaled menus use `position: fixed` + inline coords — avoid `top-*` here or open-above + `bottom` stretches the panel. */
const ATELIER_PILL_SELECT_PANEL_BASE =
  "z-[90] w-full rounded-xl border p-1.5 shadow-lg border-[color:var(--atelier-border)] bg-[color:var(--atelier-surface)] shadow-[0_12px_40px_-12px_var(--atelier-shadow-strong)]";

const ATELIER_PILL_SELECT_SEARCH =
  "w-full rounded-lg border-0 px-3 py-2 text-sm outline-none [background:var(--atelier-field-bg)] text-[color:var(--atelier-text)] placeholder:text-[color:var(--atelier-placeholder)] focus:shadow-[var(--atelier-field-ring)]";

function atelierPillSelectOptionClass(selected: boolean, withNestedIndent?: boolean): string {
  return (
    "flex w-full items-center justify-between gap-2 rounded-lg px-3 py-2 text-left text-sm font-semibold transition-colors " +
    (withNestedIndent ? "pl-4 " : "") +
    (selected
      ? "bg-[color:var(--atelier-primary-soft)] text-[color:var(--atelier-primary-strong)]"
      : "text-[color:var(--atelier-text)] hover:bg-[color:var(--atelier-hover-soft)]")
  );
}

export function Spinner({ label, size = "sm" }: { label?: string; size?: "sm" | "md" }) {
  return (
    <span className="inline-flex items-center gap-2" role="status" aria-label={label || "Loading"}>
      <svg
        viewBox="0 0 24 24"
        className={cn("animate-spin text-[color:var(--atelier-primary-strong)]", size === "md" ? "h-6 w-6" : "h-4 w-4")}
        fill="none"
      >
        <circle cx="12" cy="12" r="9" stroke="currentColor" strokeWidth="2.5" opacity="0.25" />
        <path
          d="M21 12a9 9 0 0 0-9-9"
          stroke="currentColor"
          strokeWidth="2.5"
          strokeLinecap="round"
        />
      </svg>
    </span>
  );
}

export function SectionSpinner({ label, className }: { label?: string; className?: string }) {
  return (
    <div className={cn("flex min-h-[8rem] w-full items-center justify-center py-10", className)} aria-busy="true">
      <Spinner label={label || "Loading"} size="md" />
    </div>
  );
}

export function ListSkeleton({ rows = 4, label }: { rows?: number; label?: string }) {
  void rows;
  return <SectionSpinner label={label} className="min-h-[5.5rem] py-8" />;
}

export function LoadingBar({ className }: { className?: string }) {
  return (
    <div className={cn("loading-bar", className)} aria-hidden="true">
      <div className="loading-bar__inner" />
    </div>
  );
}

type UiButtonVariant = "primary" | "secondary" | "danger" | "subtle";
type UiButtonSize = "sm" | "md";

export function UiButton({
  variant = "secondary",
  size = "md",
  className,
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: UiButtonVariant;
  size?: UiButtonSize;
}) {
  const sizeClass = size === "sm" ? "px-2.5 py-1.5 text-xs" : "px-3 py-2 text-sm";
  const variantClass =
    variant === "primary"
      ? MC_CTA_PRIMARY_UI_BUTTON_INNER
      : variant === "danger"
        ? MC_CTA_DANGER_UI_BUTTON_INNER
        : variant === "subtle"
          ? "border-white/10 bg-white/5 text-white/80 hover:bg-white/10"
          : "border-slate-200 bg-white text-slate-700 hover:bg-slate-50 hover:text-slate-900";
  return (
    <button
      {...props}
      className={cn(
        "inline-flex items-center justify-center gap-2 rounded-full border font-medium shadow-sm transition-all duration-150 disabled:cursor-not-allowed disabled:opacity-60",
        sizeClass,
        variantClass,
        className,
      )}
    />
  );
}

export type PillDropdownOption = { value: string; label: string; disabled?: boolean };

export function PillDropdownSelect(input: {
  value: string;
  options: PillDropdownOption[];
  /** Optional presentation, while label stays plain text for search/accessibility. */
  renderLabel?: (option: PillDropdownOption) => ReactNode;
  onChange: (value: string) => void;
  placeholder?: string;
  disabled?: boolean;
  search?: boolean;
  searchPlaceholder?: string;
  emptyMessage?: string;
  className?: string;
  menuClassName?: string;
  /** Compact trigger for toolbars / composer chrome. */
  size?: "sm" | "md";
  /** Prefer opening above the trigger (e.g. bottom composer). `auto` flips when space below is tight. */
  placement?: "bottom" | "top" | "auto";
  id?: string;
  "aria-label"?: string;
  title?: string;
  "data-testid"?: string;
  /** When set with `onActiveDropdownKeyChange`, only one grouped dropdown stays open at a time. */
  dropdownKey?: string;
  activeDropdownKey?: string | null;
  onActiveDropdownKeyChange?: (key: string | null) => void;
  /** Keep keyboard focus in the option list opened from a modal form. */
  keyboardNavigation?: boolean;
  /** `dark` matches glassy Build / atelier-dark toolbars. */
  variant?: "light" | "dark";
}) {
  const {
    value,
    options,
    renderLabel,
    onChange,
    placeholder,
    disabled,
    search,
    searchPlaceholder,
    emptyMessage,
    className,
    menuClassName,
    size = "md",
    placement = "bottom",
    id,
    "aria-label": ariaLabel,
    title,
    "data-testid": dataTestId,
    dropdownKey,
    activeDropdownKey,
    onActiveDropdownKeyChange,
    keyboardNavigation = false,
    variant = "light",
  } = input;
  void variant;
  const [internalOpen, setInternalOpen] = useState(false);
  const isGrouped = Boolean(dropdownKey && onActiveDropdownKeyChange);
  const open = isGrouped ? activeDropdownKey === dropdownKey : internalOpen;
  const setOpen = (next: boolean) => {
    if (isGrouped) onActiveDropdownKeyChange!(next ? dropdownKey! : null);
    else setInternalOpen(next);
  };
  const [query, setQuery] = useState("");
  const [menuRect, setMenuRect] = useState<{
    left: number;
    top?: number;
    bottom?: number;
    width: number;
    maxHeight: number;
  } | null>(null);
  const rootRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const triggerRef = useRef<HTMLButtonElement | null>(null);
  const listboxId = useId();
  const triggerId = id ?? `${listboxId}-trigger`;
  const pendingFocus = useRef<"selected" | "first" | "last" | null>(null);
  const selected = options.find((opt) => opt.value === value);
  const filteredOptions = useMemo(() => {
    if (!search) return options;
    const q = query.trim().toLowerCase();
    if (!q) return options;
    return options.filter((opt) => opt.label.toLowerCase().includes(q) || opt.value.toLowerCase().includes(q));
  }, [options, query, search]);

  const enabledOptions = () => Array.from(menuRef.current?.querySelectorAll<HTMLButtonElement>('[role="option"]:not(:disabled)') ?? []);
  function focusOption(position: "selected" | "first" | "last") {
    const buttons = enabledOptions();
    const selected = buttons.find(button => button.getAttribute("aria-selected") === "true");
    (position === "last" ? buttons.at(-1) : position === "selected" ? selected ?? buttons[0] : buttons[0])?.focus();
  }

  useEffect(() => {
    if (!open || !menuRect || !pendingFocus.current) return;
    const position = pendingFocus.current;
    pendingFocus.current = null;
    focusOption(position);
  }, [open, menuRect]);

  function handleMenuKeyDown(event: ReactKeyboardEvent<HTMLDivElement>) {
    if (!keyboardNavigation) return;
    if (event.key === "Tab") {
      triggerRef.current?.focus();
      setOpen(false);
      return;
    }
    const inputFocused = event.target instanceof HTMLInputElement;
    if (event.key === "Home" || event.key === "End") {
      if (inputFocused) return;
      event.preventDefault();
      focusOption(event.key === "Home" ? "first" : "last");
    } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const buttons = enabledOptions();
      const index = buttons.findIndex(button => button === event.target);
      const next = event.key === "ArrowDown" ? index + 1 : index < 0 ? buttons.length - 1 : index - 1;
      buttons[Math.max(0, Math.min(buttons.length - 1, next))]?.focus();
    } else if (inputFocused && event.key === "Enter") {
      event.preventDefault();
      enabledOptions()[0]?.click();
    }
  }

  useEffect(() => {
    if (!open) return;
    const onMouseDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (!rootRef.current?.contains(target) && !menuRef.current?.contains(target)) setOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (rootRef.current?.closest("dialog[open]")) {
        event.preventDefault();
        rootRef.current.querySelector("button")?.focus();
      }
      setOpen(false);
    };
    document.addEventListener("mousedown", onMouseDown, true);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("mousedown", onMouseDown, true);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [open]);

  useEffect(() => {
    if (!open) setQuery("");
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const updateRect = () => {
      const rect = rootRef.current?.getBoundingClientRect();
      if (!rect) return;
      const gap = 4;
      const menuWidth = Math.max(rect.width, 180);
      const left = Math.min(rect.left, Math.max(8, window.innerWidth - menuWidth - 8));
      const spaceBelow = window.innerHeight - rect.bottom - gap;
      const spaceAbove = rect.top - gap;
      const openAbove =
        placement === "top" || (placement === "auto" && spaceBelow < 11 * 16 && spaceAbove > spaceBelow);
      const maxHeight = Math.max(10 * 16, openAbove ? spaceAbove - 16 : spaceBelow - 16);
      if (openAbove) {
        setMenuRect({
          left,
          bottom: window.innerHeight - rect.top + gap,
          width: menuWidth,
          maxHeight,
        });
      } else {
        setMenuRect({
          left,
          top: rect.bottom + gap,
          width: menuWidth,
          maxHeight,
        });
      }
    };
    updateRect();
    window.addEventListener("resize", updateRect);
    window.addEventListener("scroll", updateRect, true);
    return () => {
      window.removeEventListener("resize", updateRect);
      window.removeEventListener("scroll", updateRect, true);
    };
  }, [open, placement]);

  const panelClass = cn(ATELIER_PILL_SELECT_PANEL_BASE, "min-w-[180px]");

  const emptyClass = "px-3 py-2 text-sm text-[color:var(--atelier-text-soft)]";
  const optionList = filteredOptions.length ? filteredOptions.map(opt => (
    <button
      key={opt.value}
      type="button"
      role="option"
      tabIndex={keyboardNavigation ? -1 : undefined}
      aria-selected={value === opt.value}
      disabled={opt.disabled}
      onClick={() => {
        onChange(opt.value);
        setOpen(false);
        if (keyboardNavigation || rootRef.current?.closest("dialog[open]")) triggerRef.current?.focus();
      }}
      className={atelierPillSelectOptionClass(value === opt.value)}
    >
      {renderLabel?.(opt) ?? opt.label}
    </button>
  )) : <div className={emptyClass}>{emptyMessage || "No options found."}</div>;

  return (
    <div ref={rootRef} className={cn("relative", className)}>
      <button
        ref={triggerRef}
        type="button"
        id={keyboardNavigation ? triggerId : id}
        disabled={disabled}
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-controls={keyboardNavigation && open ? listboxId : undefined}
        aria-label={ariaLabel}
        title={title}
        data-testid={dataTestId}
        onClick={event => {
          if (keyboardNavigation && !open && !search && event.detail === 0) pendingFocus.current = "selected";
          setOpen(!open);
        }}
        onKeyDown={event => {
          if (!keyboardNavigation || (event.key !== "ArrowDown" && event.key !== "ArrowUp")) return;
          event.preventDefault();
          const position = event.key === "ArrowDown" ? "first" : "last";
          if (open) focusOption(position);
          else {
            pendingFocus.current = position;
            setOpen(true);
          }
        }}
        className={cn(
          ATELIER_PILL_SELECT_TRIGGER,
          size === "sm" ? ATELIER_PILL_SELECT_TRIGGER_SM : ATELIER_PILL_SELECT_TRIGGER_MD,
        )}
      >
        <span className="truncate">{selected ? (renderLabel?.(selected) ?? (selected.label || placeholder || "Select...")) : placeholder || "Select..."}</span>
        <span className={"text-sm text-[color:var(--atelier-text-soft)] transition-transform " + (open ? "rotate-180" : "")}>▼</span>
      </button>
      {open && menuRect && typeof document !== "undefined" ? createPortal(
        <div
          ref={menuRef}
          className={cn(panelClass, menuClassName)}
          onKeyDown={handleMenuKeyDown}
          style={{
            position: "fixed",
            left: menuRect.left,
            top: menuRect.top ?? "auto",
            bottom: menuRect.bottom ?? "auto",
            width: menuRect.width,
            maxHeight: menuRect.maxHeight,
            height: "fit-content",
            overflowY: "auto",
          }}
        >
          {search ? (
            <div className="mb-1.5 px-1">
              <input
                type="text"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder={searchPlaceholder || "Search..."}
                aria-label={keyboardNavigation ? searchPlaceholder || "Search options" : undefined}
                className={ATELIER_PILL_SELECT_SEARCH}
                autoFocus
              />
            </div>
          ) : null}
          {keyboardNavigation ? <div id={listboxId} role="listbox" aria-labelledby={triggerId}>{optionList}</div> : optionList}
        </div>,
        rootRef.current?.closest("dialog[open]") ?? document.body,
      ) : null}
    </div>
  );
}

export function UiToggleSwitch({
  checked,
  onChange,
  disabled,
  ariaLabel,
  className,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  disabled?: boolean;
  ariaLabel?: string;
  className?: string;
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={ariaLabel}
      onClick={() => {
        if (disabled) return;
        onChange(!checked);
      }}
      disabled={disabled}
      className={cn(
        "relative inline-flex h-6 w-11 shrink-0 items-center rounded-full border transition-colors duration-200",
        checked
          ? "border-[color:color-mix(in_srgb,var(--atelier-primary)_42%,transparent)] bg-[color:var(--atelier-primary)]"
          : "border-slate-300 bg-slate-200",
        "disabled:cursor-not-allowed disabled:opacity-60",
        className,
      )}
    >
      <span
        aria-hidden
        className={cn(
          "pointer-events-none inline-block h-5 w-5 rounded-full bg-white shadow ring-0 transition-transform duration-200",
          checked ? "translate-x-5" : "translate-x-0.5",
        )}
      />
    </button>
  );
}

/** On mobile (max-lg) shows a 3-dot menu; on lg+ shows children inline. Use for Card right or button rows. */
export function CardActionsMenu({ children }: { children: ReactNode }) {
  const [open, setOpen] = useState(false);
  const menuRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    function onDocClick(e: MouseEvent) {
      if (menuRef.current && !menuRef.current.contains(e.target as Node)) setOpen(false);
    }
    document.addEventListener("mousedown", onDocClick);
    return () => document.removeEventListener("mousedown", onDocClick);
  }, [open]);

  return (
    <div ref={menuRef} className="relative flex items-center">
      <div className="hidden text-xs text-slate-600 lg:inline-flex lg:items-center lg:gap-2">{children}</div>
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-lg border border-slate-200 bg-white text-slate-600 hover:bg-slate-100 lg:hidden"
        aria-label="Actions"
        aria-expanded={open}
      >
        <svg className="h-5 w-5" fill="currentColor" viewBox="0 0 24 24" aria-hidden>
          <circle cx="12" cy="6" r="1.5" />
          <circle cx="12" cy="12" r="1.5" />
          <circle cx="12" cy="18" r="1.5" />
        </svg>
      </button>
      {open ? (
        <div
          className="absolute right-0 top-full z-20 mt-1 min-w-[10rem] rounded-xl border border-slate-200 bg-white py-1 shadow-xl lg:hidden [&_button]:w-full [&_button]:justify-start [&_button]:rounded-lg [&_button]:px-3 [&_button]:py-2 [&_a]:block [&_a]:w-full [&_a]:rounded-lg [&_a]:px-3 [&_a]:py-2 [&_a]:text-left"
          role="menu"
          onClick={() => setOpen(false)}
        >
          <div className="flex flex-col gap-0.5 text-xs text-slate-600">
            {children}
          </div>
        </div>
      ) : null}
    </div>
  );
}

export function Card({
  title,
  right,
  children,
  loading,
  loadingLabel,
  className,
  hideHeader,
}: {
  title: string;
  right?: ReactNode;
  children: ReactNode;
  loading?: boolean;
  loadingLabel?: string;
  className?: string;
  hideHeader?: boolean;
}) {
  return (
    <section
      className={cn(
        "brand-card rounded-xl p-5",
        className,
      )}
    >
      {!hideHeader ? (
        <header className="mb-4 flex min-h-0 min-w-0 items-start justify-between gap-4">
          <h2 className="min-w-0 shrink-0 text-sm font-semibold [color:var(--atelier-text)]">{title}</h2>
          {right ? <div className="min-w-0 shrink-0 text-xs [color:var(--atelier-text-muted)]">{right}</div> : null}
        </header>
      ) : null}
      {loading ? (
        <div className="mb-4">
          <span className="sr-only">{loadingLabel || "Loading"}</span>
          <LoadingBar />
        </div>
      ) : null}
      {children}
    </section>
  );
}

export function Kbd({ children }: { children: ReactNode }) {
  return (
    <kbd className="rounded border border-slate-200 bg-slate-50 px-1.5 py-0.5 font-mono text-xs text-slate-600">
      {children}
    </kbd>
  );
}

export function UiConfirmDialog({
  open,
  title,
  description,
  confirmLabel = "Confirm",
  cancelLabel = "Cancel",
  onConfirm,
  onCancel,
  confirmWorking,
  tone = "danger",
}: {
  open: boolean;
  title: string;
  description?: ReactNode;
  confirmLabel?: string;
  cancelLabel?: string;
  onConfirm: () => void;
  onCancel: () => void;
  confirmWorking?: boolean;
  tone?: "danger" | "neutral";
}) {
  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") onCancel();
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [open, onCancel]);

  if (!open) return null;

  return (
    <McPortal>
      <div
        className="mc-modal-scrim z-[80] flex items-end justify-center overflow-y-auto overscroll-contain bg-black/55 sm:items-center"
        role="dialog"
        aria-modal="true"
        aria-labelledby="ui-confirm-title"
        onMouseDown={(event) => {
          if (event.target === event.currentTarget) onCancel();
        }}
      >
        <div className="flex min-h-full w-full items-end justify-center px-4 py-8 sm:items-center sm:py-10">
      <div
        className="w-full max-w-md rounded-2xl border border-[color:var(--atelier-border-strong)] bg-[color:var(--atelier-surface)] p-5 shadow-2xl"
        onMouseDown={(event) => event.stopPropagation()}
      >
        <h2 id="ui-confirm-title" className="text-base font-semibold text-[color:var(--atelier-text)]">
          {title}
        </h2>
        {description ? (
          <div className="mt-2 text-sm leading-relaxed text-[color:var(--atelier-text-muted)]">{description}</div>
        ) : null}
        <div className="mt-5 flex flex-wrap items-center justify-end gap-2">
          <UiButton type="button" variant="secondary" size="sm" onClick={onCancel} disabled={Boolean(confirmWorking)}>
            {cancelLabel}
          </UiButton>
          <UiButton
            type="button"
            variant={tone === "danger" ? "danger" : "primary"}
            size="sm"
            onClick={onConfirm}
            disabled={Boolean(confirmWorking)}
          >
            {confirmWorking ? "Working…" : confirmLabel}
          </UiButton>
        </div>
      </div>
        </div>
      </div>
    </McPortal>
  );
}
