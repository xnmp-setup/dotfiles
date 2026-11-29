import { Action, ActionPanel, Icon, List, Toast, showHUD, showToast } from "@raycast/api";
import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { type Catalog, type Theme, catalogPath, parseCatalog, setThemeArgs, wslExecutable } from "./catalog";

const CATALOG_PATH = catalogPath(process.env, homedir());
// A full switch takes ~5 s; Chrome's controlled restart is never triggered
// here (no TTY, no --restart-chrome), so this bound is generous.
const TIMEOUT_MS = 180_000;

function loadCatalog(): Catalog | Error {
  try {
    return parseCatalog(readFileSync(CATALOG_PATH, "utf8"));
  } catch (error) {
    return error instanceof Error ? error : new Error(String(error));
  }
}

function runSetTheme(catalog: Catalog, slug: string): Promise<void> {
  return new Promise((resolve, reject) => {
    execFile(wslExecutable(process.env), setThemeArgs(catalog, slug), { windowsHide: true, timeout: TIMEOUT_MS }, (error, _stdout, stderr) => {
      if (error) {
        const detail = String(stderr).trim().split(/\r?\n/).pop() || error.message;
        reject(new Error(detail));
      } else {
        resolve();
      }
    });
  });
}

async function apply(catalog: Catalog, theme: Theme) {
  const toast = await showToast({ style: Toast.Style.Animated, title: `Switching to ${theme.title}…` });
  try {
    await runSetTheme(catalog, theme.slug);
    await showHUD(`Theme: ${theme.title}`);
  } catch (error) {
    toast.style = Toast.Style.Failure;
    toast.title = "set-theme failed";
    toast.message = error instanceof Error ? error.message : String(error);
  }
}

export default function Command() {
  const catalog = loadCatalog();
  if (catalog instanceof Error) {
    return (
      <List>
        <List.EmptyView
          icon={Icon.Warning}
          title="No theme catalogue"
          description={`${catalog.message}. Run set-theme once in WSL to create ${CATALOG_PATH}.`}
        />
      </List>
    );
  }
  return (
    <List searchBarPlaceholder="Search themes">
      {catalog.themes.map((theme) => (
        <List.Item
          key={theme.slug}
          title={theme.title}
          icon={theme.mode === "light" ? Icon.Sun : Icon.Moon}
          accessories={theme.slug === catalog.current ? [{ icon: Icon.Checkmark, tooltip: "Current theme" }] : []}
          actions={
            <ActionPanel>
              <Action title="Apply Theme" icon={Icon.Brush} onAction={() => apply(catalog, theme)} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
