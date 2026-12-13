import { useState } from "react";

type Day = { day: string; tokens: number };
const dayMs = 86400000;
const compact = new Intl.NumberFormat(undefined, { notation: "compact", maximumFractionDigits: 1 });
const label = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", timeZone: "UTC" });

export function DailyTokens({ series, days = 7, end = Date.now() }: { series?: Day[]; days?: number; end?: number }) {
  const [selected, select] = useState<string>();
  if (!series || !Number.isFinite(end) || !Number.isInteger(days) || days < 1 || days > 180) return null;
  const byDay = new Map(series.filter(d => Number.isSafeInteger(d.tokens) && d.tokens >= 0).map(d => [d.day, d.tokens]));
  const points = Array.from({ length: days }, (_, i) => {
    const date = new Date(end - (days - i - 1) * dayMs);
    const key = date.toISOString().slice(0, 10);
    return { key, date, value: byDay.get(key) };
  });
  const peak = Math.max(...points.map(p => p.value ?? 0));

  const focus = points.find(p => p.key === selected);
  const total = points.reduce((n, p) => n + (p.value ?? 0), 0);
  return <section aria-label="Tokens per day" className="min-w-0 shrink-0">
    <details open className="group/tokens">
    <summary className="flex cursor-pointer list-none items-center gap-2 py-3 text-base font-semibold sm:gap-3 [&::-webkit-details-marker]:hidden">
      <svg aria-hidden="true" width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" className="shrink-0">
        <path d="M4 19v-6m5 6V5m5 14V9m5 10V3"/>
      </svg>
      <span className="mr-auto">Tokens per day</span>
      <span className="text-right text-xs font-normal tabular-nums sm:text-sm text-[color:var(--atelier-text-muted)]" aria-live="polite">
        {focus ? label.format(focus.date) + " · " + (focus.value?.toLocaleString() ?? "No report") : byDay.size ? compact.format(total) + " reported" : "No reports"}
      </span>
      <svg aria-hidden="true" width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="shrink-0 group-open/tokens:rotate-180">
        <path d="m6 9 6 6 6-6"/>
      </svg>
    </summary>
    <div className="mt-3 flex items-end" style={{height:72}} onMouseLeave={() => select(undefined)}>
      {points.map((p, index) => <button type="button" key={p.key}
        tabIndex={index === 0 ? 0 : -1}
        onKeyDown={event => {
          const step = event.key === "ArrowRight" ? 1 : event.key === "ArrowLeft" ? -1 : 0;
          if (!step) return;
          event.preventDefault();
          const target = step > 0 ? event.currentTarget.nextElementSibling : event.currentTarget.previousElementSibling;
          if (target instanceof HTMLButtonElement) target.focus();
        }}
        aria-label={p.key + " UTC, " + (p.value !== undefined ? p.value.toLocaleString() + " tokens" : "no report")}
        className="flex h-full min-w-0 flex-1 items-end justify-center focus-visible:outline-offset-2"
        onMouseEnter={() => select(p.key)} onFocus={() => select(p.key)} onBlur={() => select(undefined)} onClick={() => select(p.key)}>
        <span style={{width:"78%",maxWidth:40,borderRadius:4,height:p.value ? Math.max(4,100*p.value/peak)+"%" : 2,
          backgroundColor:p.value ? "var(--atelier-primary)" : "var(--atelier-border)",opacity:!focus || focus===p ? 1 : 0.55}} />
      </button>)}
    </div>
    <div className="mt-2 flex justify-between text-xs text-[color:var(--atelier-text-muted)]">
      <span>{label.format(points[0].date)}</span><span>UTC</span><span>{label.format(points[days-1].date)}</span>
    </div>
    </details>
  </section>;
}
