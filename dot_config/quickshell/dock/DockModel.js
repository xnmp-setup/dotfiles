.pragma library

// Pure dock logic: no Quickshell, no QML objects, no I/O. Everything here takes
// plain values and returns new ones, so the rules about what the dock shows and
// what a click does can be tested without a compositor.

// Cosmic Dusk, the same fallback hypr/theme.lua uses when theme-colors.lua is
// absent, so the dock and the window borders agree on a fresh machine.
var DEFAULT_PALETTE = Object.freeze({
    mode: "dark",
    accent: "#d4607a",
    accent_light: "#e87898",
    background: "#0a0e28",
    surface: "#2a3352",
    border: "#3c4268",
    text: "#d8dce8",
    text_dim: "#8088b4"
});

var MAX_PINS = 64;
var MAX_ID_LENGTH = 256;

// Pinned on a first run, in this order, for whichever of them is installed.
// Only a starting point: once the user pins or unpins anything, their list is
// saved and this is never consulted again.
var DEFAULT_PIN_CANDIDATES = Object.freeze([
    "com.mitchellh.ghostty",
    "org.wezfurlong.wezterm",
    "vivaldi-stable",
    "google-chrome",
    "firefox",
    "obsidian",
    "dev.zed.Zed",
    "code"
]);

// Most theme icons are a squircle tile with a small margin. Icons drawn edge
// to edge look larger, so they are shrunk; icons with a wide transparent
// margin look smaller, so they are grown; either way to sit at the same
// optical size. Keyed by the desktop entry's Icon= name (or the app id when
// there is none).
var ICON_SCALES = Object.freeze({
    // The ICON_OVERRIDES squircle is cropped to its edges, and its bright
    // bezel reads heavier than a flat tile.
    "com.mitchellh.ghostty": 0.93,
    // Its tile fills only ~81% of the image.
    "dev.shuv.rex-rune": 1.08,
    "google-chrome": 0.86,
    "google-chrome-beta": 0.86,
    "google-chrome-unstable": 0.86,
    "chromium": 0.86,
    "chromium-browser": 0.86
});

// Icons the dock draws from its own icons/ folder instead of the theme:
// Ghostty's Linux icon is a monitor on feet (its macOS squircle is used
// instead), Obsidian's is a gem on a dark tile (the gem alone is used).
// Keyed by desktop entry id, Icon= name or app id, whichever matches first.
var ICON_OVERRIDES = Object.freeze({
    "com.mitchellh.ghostty": "com.mitchellh.ghostty.png",
    "obsidian": "obsidian.png",
    "md.obsidian.Obsidian": "obsidian.png"
});

// The icons/ file to draw for the first of `names` that has an override, or
// "" when none does.
function iconOverride(names) {
    if (!names || typeof names.length !== "number" || typeof names === "string")
        return "";
    for (var i = 0; i < names.length; i++) {
        var name = names[i];
        if (typeof name === "string" && Object.prototype.hasOwnProperty.call(ICON_OVERRIDES, name))
            return ICON_OVERRIDES[name];
    }
    return "";
}

// The drawn size of an icon in whole logical pixels. A fractional size puts
// the icon off the pixel grid and the GPU resamples it, which blurs it.
function iconPixels(iconSize, scale) {
    var size = typeof iconSize === "number" && isFinite(iconSize) && iconSize > 0 ? iconSize : 0;
    var factor = typeof scale === "number" && isFinite(scale) && scale > 0 ? scale : 1;
    return size > 0 ? Math.max(1, Math.round(size * factor)) : 0;
}

// Theme icons are drawn by Qt's QIcon, which picks one of the sizes an app
// ships and will not scale it up. Asked for a small size it can hand back a
// much smaller file (Rex Rune: 32px for an 86px request), which the dock
// then blows up and blurs. Asking for a large size makes it pick a large file.
var THEME_ICON_PREFIX = "image://icon/";
var THEME_ICON_DECODE_PIXELS = 256;

// The pixel size to decode an icon at, for one drawn `drawnPixels` logical
// pixels wide on a screen of ratio `dpr`. Files are decoded at exactly twice
// the drawn size, so the mipmapped draw averages whole 2x2 blocks and stays
// sharp; theme icons at least THEME_ICON_DECODE_PIXELS (see above).
function decodePixels(source, drawnPixels, dpr) {
    var drawn = typeof drawnPixels === "number" && isFinite(drawnPixels) && drawnPixels > 0 ? drawnPixels : 0;
    var ratio = typeof dpr === "number" && isFinite(dpr) && dpr > 0 ? dpr : 1;
    var exact = Math.round(drawn * ratio * 2);
    var themed = typeof source === "string" && source.indexOf(THEME_ICON_PREFIX) === 0;
    return themed ? Math.max(THEME_ICON_DECODE_PIXELS, exact) : exact;
}

// How much of the icon box an icon fills: 1 unless listed above.
function iconScale(iconName) {
    if (typeof iconName !== "string")
        return 1;
    return Object.prototype.hasOwnProperty.call(ICON_SCALES, iconName) ? ICON_SCALES[iconName] : 1;
}

// Reads `key = "rrggbb"` pairs from hypr's generated theme-colors.lua.
// Unknown or malformed values fall back one colour at a time.
function parsePalette(text) {
    var palette = Object.assign({}, DEFAULT_PALETTE);
    if (typeof text !== "string")
        return palette;
    Object.keys(DEFAULT_PALETTE).forEach(function (key) {
        if (key === "mode") {
            var mode = new RegExp("\\bmode\\s*=\\s*[\"'](dark|light)[\"']").exec(text);
            if (mode)
                palette.mode = mode[1];
            return;
        }
        var match = new RegExp("\\b" + key + "\\s*=\\s*[\"']([0-9a-fA-F]{6})[\"']").exec(text);
        if (match)
            palette[key] = "#" + match[1].toLowerCase();
    });
    return palette;
}

