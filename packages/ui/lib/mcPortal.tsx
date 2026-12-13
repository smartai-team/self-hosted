import { type ReactNode, useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { cn } from "../components/ui";

/** Full-viewport scrim (background + optional blur). Use inside McPortal. */
export const MC_MODAL_SCRIM_CLASS =
  "mc-modal-scrim fixed inset-0 m-0 box-border overscroll-contain [padding:0]";

/** Scrollable overlay shell: scrim fills viewport; inner wrapper handles padding/centering. */
export const MC_MODAL_SCROLL_SHELL_CLASS =
  "mc-modal-scrim fixed inset-0 z-50 m-0 flex flex-col overflow-y-auto overscroll-contain box-border [padding:0]";

export function McPortal({ children }: { children: ReactNode }) {
  const [mounted, setMounted] = useState(false);
  useEffect(() => {
    setMounted(true);
  }, []);
  if (!mounted || typeof document === "undefined") return null;
  return createPortal(children, document.body);
}

type McModalScrimProps = {
  children: ReactNode;
  className?: string;
  style?: React.CSSProperties;
  onMouseDown?: React.MouseEventHandler<HTMLDivElement>;
  role?: string;
  "aria-modal"?: boolean | "true" | "false";
  "aria-labelledby"?: string;
};

/** Backdrop only — no padding; children handle layout. */
export function McModalScrim({ children, className, style, onMouseDown, role, ...aria }: McModalScrimProps) {
  return (
    <McPortal>
      <div
        className={cn(MC_MODAL_SCRIM_CLASS, className)}
        style={style}
        onMouseDown={onMouseDown}
        role={role}
        {...aria}
      >
        {children}
      </div>
    </McPortal>
  );
}

/** Portaled scrollable modal shell: full-viewport scrim + padded center column. */
export function McModalScrollOverlay({ children, className, style, onMouseDown, role, ...aria }: McModalScrimProps) {
  return (
    <McModalScrim
      className={cn("z-50 overflow-y-auto overscroll-contain bg-black/70", className)}
      style={style}
      onMouseDown={onMouseDown}
      role={role}
      {...aria}
    >
      <div className="flex min-h-full w-full flex-col px-4 py-6 sm:py-10">{children}</div>
    </McModalScrim>
  );
}
