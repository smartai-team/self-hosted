export function TasksIcon({ size = 18 }: { size?: number } = {}) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      aria-hidden="true"
      className="shrink-0 fill-none stroke-current"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <rect x="3.5" y="3.5" width="5" height="5" rx="1" />
      <path d="M11.5 6h8.5" />
      <rect x="3.5" y="9.5" width="5" height="5" rx="1" />
      <path d="M11.5 12h8.5" />
      <rect x="3.5" y="15.5" width="5" height="5" rx="1" />
      <path d="M11.5 18h8.5" />
    </svg>
  );
}
