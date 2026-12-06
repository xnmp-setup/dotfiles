// Pi footer in the style of the Claude Code status line (~/.claude/statusline.sh):
//
//    chezmoi  ⎇ main • opus-5-5 · medium [   20% of 1.0M   ]  80/120 today · …
//
// cwd, git branch, the model without provider or "claude-" prefix plus the
// thinking level, a context bar that turns red as it nears auto-compaction,
// and the quota pace segment of the model's subscription. It replaces Pi's
// built-in footer, dropping its token/cache/cost line; extension statuses
// (ctx.ui.setStatus) keep their own line below.
//
// The quota segment is rendered by ~/.claude/scripts/quota_pace.py (chezmoi)
// from a usage cache this repo does not write: the Quickshell status bar's
// ai-usage-stream (also fed by the Claude status line) keeps the Claude quota
// in statusbar-ai-usage/claude.json. Only Anthropic models have a source so
// far. Without python3, quota_pace.py or a fresh cache the segment is simply
// left out, so the footer works the same on every platform.

import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { truncateToWidth, visibleWidth } from "@earendil-works/pi-tui";

const HOME = homedir();
const QUOTA_PACE = join(HOME, ".claude", "scripts", "quota_pace.py");
const QUOTA_REFRESH_MS = 30_000;
const QUOTA_TIMEOUT_MS = 3_000;
// Pi compacts once fewer than compaction.reserveTokens are free (settings.md).
const DEFAULT_RESERVE_TOKENS = 16_384;
const BAR_WIDTH = 20;

type Theme = "light" | "dark";
type Rgb = [number, number, number];

// Same palette as ~/.claude/statusline.sh. Backgrounds are SGR specs after "48;".
const PALETTES = {
	dark: {
		cwd: ["5;236", "110"],
		branch: "155",
		bgEmpty: "5;238",
		emptyTextScale: 1.0,
		models: { opus: "208", sonnet: "216", haiku: "223", fable: "204", deepseek: "81", other: "80" },
	},
	light: {
		cwd: ["2;228;228;228", "24"],
		branch: "28",
		bgEmpty: "2;228;228;228",
		emptyTextScale: 0.6,
		models: { opus: "166", sonnet: "172", haiku: "130", fable: "161", deepseek: "31", other: "30" },
	},
} as const;

const GRADIENT: [number, Rgb][] = [
	[0.0, [135, 215, 135]],
	[0.5, [255, 215, 95]],
	[1.0, [255, 95, 95]],
];

function desktopTheme(): Theme {
	const override = process.env.CLAUDE_STATUSLINE_THEME;
	if (override === "light" || override === "dark") return override;
	const root = process.env.XDG_STATE_HOME?.trim() || join(HOME, ".local", "state");
	try {
		const mode = JSON.parse(readFileSync(join(root, "desktop-theme", "current.json"), "utf8"))?.mode;
		return mode === "light" ? "light" : "dark";
	} catch {
		return "dark";
	}
}

function readJson(path: string): any {
	try {
		return JSON.parse(readFileSync(path, "utf8"));
	} catch {
		return undefined;
	}
}

function reserveTokens(): number {
	const value = readJson(join(HOME, ".pi", "agent", "settings.json"))?.compaction?.reserveTokens;
	return Number.isSafeInteger(value) && value >= 0 ? value : DEFAULT_RESERVE_TOKENS;
}

function barColor(proportion: number, cutoff: number): Rgb {
	const t = Math.max(0, Math.min(1, cutoff ? proportion / cutoff : proportion));
	for (let i = 0; i < GRADIENT.length - 1; i++) {
		const [t0, c0] = GRADIENT[i];
		const [t1, c1] = GRADIENT[i + 1];
		if (t <= t1) {
			const s = t1 === t0 ? 0 : (t - t0) / (t1 - t0);
			return c0.map((a, j) => Math.round(a + (c1[j] - a) * s)) as Rgb;
		}
	}
	return GRADIENT[GRADIENT.length - 1][1];
}

