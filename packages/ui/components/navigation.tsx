export function DashboardNavIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className="h-[18px] w-[18px] shrink-0 fill-none stroke-current" strokeWidth="2">
      <rect x="3" y="3" width="7" height="7" rx="1.5" />
      <rect x="14" y="3" width="7" height="7" rx="1.5" />
      <rect x="3" y="14" width="7" height="7" rx="1.5" />
      <rect x="14" y="14" width="7" height="7" rx="1.5" />
    </svg>
  );
}
export function ChatNavIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className="h-[18px] w-[18px] shrink-0 fill-none stroke-current" strokeWidth="2">
      <path d="M4 6h16v10H8l-4 4V6z" />
    </svg>
  );
}
export function AgentsNavIcon() {
  return (
    <svg
      viewBox="0 0 24 24"
      aria-hidden="true"
      className="h-[18px] w-[18px] shrink-0 fill-none stroke-current"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <path d="M12 8V4H8" />
      <rect x="4" y="8" width="16" height="12" rx="2" />
      <path d="M2 14h2M20 14h2M9 13v2M15 13v2" />
    </svg>
  );
}
export function BuildNavIcon() {
  return (
    <svg
      viewBox="0 0 24 24"
      aria-hidden="true"
      className="h-[18px] w-[18px] shrink-0 fill-none stroke-current"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <path d="M11.4 10 4 17.4a2.1 2.1 0 0 0 0 3 2.1 2.1 0 0 0 3 0L14.4 13" />
      <path d="m18.1 15.3 2.6-2.6a1 1 0 0 0 0-1.4l-7.6-7.6a1 1 0 0 0-1.4 0l-2.6 2.6a1 1 0 0 0 0 1.4l7.6 7.6a1 1 0 0 0 1.4 0z" />
    </svg>
  );
}
export function FactoryNavIcon() {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" width="20" height="20" aria-hidden="true">
    <path d="M3 21V11l6-3v4l6-4v4l6-3v12H3zm4-4h1m4 0h1m4 0h1" />
  </svg>;
}
export function ImagineNavIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className="h-[18px] w-[18px] shrink-0 fill-none stroke-current" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M14.5 4h-5L7.5 7H4a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3.5z" />
      <circle cx="12" cy="13.5" r="3.5" />
    </svg>
  );
}
export function WorkflowsNavIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className="h-[18px] w-[18px] shrink-0 fill-none stroke-current" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="12" cy="12" r="9" />
      <path d="M12 7v5l3 2" />
    </svg>
  );
}
export function ArtifactsNavIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className="h-[18px] w-[18px] shrink-0 fill-none stroke-current" strokeWidth="2">
      <path d="M4 5h16v14H4z" />
      <path d="M8 9h8M8 13h5" />
      <path d="M8 3h8v2H8z" />
    </svg>
  );
}
export function SkillsNavIcon() {
  return (
    <svg
      viewBox="0 0 24 24"
      aria-hidden="true"
      className="h-[18px] w-[18px] shrink-0 fill-none stroke-current"
      strokeWidth="3.5"
      strokeLinecap="round"
    >
      <path d="M15 4.5 9 19.5" />
    </svg>
  );
}
export function sidebar(desktopSidebarExpanded:boolean,isDarkTheme:boolean,sidebarNavBounceKey:string) {
  const desktopNavClassName = (isActive: boolean, bounceKey: string) =>
    "flex overflow-hidden rounded-xl text-sm font-medium transition-all duration-200 ease-linear " +
    (desktopSidebarExpanded
      ? "mx-0 w-full items-center justify-start px-4 py-3"
      : "mx-2 w-12 items-center justify-start px-[15px] py-3") +
    " " +
    (isDarkTheme
      ? isActive
        ? "bg-white/10 text-white shadow-[0_14px_34px_rgba(0,0,0,0.4)] font-semibold"
        : "text-white/70 hover:bg-white/10 hover:text-white hover:shadow-[0_14px_34px_rgba(0,0,0,0.4)] hover:font-semibold"
      : isActive
        ? "bg-white text-indigo-600 shadow-[0_14px_34px_rgba(15,23,42,0.18)] font-semibold"
        : "text-slate-600 hover:bg-white hover:text-indigo-600 hover:shadow-[0_14px_34px_rgba(15,23,42,0.18)] hover:font-semibold") +
    (sidebarNavBounceKey === bounceKey ? " animate-[sidebar-nav-tap_220ms_cubic-bezier(0.22,1,0.36,1)_1]" : "");
  return desktopNavClassName;
}
