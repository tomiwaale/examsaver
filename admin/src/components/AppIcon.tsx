import type { SVGProps } from "react";

/** The ExamSaver app icon — rounded mint square with document glyph + spark. */
export function AppIcon({ className, style, size = 36 }: SVGProps<SVGSVGElement> & { size?: number }) {
  return (
    <svg
      className={className}
      style={style}
      width={size}
      height={size}
      viewBox="0 0 100 100"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
    >
      <rect x="0" y="0" width="100" height="100" rx="24" fill="#1fd6b0" />
      <rect x="26" y="46" width="34" height="8" rx="4" fill="#1c1857" />
      <rect x="26" y="59" width="44" height="8" rx="4" fill="#1c1857" />
      <rect x="26" y="72" width="28" height="8" rx="4" fill="#1c1857" />
      <path d="M63 14 H87 L63 38 Z" fill="#0f9f82" />
    </svg>
  );
}
