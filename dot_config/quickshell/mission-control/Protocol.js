.pragma library

// The events hypr/mission_overlay.lua sends, parsed into plain data. See the
// header there for the format.

function numbers(fields, count) {
    if (fields.length < count)
        return null;
    var out = [];
    for (var i = 0; i < count; i++) {
        var value = fields[i].trim() === "" ? NaN : Number(fields[i]);
        if (!isFinite(value))
            return null;
        out.push(value);
    }
    return out;
}

// One event's data -> a message, or null when it is not ours or malformed.
function parse(data) {
    if (typeof data !== "string")
        return null;
    var fields = data.split("\t");
    if (fields[0] !== "mission-control")
        return null;
    var kind = fields[1];
    var n;
    if (kind === "open" || kind === "show") {
        n = numbers(fields.slice(2), 1);
        return n ? { kind: kind, generation: n[0], following: fields[3] === "1" } : null;
    }
    if (kind === "follow") {
        n = numbers(fields.slice(2), 1);
        return n ? { kind: kind, amount: Math.max(0, Math.min(1, n[0])) } : null;
    }
    if (kind === "settle")
        return { kind: kind };
    if (kind === "close")
        return { kind: kind, address: fields[2] || "" };
    if (kind === "monitor") {
        n = numbers(fields.slice(3), 6);
        return n && fields[2] ? {
            kind: kind, name: fields[2], x: n[0], y: n[1],
            left: n[2], top: n[3], right: n[4], bottom: n[5]
        } : null;
    }
    if (kind === "window") {
        n = numbers(fields.slice(4), 9);
        if (!n || !/^0x[0-9a-fA-F]+$/.test(fields[3]) || n[3] <= 0 || n[4] <= 0)
            return null;
        return {
            kind: kind, monitor: fields[2], address: fields[3].toLowerCase(), visible: n[0] === 1,
            from: { x: n[1], y: n[2], w: n[3], h: n[4] },
            to: { x: n[5], y: n[6], w: n[7], h: n[8] }
        };
    }
    return null;
}

// Folds a message into the view being received: { generation, monitors: { name:
// { x, y, left, top, right, bottom, windows: [...] } } }. Windows are drawn in
// the order they arrive. Returns a new view.
function collect(view, message) {
    if (message.kind === "open")
        return { generation: message.generation, monitors: {} };
    if (!view)
        return null;
    var monitors = Object.assign({}, view.monitors);
    if (message.kind === "monitor") {
        monitors[message.name] = Object.assign({}, message, { windows: [] });
    } else if (message.kind === "window" && monitors[message.monitor]) {
        var monitor = monitors[message.monitor];
        monitors[message.monitor] = Object.assign({}, monitor, { windows: monitor.windows.concat([message]) });
    }
    return { generation: view.generation, monitors: monitors };
}

// The window to select when an arrow key is pressed: the nearest one in that
// direction, counting sideways drift double. `windows` have `to` boxes. With
// nothing selected yet, the frontmost window.
function neighbour(windows, address, dx, dy) {
    if (windows.length === 0)
        return "";
    var current = windows.find(function (win) { return win.address === address; });
    if (!current)
        return windows[windows.length - 1].address;
    var best = address;
    var bestCost = Infinity;
    windows.forEach(function (win) {
        var x = win.to.x + win.to.w / 2 - (current.to.x + current.to.w / 2);
        var y = win.to.y + win.to.h / 2 - (current.to.y + current.to.h / 2);
        var along = x * dx + y * dy;
        var across = Math.abs(x * dy) + Math.abs(y * dx);
        if (win === current || along <= 0 || across > along * 3)
            return;
        var cost = along + across * 2;
        if (cost < bestCost) {
            bestCost = cost;
            best = win.address;
        }
    });
    return best;
}

// Tab order: along the list, wrapping.
function cycle(windows, address, step) {
    if (windows.length === 0)
        return "";
    var index = windows.findIndex(function (win) { return win.address === address; });
    if (index === -1)
        return windows[windows.length - 1].address;
    return windows[(index + step + windows.length) % windows.length].address;
}

// The wallpaper path and fit mode in a hyprpaper.conf. "" when it names none.
function wallpaper(text) {
    var path = /^\s*path\s*=\s*(.+?)\s*$/m.exec(text || "");
    var fit = /^\s*fit_mode\s*=\s*(\w+)/m.exec(text || "");
    return { path: path ? path[1] : "", fit: fit ? fit[1] : "cover" };
}

// `#rrggbb` for a key in the generated hypr/theme-colors.lua, or the fallback.
function themeColor(text, key, fallback) {
    var match = new RegExp("\\b" + key + "\\s*=\\s*[\"']([0-9a-fA-F]{6})[\"']").exec(text || "");
    return match ? "#" + match[1] : fallback;
}

function lerp(a, b, t) {
    return a + (b - a) * t;
}