function formatTokens(n: number): string {
	return n >= 1e6 ? `${(n / 1e6).toFixed(1)}M` : `${Math.round(n / 1e3)}k`;
}

function family(id: string): keyof (typeof PALETTES)["dark"]["models"] {
	const lo = id.toLowerCase();
	for (const name of ["opus", "sonnet", "haiku", "fable", "deepseek"] as const) {
		if (lo.includes(name)) return name;
	}
	return "other";
}

/** "claude-opus-5-5" -> "opus-5-5"; other ids are shown as they are. */
function modelLabel(id: string): string {
	return id.replace(/^claude-/i, "");
}

function contextBar(ctx: ExtensionContext, theme: Theme): string {
	const usage = ctx.getContextUsage();
	const window = usage?.contextWindow ?? ctx.model?.contextWindow ?? 0;
	if (!window) return "";
	const palette = PALETTES[theme];
	const known = usage?.tokens != null;
	const proportion = known ? Math.max(0, Math.min(1, usage!.tokens! / window)) : 0;
	const reserve = reserveTokens();
	const cutoff = window > reserve ? (window - reserve) / window : 0.8;
	const pct = known ? `${Math.round(proportion * 100)}%` : "?";
	const text = centre(`${pct} of ${formatTokens(window)}`, BAR_WIDTH);
	const split = Math.round(proportion * BAR_WIDTH);
	let [r, g, b] = barColor(proportion, cutoff);
	let out = "";
	if (split > 0) out += `\x1b[48;2;${r};${g};${b};38;5;0m${text.slice(0, split)}`;
	if (split < BAR_WIDTH) {
		[r, g, b] = [r, g, b].map((c) => Math.round(c * palette.emptyTextScale)) as Rgb;
		out += `\x1b[48;${palette.bgEmpty};38;2;${r};${g};${b}m${text.slice(split)}`;
	}
	return `${out}\x1b[0m`;
}

function centre(text: string, width: number): string {
	if (text.length >= width) return text.slice(0, width);
	const left = Math.floor((width - text.length) / 2);
	return " ".repeat(left) + text + " ".repeat(width - text.length - left);
}

// --- quota pace ----------------------------------------------------------

function claudeCachePath(): string {
	const runtime = process.env.XDG_RUNTIME_DIR?.trim();
	if (runtime) return join(runtime, "statusbar-ai-usage", "claude.json");
	const cache = process.env.XDG_CACHE_HOME?.trim() || join(HOME, ".cache");
	return join(cache, "statusbar-ai-usage", "claude.json");
}

function quotaWindow(percent: unknown, resetsAt: unknown, now: number) {
	if (typeof percent !== "number" || !Number.isFinite(percent)) return undefined;
	if (typeof resetsAt !== "number" || resetsAt <= now) return undefined; // expired
	return { used_percentage: percent, resets_at: resetsAt };
}

/** quota_pace.py payload for a Claude model, from the status-bar usage cache. */
function claudePaceInput(modelId: string): object | undefined {
	const usage = readJson(claudeCachePath())?.usage;
	if (!usage) return undefined;
	const now = Date.now() / 1000;
	const fable = family(modelId) === "fable";
	const week = fable
		? quotaWindow(usage.fablePercent, usage.fableResetsAt, now)
		: quotaWindow(usage.percent, usage.resetsAt, now);
	if (!week) return undefined;
	const limits: Record<string, object> = { seven_day: week };
	const five = quotaWindow(usage.secondaryPercent, usage.secondaryResetsAt, now);
	if (five) limits.five_hour = five;
	// No session_id: this reading is the cache's, not one this session observed.
	return { rate_limits: limits };
}

