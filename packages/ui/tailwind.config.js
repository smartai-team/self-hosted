/** @type {import('tailwindcss').Config} */
export default {
  // Match App.tsx `document.documentElement.dataset.theme` — not OS `prefers-color-scheme`.
  darkMode: ["selector", '[data-theme="dark"] &'],
  content: ["./index.html", "./src/**/*.{ts,tsx}"],
  theme: {
    extend: {
      fontFamily: {
        sans: ["var(--mc-font-body)"],
        serif: ["var(--mc-font-title)"],
        mono: ["var(--mc-font-mono)"],
      },
      /** Slightly larger than Tailwind defaults so helper/subtext stays readable (pairs with html font-size in globals). */
      fontSize: {
        xs: ["0.8125rem", { lineHeight: "1.25rem" }],
        sm: ["0.9375rem", { lineHeight: "1.375rem" }],
      },
    },
  },
  plugins: [],
};