// A saved pin list is user-editable JSON: keep only distinct, non-empty,
// reasonably sized strings, in their saved order. Returns null when there is
// no usable list at all, which means "never saved" rather than "pin nothing".
function sanitizePins(value) {
    if (!value || typeof value.length !== "number" || typeof value === "string")
        return null;
    var seen = {};
    var pins = [];
    for (var i = 0; i < value.length && pins.length < MAX_PINS; i++) {
        var id = value[i];
        if (typeof id !== "string")
            continue;
        id = id.trim();
        if (id.length === 0 || id.length > MAX_ID_LENGTH || seen[id])
            continue;
        seen[id] = true;
        pins.push(id);
    }
    return pins;
}

function defaultPins(isInstalled) {
    return DEFAULT_PIN_CANDIDATES.filter(function (id) { return isInstalled(id); });
}

function _without(pins, id) {
    return pins.filter(function (pin) { return pin !== id; });
}

function _clamp(value, low, high) {
    return Math.max(low, Math.min(high, value));
}

// Pins `id` at `index` (end by default). Pinning something already pinned
// moves it, so this is also the reorder operation.
function pin(pins, id, index) {
    if (typeof id !== "string" || id.length === 0)
        return pins.slice();
    var rest = _without(pins, id);
    var at = index === undefined || index === null ? rest.length : _clamp(Math.floor(index), 0, rest.length);
    return rest.slice(0, at).concat([id], rest.slice(at));
}

function unpin(pins, id) {
    return _without(pins, id);
}

function isPinned(pins, id) {
    return pins.indexOf(id) !== -1;
}

// windows: [{ key, focused }] in the compositor's order. Returns the dock's
// contents: pinned apps in pin order, then running apps that are not pinned, in
// the order their first window appeared, separated by a { kind: "separator" }
// entry when both groups are non-empty.
function buildItems(pins, windows) {
    var counts = {};
    var focused = {};
    var runningOrder = [];
    windows.forEach(function (win) {
        if (!win || typeof win.key !== "string" || win.key.length === 0)
            return;
        if (!counts[win.key]) {
            counts[win.key] = 0;
            runningOrder.push(win.key);
        }
        counts[win.key] += 1;
        if (win.focused)
            focused[win.key] = true;
    });
    var app = function (key, pinned) {
        return {
            kind: "app",
            key: key,
            pinned: pinned,
            windowCount: counts[key] || 0,
            focused: focused[key] === true
        };
    };
    var pinned = pins.map(function (key) { return app(key, true); });
    var unpinned = runningOrder
        .filter(function (key) { return pins.indexOf(key) === -1; })
        .map(function (key) { return app(key, false); });
    var separator = pinned.length > 0 && unpinned.length > 0
        ? [{ kind: "separator", key: "--separator--" }] : [];
    return pinned.concat(separator, unpinned);
}

// What a primary click on an app does.
//   launch: nothing is running, start it
//   focus:  it runs but is in the background, bring its last-used window up
//   cycle:  it already has focus, step to its next window
function clickAction(windowCount, focused) {
    if (!(windowCount > 0))
        return "launch";
    return focused ? "cycle" : "focus";
}

// Picks which of an app's windows a click should activate.
// candidates: the app's windows; focusedIndex: index of the focused one or -1;
// recency: windows most-recently-focused first (any comparable values).
function pickWindow(candidates, focusedIndex, recency) {
    if (!candidates || candidates.length === 0)
        return -1;
    if (focusedIndex >= 0 && focusedIndex < candidates.length)
        return (focusedIndex + 1) % candidates.length;
    for (var i = 0; i < recency.length; i++) {
        var at = candidates.indexOf(recency[i]);
        if (at !== -1)
            return at;
    }
    return 0;
}

// Moves `item` to the front of a most-recent-first list, capped in length.
function touchRecency(recency, item, limit) {
    var next = [item].concat(recency.filter(function (other) { return other !== item; }));
    return next.slice(0, limit || 64);
}

function tooltipLabel(name, windowCount) {
    return windowCount > 1 ? name + "  ·  " + windowCount + " windows" : name;
}

// Which pinned slot a dragged icon at x (dock coordinates) would land in.
// Slots start at `start`, are `slot` px apart, and there are `count` of them
// counting the dragged icon's own slot.
function insertionIndex(x, start, slot, count) {
    if (!(count > 0) || !(slot > 0))
        return 0;
    return _clamp(Math.floor((x - start) / slot), 0, count - 1);
}

// The minimal in-place edits that turn the list of keys `from` into `to`, for
// syncing a ListModel without recreating delegates (a recreated delegate would
// drop a drag that is in progress). Ops apply in order:
//   { op: "remove", at } | { op: "move", from, to } | { op: "insert", at, key }
function diffKeys(from, to) {
    var ops = [];
    var current = from.slice();
    var wanted = {};
    to.forEach(function (key) { wanted[key] = true; });
    for (var r = current.length - 1; r >= 0; r--) {
        if (!wanted[current[r]]) {
            ops.push({ op: "remove", at: r });
            current.splice(r, 1);
        }
    }
    for (var i = 0; i < to.length; i++) {
        if (current[i] === to[i])
            continue;
        var j = current.indexOf(to[i], i + 1);
        if (j !== -1) {
            ops.push({ op: "move", from: j, to: i });
            current.splice(i, 0, current.splice(j, 1)[0]);
        } else {
            ops.push({ op: "insert", at: i, key: to[i] });
            current.splice(i, 0, to[i]);
        }
    }
    return ops;
}