function quotaPace(input: object, provider: string, theme: Theme): Promise<string> {
	return new Promise((resolve) => {
		try {
			const child = execFile(
				"python3",
				[QUOTA_PACE, "--provider", provider, "--theme", theme],
				{ timeout: QUOTA_TIMEOUT_MS },
				(error, stdout) => resolve(error ? "" : stdout.trim()),
			);
			child.on("error", () => resolve(""));
			child.stdin?.on("error", () => {});
			child.stdin?.end(JSON.stringify(input));
		} catch {
			resolve("");
		}
	});
}

// --- footer ----------------------------------------------------------------

export default function (pi: ExtensionAPI) {
	let quota = "";
	let requestRender: (() => void) | undefined;
	let timer: ReturnType<typeof setInterval> | undefined;
	let refreshing = false;

	async function refreshQuota(ctx: ExtensionContext) {
		if (refreshing) return;
		refreshing = true;
		try {
			// A ctx from a replaced session throws; the next session_start re-arms.
			const model = ctx.model;
			const input = model?.provider === "anthropic" ? claudePaceInput(model.id) : undefined;
			const next = input ? await quotaPace(input, "claude", desktopTheme()) : "";
			if (next !== quota) {
				quota = next;
				requestRender?.();
			}
		} catch {
			// stale ctx or unreadable cache: keep the last segment
		} finally {
			refreshing = false;
		}
	}

	function install(ctx: ExtensionContext) {
		if (!ctx.hasUI) return;
		ctx.ui.setFooter((tui, _theme, footerData) => {
			requestRender = () => tui.requestRender();
			const unsubscribe = footerData.onBranchChange(() => tui.requestRender());
			return {
				dispose() {
					unsubscribe();
					requestRender = undefined;
				},
				invalidate() {},
				render(width: number): string[] {
					try {
						return renderFooter(width);
					} catch {
						return []; // ctx of a replaced session; the new one installs its own footer
					}
				},
			};

			function renderFooter(width: number): string[] {
					const theme = desktopTheme();
					const palette = PALETTES[theme];
					const parts: string[] = [];
					const [cwdBg, cwdFg] = palette.cwd;
					parts.push(`\x1b[48;${cwdBg}m\x1b[38;5;${cwdFg}m ${basename(ctx.cwd) || ctx.cwd} \x1b[0m`);
					const branch = footerData.getGitBranch();
					if (branch) parts.push(` \x1b[38;5;${palette.branch}m⎇ ${branch}\x1b[0m`);
					const model = ctx.model;
					if (model) {
						const color = palette.models[family(model.id)];
						let label = modelLabel(model.id);
						if (model.reasoning) label += ` · ${pi.getThinkingLevel()}`;
						parts.push(` • \x1b[38;5;${color}m${label}\x1b[0m`);
					}
					const bar = contextBar(ctx, theme);
					if (bar) parts.push(` ${bar}`);
					if (quota) parts.push(`  ${quota}`);
					const lines = [truncateToWidth(parts.join(""), width, "…")];
					const statuses = [...footerData.getExtensionStatuses().entries()]
						.sort(([a], [b]) => a.localeCompare(b))
						.map(([, text]) => text.replace(/[\r\n\t]+/g, " ").trim())
						.filter(Boolean)
						.join(" ");
					if (statuses && visibleWidth(statuses) > 0) lines.push(truncateToWidth(statuses, width, "…"));
					return lines;
			}
		});
	}

	pi.on("session_start", async (_event, ctx) => {
		install(ctx);
		if (timer) clearInterval(timer);
		timer = setInterval(() => void refreshQuota(ctx), QUOTA_REFRESH_MS);
		timer.unref?.();
		void refreshQuota(ctx);
	});
	pi.on("model_select", async (_event, ctx) => {
		void refreshQuota(ctx);
		requestRender?.();
	});
	pi.on("thinking_level_select", async () => requestRender?.());
	pi.on("turn_end", async (_event, ctx) => void refreshQuota(ctx));
	pi.on("session_shutdown", async () => {
		if (timer) clearInterval(timer);
		timer = undefined;
	});
}
