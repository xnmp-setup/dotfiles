// Pi footer in the style of the Claude Code status line (~/.claude/statusline.sh):
//
//    chezmoi  ⎇ main • opus-5-5 med [ 20% of 1.0M  ]  80/120 today · …
//
// cwd, git branch, the model without provider or "claude-" prefix plus the
// thinking level, a context bar that turns red as it nears auto-compaction,
// and the quota pace segment of the model's subscription. It replaces Pi's
// built-in footer, dropping its token/cache/cost line; extension statuses
// (ctx.ui.setStatus) keep their own line below.
//
// The quota segment is rendered by ~/.claude/scripts/quota_pace.py (chezmoi)
// from the 5-hour and weekly windows of the model's provider:
//
//   anthropic     the Quickshell status bar's usage cache
//                 (statusbar-ai-usage/claude.json, written by ai-usage-stream,
//                 which the Claude status line also feeds; not in this repo)
//   openai-codex  the codex.rate_limits event that comes with every Codex
//                 response
//   antigravity   RetrieveUserQuotaSummary on the language server of the
//                 `agy acp` that pi-antigravity-thin-client runs, found via the
//                 port in agy's newest acp-worker logs (as
//                 antigravity-quota-serve does for T3 Code)
//
// DeepSeek's API has no subscription windows to pace: it bills a prepaid
// balance, so its segment comes from ~/.claude/scripts/deepseek_usage.py
// instead (balance left and spend since local midnight).
//
// Codex and Antigravity readings are kept in $XDG_CACHE_HOME/pi-statusline so a
// new session shows them before its first response or after agy has exited.
// quota_pace.py keeps one state per provider name, shared with the Claude
// ("claude") and agy ("antigravity-gemini"/"antigravity-3p") status lines and,
// for "claude" and "codex", the desktop bar's history. Without python3,
// quota_pace.py or a live reading the segment is left out, so the footer works
// the same on every platform.

