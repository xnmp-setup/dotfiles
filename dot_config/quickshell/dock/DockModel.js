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

// Icons the dock draws from its own icons/ folder instead of the theme:
// Ghostty's Linux icon is a monitor on feet (its macOS squircle is used
// instead), Obsidian's is a gem on a dark tile (the gem alone is used).
// Keyed by desktop entry id, Icon= name or app id, whichever matches first.
var ICON_OVERRIDES = Object.freeze({
    "com.mitchellh.ghostty": "com.mitchellh.ghostty.png",
    "obsidian": "obsidian.png",
    "md.obsidian.Obsidian": "obsidian.png"
});

// Optical corrections the measured fit (fitScale) cannot see, for icons/ files
// only, whose names never change under the dock. Ghostty's bottom bezel is a
// light grey that melts into the dock, so the eye reads its dark face as the
// icon's edge: grown until that face lines up with its neighbours'.
var OVERRIDE_ADJUST = Object.freeze({
    "com.mitchellh.ghostty.png": 1.06
});

// The scale factor to apply on top of the measured fit for icons/ file
// `override` (from iconOverride): 1 for none.
function overrideAdjust(override) {
    if (typeof override !== "string")
        return 1;
    return Object.prototype.hasOwnProperty.call(OVERRIDE_ADJUST, override) ? OVERRIDE_ADJUST[override] : 1;
}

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

// The pixel size to decode an icon at, for one drawn `drawnPixels` logical
// pixels wide on a screen of ratio `dpr`: exactly twice the drawn size, so the
// mipmapped draw reads one whole mip level (each texel the average of a 2x2
// block) and stays sharp. Any other ratio blends two levels and blurs.
//
// Theme icons (image://icon/) follow the same rule. QIcon picks the closest
// larger file and scales it down to the request (measured on Qt 6.12: Chrome,
// Rex Rune, Obsidian at 80 -> 80x80). A large fixed request is worse: 256 fell
// back to tauri-explorer's 32px file, its larger one being in 256x256@2.
function decodePixels(drawnPixels, dpr) {
    var drawn = typeof drawnPixels === "number" && isFinite(drawnPixels) && drawnPixels > 0 ? drawnPixels : 0;
    var ratio = typeof dpr === "number" && isFinite(dpr) && dpr > 0 ? dpr : 1;
    return Math.round(drawn * ratio * 2);
}

// Icons are sized by their visible artwork, not their canvas: each is scaled
// so the larger side of its opaque bounding box fills ICON_FILL of the icon
// box, whatever margin the app drew around it. Calibrated against hand-tuned
// sizes (Chrome's edge-to-edge circle at 0.86, Rex Rune's tile at 0.875,
// tauri-explorer's padded tile at 0.864): circles and squares alike look right
// at equal width. Area-based normalization (Launcher3's IconNormalizer) was
// tried and grew Chrome by 9% and Obsidian's gem by 24% past those.
var ICON_FILL = 0.87;
// Of 255. Half opaque: a drop shadow or glow baked into the artwork (Ghostty's
// fades from 182 to 10 below its tile) is not part of the shape the eye sizes.
var ALPHA_THRESHOLD = 127;
var MIN_FIT_SCALE = 0.6;
var MAX_FIT_SCALE = 1.4;

// The opaque bounding box of an RGBA image ({ width, height, data }, as a
// Canvas's getImageData returns), each side as a fraction of the image's, and
// how far the box's centre sits from the image's centre (x right, y down, as
// fractions of the image). null when nothing in it is opaque enough to see, or
// it is not an image.
function iconBounds(image) {
    if (!image || typeof image.width !== "number" || typeof image.height !== "number" || !image.data)
        return null;
    var width = Math.floor(image.width), height = Math.floor(image.height);
    if (!(width > 0 && height > 0) || image.data.length < width * height * 4)
        return null;
    var left = width, right = -1, top = height, bottom = -1;
    for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
            if (image.data[(y * width + x) * 4 + 3] > ALPHA_THRESHOLD) {
                left = Math.min(left, x);
                right = Math.max(right, x);
                top = Math.min(top, y);
                bottom = Math.max(bottom, y);
            }
        }
    }
    if (right < 0)
        return null;
    return {
        width: (right - left + 1) / width,
        height: (bottom - top + 1) / height,
        x: (left + right + 1) / 2 / width - 0.5,
        y: (top + bottom + 1) / 2 / height - 0.5
    };
}

// How much to scale an icon whose artwork spans `bounds` (from iconBounds) so
// it fills the icon box like every other icon. 1 for unknown bounds.
function fitScale(bounds) {
    if (!bounds || !(bounds.width > 0) || !(bounds.height > 0))
        return 1;
    var side = Math.max(bounds.width, bounds.height);
    return Math.min(MAX_FIT_SCALE, Math.max(MIN_FIT_SCALE, ICON_FILL / side));
}

// The whole-pixel shift that centres an icon's artwork (from iconBounds) in
// its box, for an icon drawn `drawnPixels` wide. Some apps draw off centre
// (tauri-explorer's tile sits 3.5% low). Whole pixels, so the shift never
// puts the icon between pixels and blurs it.
function fitOffset(bounds, drawnPixels) {
    var drawn = typeof drawnPixels === "number" && isFinite(drawnPixels) && drawnPixels > 0 ? drawnPixels : 0;
    var shift = function (centre) {
        return typeof centre === "number" && isFinite(centre) ? -Math.round(centre * drawn) || 0 : 0;
    };
    return bounds ? { x: shift(bounds.x), y: shift(bounds.y) } : { x: 0, y: 0 };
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
//   hide:   it already has focus, hide that window (as Super+H does)
//   cycle:  it already has focus but the desktop cannot hide windows, step to
//           its next window instead
function clickAction(windowCount, focused, canHide) {
    if (!(windowCount > 0))
        return "launch";
    if (!focused)
        return "focus";
    return canHide === true ? "hide" : "cycle";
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

// The output the dock goes on: the first of `preferred` (output names, best
// first) that is connected, else the first connected output, else "" when
// there is none. `connected` is the output names in screen order.
function dockScreen(connected, preferred) {
    var names = Array.isArray(connected) ? connected.filter(function (name) {
        return typeof name === "string" && name !== "";
    }) : [];
    var wanted = Array.isArray(preferred) ? preferred : [];
    for (var i = 0; i < wanted.length; i++) {
        if (names.indexOf(wanted[i]) >= 0)
            return wanted[i];
    }
    return names.length > 0 ? names[0] : "";
}
