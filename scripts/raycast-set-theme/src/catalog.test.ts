import { describe, expect, test } from "bun:test";
import { catalogPath, parseCatalog, setThemeArgs, wslExecutable } from "./catalog";

const valid = {
  distro: "Ubuntu-24.04",
  setTheme: "/home/u/set-theme.sh",
  current: "nord",
  themes: [
    { slug: "flexoki-light", title: "Flexoki Light", mode: "light" },
    { slug: "nord", title: "Nord", mode: "dark" },
  ],
};

describe("parseCatalog", () => {
  test("accepts a well-formed catalogue", () => {
    const c = parseCatalog(JSON.stringify(valid));
    expect(c.themes.map((t) => t.slug)).toEqual(["flexoki-light", "nord"]);
    expect(c.current).toBe("nord");
  });

  test("drops malformed theme entries but keeps the rest", () => {
    const c = parseCatalog(
      JSON.stringify({
        ...valid,
        themes: [
          ...valid.themes,
          { slug: "Bad Slug", title: "X", mode: "dark" },
          { slug: "$(evil)", title: "Y", mode: "dark" },
          { slug: "ok", title: "", mode: "dark" },
          { slug: "sepia", title: "Sepia", mode: "sepia" },
          null,
          "nord",
        ],
      }),
    );
    expect(c.themes.map((t) => t.slug)).toEqual(["flexoki-light", "nord"]);
  });

  test("missing current is tolerated", () => {
    const { current: _current, ...rest } = valid;
    expect(parseCatalog(JSON.stringify(rest)).current).toBe("");
  });

  test.each([
    ["not JSON", "{broken"],
    ["not an object", "[1,2]"],
    ["null", "null"],
    ["no themes", JSON.stringify({ ...valid, themes: [] })],
    ["only invalid themes", JSON.stringify({ ...valid, themes: [{ slug: "A B", title: "x", mode: "dark" }] })],
    ["distro with spaces", JSON.stringify({ ...valid, distro: "Ubuntu 24" })],
    ["distro with quotes", JSON.stringify({ ...valid, distro: '"x"' })],
    ["relative set-theme path", JSON.stringify({ ...valid, setTheme: "set-theme.sh" })],
    ["empty", ""],
  ])("rejects %s", (_name, text) => {
    expect(() => parseCatalog(text)).toThrow();
  });

  test("handles a very large catalogue", () => {
    const themes = Array.from({ length: 10_000 }, (_, i) => ({ slug: `t-${i}`, title: `T ${i}`, mode: "dark" }));
    expect(parseCatalog(JSON.stringify({ ...valid, themes })).themes).toHaveLength(10_000);
  });
});

describe("setThemeArgs", () => {
  const c = parseCatalog(JSON.stringify(valid));

  test("runs set-theme in the catalogue's distro through a login shell", () => {
    expect(setThemeArgs(c, "nord")).toEqual(["-d", "Ubuntu-24.04", "--exec", "/usr/bin/bash", "-l", "/home/u/set-theme.sh", "nord"]);
  });

  test.each(["", "Nord", "x; rm -rf /", "--restart-chrome", "-h"])("rejects slug %p", (slug) => {
    expect(() => setThemeArgs(c, slug)).toThrow();
  });
});

describe("catalogPath", () => {
  test("uses LOCALAPPDATA when set", () => {
    expect(catalogPath({ LOCALAPPDATA: "D:\\Local" }, "C:\\Users\\me")).toBe("D:\\Local\\set-theme\\raycast-themes.json");
  });

  test.each([undefined, "", "   "])("falls back to the profile when LOCALAPPDATA is %p", (value) => {
    expect(catalogPath({ LOCALAPPDATA: value }, "C:\\Users\\me")).toBe(
      "C:\\Users\\me\\AppData\\Local\\set-theme\\raycast-themes.json",
    );
  });
});

describe("wslExecutable", () => {
  test("uses SystemRoot, then windir, then C:\\Windows", () => {
    expect(wslExecutable({ SystemRoot: "D:\\Win" })).toBe("D:\\Win\\System32\\wsl.exe");
    expect(wslExecutable({ windir: "E:\\W" })).toBe("E:\\W\\System32\\wsl.exe");
    expect(wslExecutable({})).toBe("C:\\Windows\\System32\\wsl.exe");
  });
});
