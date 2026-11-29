// The theme catalogue set-theme writes for this extension
// (windows_theme_raycast_catalog in scripts/lib/windows-theme.sh). Kept free of
// Raycast imports so it can be tested with plain Node.

import { win32 } from "node:path";

export type Theme = { slug: string; title: string; mode: "light" | "dark" };
export type Catalog = { distro: string; setTheme: string; current: string; themes: Theme[] };

// Where set-theme writes the catalogue: %LOCALAPPDATA%\set-theme. Raycast does
// not pass LOCALAPPDATA to extensions, so fall back to its default location
// under the user profile.
export function catalogPath(env: Record<string, string | undefined>, home: string): string {
  const localAppData = env.LOCALAPPDATA?.trim() || win32.join(home, "AppData", "Local");
  return win32.join(localAppData, "set-theme", "raycast-themes.json");
}

// wsl.exe by absolute path: Raycast's extension environment may lack PATH.
export function wslExecutable(env: Record<string, string | undefined>): string {
  const root = env.SystemRoot?.trim() || env.windir?.trim() || "C:\\Windows";
  return win32.join(root, "System32", "wsl.exe");
}

const SLUG = /^[a-z0-9][a-z0-9-]*$/;
// WSL distro names: letters, digits, '.', '_', '-'.
const DISTRO = /^[A-Za-z0-9._-]+$/;

function isTheme(value: unknown): value is Theme {
  if (typeof value !== "object" || value === null) return false;
  const t = value as Record<string, unknown>;
  return (
    typeof t.slug === "string" &&
    SLUG.test(t.slug) &&
    typeof t.title === "string" &&
    t.title.length > 0 &&
    (t.mode === "light" || t.mode === "dark")
  );
}

// Throws with a user-facing message when the catalogue is unusable.
export function parseCatalog(text: string): Catalog {
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    throw new Error("theme catalogue is not valid JSON");
  }
  if (typeof value !== "object" || value === null) throw new Error("theme catalogue is not an object");
  const c = value as Record<string, unknown>;
  if (typeof c.distro !== "string" || !DISTRO.test(c.distro)) throw new Error("theme catalogue has no valid WSL distro");
  if (typeof c.setTheme !== "string" || !c.setTheme.startsWith("/")) throw new Error("theme catalogue has no set-theme path");
  if (!Array.isArray(c.themes)) throw new Error("theme catalogue has no theme list");
  const themes = c.themes.filter(isTheme);
  if (themes.length === 0) throw new Error("theme catalogue lists no themes");
  return {
    distro: c.distro,
    setTheme: c.setTheme,
    current: typeof c.current === "string" ? c.current : "",
    themes,
  };
}

// argv for wsl.exe. The slug is re-validated: it becomes a process argument.
export function setThemeArgs(catalog: Catalog, slug: string): string[] {
  if (!SLUG.test(slug)) throw new Error(`invalid theme: ${slug}`);
  return ["-d", catalog.distro, "--exec", "/usr/bin/bash", "-l", catalog.setTheme, slug];
}
