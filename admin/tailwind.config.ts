import type { Config } from "tailwindcss";

const config: Config = {
  content: [
    "./src/pages/**/*.{js,ts,jsx,tsx,mdx}",
    "./src/components/**/*.{js,ts,jsx,tsx,mdx}",
    "./src/app/**/*.{js,ts,jsx,tsx,mdx}",
  ],
  theme: {
    extend: {
      colors: {
        primary: {
          DEFAULT: "#2D3186",
          50: "#eeeeff",
          100: "#d8d9ff",
          200: "#b5b7ff",
          300: "#8385f7",
          400: "#5c5eef",
          500: "#2D3186",
          600: "#252878",
          700: "#1c1f60",
          800: "#141648",
          900: "#0c0d30",
        },
        accent: {
          DEFAULT: "#00E5CC",
          dark: "#00b8a3",
        },
        surface: "#F0F4F8",
        danger: "#EF4444",
        warning: "#F59E0B",
        success: "#10B981",
      },
      fontFamily: {
        sans: ["Inter", "system-ui", "sans-serif"],
      },
    },
  },
  plugins: [],
};

export default config;
