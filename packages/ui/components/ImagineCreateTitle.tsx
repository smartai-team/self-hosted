type ImagineCreationMode = "image" | "video" | "faceless";
import { useEffect, useState } from "react";

export const IMAGINE_CREATE_PHRASES = [
  "a commercial",
  "a character sheet",
  "a product sheet",
  "a scene wireframe",
  "a scene map",
  "an infographic",
  "a mobile app mockup",
] as const;

export function ImagineCreateTitle({ active, compact = false, mode = "image" }: { active: boolean; compact?: boolean; mode?: ImagineCreationMode }) {
  const phrases = mode === "faceless" ? ["a story worth sharing", "a narrated explainer", "a documentary short"] : mode === "video" ? ["a cinematic moment", "a product story", "a video"] : ["an image", "a character sheet", "a product sheet", "an infographic"];
  const [phraseIndex, setPhraseIndex] = useState(0);
  const [visibleChars, setVisibleChars] = useState(0);
  const [isDeleting, setIsDeleting] = useState(false);
  const [reduceMotion, setReduceMotion] = useState(false);
  const current = phrases[phraseIndex % phrases.length] || "";
  const phraseCount = phrases.length;
  useEffect(() => { setPhraseIndex(0); setVisibleChars(0); setIsDeleting(false); }, [mode]);

  useEffect(() => {
    const mq = window.matchMedia("(prefers-reduced-motion: reduce)");
    const sync = () => setReduceMotion(mq.matches);
    sync();
    mq.addEventListener("change", sync);
    return () => mq.removeEventListener("change", sync);
  }, []);

  useEffect(() => {
    if (!active || !reduceMotion || !current) return;
    setVisibleChars(current.length);
    const timer = window.setTimeout(() => {
      setPhraseIndex((value) => (value + 1) % phraseCount);
    }, 2200);
    return () => clearTimeout(timer);
  }, [active, current, phraseCount, reduceMotion]);

  useEffect(() => {
    if (!active || reduceMotion || !current) return;
    const atEnd = visibleChars >= current.length;
    const atStart = visibleChars <= 0;
    const delay = atEnd ? 1400 : isDeleting ? 36 : 78;
    const timer = window.setTimeout(() => {
      if (!isDeleting && !atEnd) {
        setVisibleChars((value) => value + 1);
        return;
      }
      if (!isDeleting && atEnd) {
        setIsDeleting(true);
        return;
      }
      if (isDeleting && !atStart) {
        setVisibleChars((value) => Math.max(0, value - 1));
        return;
      }
      setIsDeleting(false);
      setPhraseIndex((value) => (value + 1) % phraseCount);
    }, delay);
    return () => clearTimeout(timer);
  }, [active, current, isDeleting, phraseCount, reduceMotion, visibleChars]);

  return (
    <h2
      className={
        compact
          ? "mb-3 min-h-[2rem] text-center text-2xl font-semibold tracking-tight text-[color:var(--atelier-text)]"
          : "mb-6 min-h-[2.6rem] text-center text-3xl font-semibold tracking-tight text-[color:var(--atelier-text)] sm:min-h-[2.8rem] sm:text-[2.15rem]"
      }
    >
      <span>Let's create </span>
      <span aria-live="polite">{current.slice(0, visibleChars)}</span>
      {reduceMotion ? null : (
        <span
          className="ml-0.5 inline-block h-[1.05em] w-[2px] animate-pulse rounded-full align-[-0.12em] [background-color:var(--atelier-primary)]"
          aria-hidden
        />
      )}
    </h2>
  );
}