import { execFile } from "node:child_process";
import { mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { truncateToWidth, visibleWidth } from "@earendil-works/pi-tui";

const HOME = homedir();
const QUOTA_PACE = join(HOME, ".claude", "scripts", "quota_pace.py");
const DEEPSEEK_USAGE = join(HOME, ".claude", "scripts", "deepseek_usage.py");
const QUOTA_REFRESH_MS = 30_000;
const QUOTA_TIMEOUT_MS = 3_000;
const CACHE_DIR = join(process.env.XDG_CACHE_HOME?.trim() || join(HOME, ".cache"), "pi-statusline");
const AGY_LOG_DIR = join(HOME, ".gemini", "antigravity-cli", "log");
const AGY_QUOTA_RPC = "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary";
const AGY_MAX_LOGS = 3;
const AGY_TIMEOUT_MS = 2_000;
const FIVE_HOURS_MIN = 300;
const WEEK_MIN = 10_080;
// Pi compacts once fewer than compaction.reserveTokens are free (settings.md).
const DEFAULT_RESERVE_TOKENS = 16_384;
const BAR_WIDTH = 16;

type Theme = "light" | "dark";
type Rgb = [number, number, number];
type QuotaWindow = { used_percentage: number; resets_at: number };
type Limits = { seven_day?: QuotaWindow; five_hour?: QuotaWindow };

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

const EFFORT_LABELS: Record<string, string> = { minimal: "min", medium: "med" };

/** "claude-opus-5-5" -> "opus-5-5"; other ids are shown as they are. */
function modelLabel(id: string): string {
	return id.replace(/^claude-/i, "");
}

function centre(text: string, width: number): string {
	if (text.length >= width) return text.slice(0, width);
	const left = Math.floor((width - text.length) / 2);
	return " ".repeat(left) + text + " ".repeat(width - text.length - left);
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

// --- quota sources -----------------------------------------------------------

function quotaWindow(percent: unknown, resetsAt: unknown): QuotaWindow | undefined {
	if (typeof percent !== "number" || !Number.isFinite(percent)) return undefined;
	if (typeof resetsAt !== "number" || !Number.isFinite(resetsAt)) return undefined;
	return { used_percentage: Math.min(100, Math.max(0, percent)), resets_at: Math.floor(resetsAt) };
}

/** The limits whose windows are still open, or undefined without a weekly one. */
function openLimits(limits: Limits | undefined): Limits | undefined {
	const now = Date.now() / 1000;
	const open = (w?: QuotaWindow) => (w && w.resets_at > now ? w : undefined);
	const seven_day = open(limits?.seven_day);
	if (!seven_day) return undefined;
	const five_hour = open(limits?.five_hour);
	return five_hour ? { seven_day, five_hour } : { seven_day };
}

function saveLimits(name: string, limits: Limits): void {
	try {
		mkdirSync(CACHE_DIR, { recursive: true, mode: 0o700 });
		writeFileSync(join(CACHE_DIR, `${name}.json`), JSON.stringify({ savedAt: Date.now() / 1000, limits }));
	} catch {
		// a reading that cannot be cached is still shown this session
	}
}

function loadLimits(name: string): Limits | undefined {
	return openLimits(readJson(join(CACHE_DIR, `${name}.json`))?.limits);
}

function claudeCachePath(): string {
	const runtime = process.env.XDG_RUNTIME_DIR?.trim();
	if (runtime) return join(runtime, "statusbar-ai-usage", "claude.json");
	const cache = process.env.XDG_CACHE_HOME?.trim() || join(HOME, ".cache");
	return join(cache, "statusbar-ai-usage", "claude.json");
}

/** Claude windows from the status-bar usage cache; Fable has its own weekly limit. */
function claudeLimits(modelId: string): Limits | undefined {
	const usage = readJson(claudeCachePath())?.usage;
	if (!usage) return undefined;
	const seven_day = family(modelId) === "fable"
		? quotaWindow(usage.fablePercent, usage.fableResetsAt)
		: quotaWindow(usage.percent, usage.resetsAt);
	return openLimits({ seven_day, five_hour: quotaWindow(usage.secondaryPercent, usage.secondaryResetsAt) });
}

/** Windows from a codex.rate_limits stream event, matched by their length. */
function codexLimits(data: any): Limits | undefined {
	const limits: Limits = {};
	for (const w of [data?.rate_limits?.primary, data?.rate_limits?.secondary]) {
		const window = quotaWindow(w?.used_percent, w?.reset_at);
		if (!window) continue;
		if (w.window_minutes === WEEK_MIN) limits.seven_day = window;
		else if (w.window_minutes === FIVE_HOURS_MIN) limits.five_hour = window;
	}
	return openLimits(limits);
}

type AgyFamily = "gemini" | "3p";

/** Antigravity bills Gemini models and third-party ones (Claude, GPT) separately. */
function agyFamily(modelId: string): AgyFamily {
	return /gemini/i.test(modelId) ? "gemini" : "3p";
}

function agyWindow(bucket: any): QuotaWindow | undefined {
	const fraction = bucket?.remainingFraction;
	const reset = Date.parse(bucket?.resetTime ?? "");
	// An unused window has no reset time: there is no open window to pace.
	if (typeof fraction !== "number" || Number.isNaN(reset)) return undefined;
	return quotaWindow((1 - fraction) * 100, reset / 1000);
}

/** HTTP ports of the newest agy language servers, newest first. */
function agyPorts(): number[] {
	let logs: string[];
	try {
		logs = readdirSync(AGY_LOG_DIR)
			.filter((f) => /^acp-worker-.*\.log$/.test(f))
			.map((f) => join(AGY_LOG_DIR, f))
			.sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)
			.slice(0, AGY_MAX_LOGS);
	} catch {
		return [];
	}
	const ports: number[] = [];
	for (const log of logs) {
		try {
			const found = [...readFileSync(log, "utf8").matchAll(/listening on random port at (\d+) for HTTP\s*$/gm)];
			const port = Number(found.at(-1)?.[1]);
			if (port > 0 && port < 65536 && !ports.includes(port)) ports.push(port);
		} catch {
			// rotated away
		}
	}
	return ports;
}

/** Both families' windows from a running agy, or undefined when none answers. */
async function fetchAgyLimits(): Promise<Partial<Record<AgyFamily, Limits>> | undefined> {
	for (const port of agyPorts()) {
		try {
			const reply = await fetch(`http://127.0.0.1:${port}${AGY_QUOTA_RPC}`, {
				method: "POST",
				headers: { "Content-Type": "application/json" },
				body: "{}",
				signal: AbortSignal.timeout(AGY_TIMEOUT_MS),
			});
			const groups = (await reply.json())?.response?.groups;
			if (!Array.isArray(groups)) continue;
			const out: Partial<Record<AgyFamily, Limits>> = {};
			for (const group of groups) {
				for (const bucket of Array.isArray(group?.buckets) ? group.buckets : []) {
					const id = String(bucket?.bucketId ?? "");
					const fam: AgyFamily | undefined = id.startsWith("gemini-") ? "gemini" : id.startsWith("3p-") ? "3p" : undefined;
					const window = agyWindow(bucket);
					if (!fam || !window) continue;
					const limits = (out[fam] ??= {});
					if (bucket.window === "weekly") limits.seven_day = window;
					else if (bucket.window === "5h") limits.five_hour = window;
				}
			}
			return out;
		} catch {
			// not a live agy (port reused or server gone): try the next
		}
	}
	return undefined;
}

function quotaPace(input: object, provider: string, theme: Theme): Promise<string> {
	return runSegment("python3", [QUOTA_PACE, "--provider", provider, "--theme", theme], JSON.stringify(input));
}

/** DeepSeek's balance segment: what is left and what today has cost. */
function deepseekUsage(theme: Theme): Promise<string> {
	return runSegment("python3", [DEEPSEEK_USAGE, "--theme", theme]);
}

/** What a helper script prints, or "" when it fails or has nothing to say. */
function runSegment(command: string, args: string[], input?: string): Promise<string> {
	return new Promise((resolve) => {
		try {
			const child = execFile(
				command,
				args,
				{ timeout: QUOTA_TIMEOUT_MS },
				(error, stdout) => resolve(error ? "" : stdout.trim()),
			);
			child.on("error", () => resolve(""));
			child.stdin?.on("error", () => {});
			child.stdin?.end(input ?? "");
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

	/** quota_pace provider name and windows for the current model, if any. */
	async function currentLimits(ctx: ExtensionContext): Promise<[string, Limits] | undefined> {
		const model = ctx.model;
		if (!model) return undefined;
		if (model.provider === "anthropic") {
			const limits = claudeLimits(model.id);
			return limits && ["claude", limits];
		}
		if (model.provider === "openai-codex") {
			const limits = loadLimits("codex");
			return limits && ["codex", limits];
		}
		if (model.provider === "antigravity") {
			const live = await fetchAgyLimits();
			for (const [fam, limits] of Object.entries(live ?? {})) {
				if (openLimits(limits)) saveLimits(`antigravity-${fam}`, limits);
			}
			const name = `antigravity-${agyFamily(model.id)}`;
			const limits = loadLimits(name);
			return limits && [name, limits];
		}
		return undefined;
	}

	async function refreshQuota(ctx: ExtensionContext) {
		if (refreshing) return;
		refreshing = true;
		try {
			// A ctx from a replaced session throws; the next session_start re-arms.
			const found = await currentLimits(ctx);
			let next = "";
			if (found) {
				const [provider, limits] = found;
				// Codex and agy readings arrive with this session's responses, so they
				// count as its observations (quota_pace's per-session updates).
				const input: Record<string, unknown> = { rate_limits: limits };
				if (provider !== "claude") input.session_id = ctx.sessionManager.getSessionId();
				next = await quotaPace(input, provider, desktopTheme());
			} else if (ctx.model?.provider === "deepseek") {
				next = await deepseekUsage(desktopTheme());
			}
			if (next !== quota) {
				quota = next;
				requestRender?.();
			}
		} catch {
			// stale ctx or unreadable source: keep the last segment
		} finally {
			refreshing = false;
		}
	}

	function install(ctx: ExtensionContext) {
		if (!ctx.hasUI) return;
		ctx.ui.setFooter((tui, _theme, footerData) => {
			requestRender = () => tui.requestRender();
			const unsubscribe = footerData.onBranchChange(() => tui.requestRender());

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
					if (model.reasoning) {
						const level = pi.getThinkingLevel();
						label += ` ${EFFORT_LABELS[level] ?? level}`;
					}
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
		});
	}

	pi.on("session_start", async (_event, ctx) => {
		install(ctx);
		if (timer) clearInterval(timer);
		timer = setInterval(() => void refreshQuota(ctx), QUOTA_REFRESH_MS);
		timer.unref?.();
		void refreshQuota(ctx);
	});
	pi.on("provider_stream_event", (event, ctx) => {
		// Awaited in stream order: only note the reading, refresh off the stream.
		if (event.provider !== "openai-codex" || (event.data as any)?.type !== "codex.rate_limits") return;
		const limits = codexLimits(event.data);
		if (!limits) return;
		saveLimits("codex", limits);
		setTimeout(() => void refreshQuota(ctx), 0);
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
