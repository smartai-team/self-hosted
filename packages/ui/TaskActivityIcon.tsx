export function TaskActivityIcon({ status }: { status?: string }) {
  const [tone, path] = status === "done" ? ["success", "M3 12l5 5L19 6 M13 16l2 2 7-8"]
    : status === "review" || status === "needs_approval" ? ["warning", "M2 12Q12 -3 22 12Q12 27 2 12Z M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0"]
    : status === "blocked" || status === "cancelled" ? ["danger", "M8 3h8l5 5v8l-5 5H8l-5-5V8Z M8 12h8"]
    : status === "in_progress" || status === "doing" ? ["success", "M2 12h5l3-9 4 18 3-9h5"]
    : ["primary", "M8 6h13M8 12h10M8 18h7M3 6h.1M3 12h.1M3 18h.1"];
  const accent = "var(--atelier-" + tone + ")";
  return <span aria-hidden="true" className="grid h-9 w-9 shrink-0 place-items-center rounded-xl" style={{
    color: "color-mix(in srgb, " + accent + " 70%, var(--atelier-text))",
    background: "linear-gradient(145deg, color-mix(in srgb, " + accent + " 20%, var(--atelier-surface)), color-mix(in srgb, " + accent + " 7%, var(--atelier-surface)))",
  }}>
    <svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d={path}/>
    </svg>
  </span>;
}
