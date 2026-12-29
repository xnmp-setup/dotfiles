import QtQuick
import QtTest
import "../Protocol.js" as Protocol

// Run from the chezmoi source:
//   qmltestrunner -input dot_config/quickshell/mission-control/tests -platform offscreen
TestCase {
    name: "Protocol"

    readonly property string win: "mission-control\twindow\teDP-1\t0xAb\t1\t10\t20\t300\t200\t1\t2\t30\t20"

    function test_view_is_assembled_in_order(): void {
        let view = null;
        ["mission-control\topen\t3", "mission-control\tmonitor\teDP-1\t0\t0\t0\t30\t0\t60", win,
            win.replace("0xAb", "0xcd")].forEach(data => view = Protocol.collect(view, Protocol.parse(data)));
        compare(view.generation, 3);
        compare(view.monitors["eDP-1"].bottom, 60);
        compare(view.monitors["eDP-1"].windows.map(w => w.address), ["0xab", "0xcd"]);
        compare(view.monitors["eDP-1"].windows[0].from.w, 300);
        compare(view.monitors["eDP-1"].windows[0].to.h, 20);
    }

    function test_swipe(): void {
        compare(Protocol.parse("mission-control\tshow\t4\t1").following, true);
        compare(Protocol.parse("mission-control\tshow\t4").following, false);
        compare(Protocol.parse("mission-control\tfollow\t0.25").amount, 0.25);
        compare(Protocol.parse("mission-control\tfollow\t7").amount, 1);
        compare(Protocol.parse("mission-control\tfollow\tx"), null);
    }

    function test_rejects_malformed(): void {
        [null, "", "other\topen\t1", "mission-control", "mission-control\topen", "mission-control\topen\tx",
            win.replace("300", "0"), win.replace("300", ""), win.replace("0xAb", "1)os.exit("),
            "mission-control\twindow\teDP-1\t0xab"].forEach(data => compare(Protocol.parse(data), null));
        compare(Protocol.collect(null, Protocol.parse(win)), null);
    }

    function test_arrow_keys(): void {
        const at = (address, x, y) => ({ address: address, to: { x: x, y: y, w: 100, h: 100 } });
        const grid = [at("a", 0, 0), at("b", 200, 0), at("c", 0, 200), at("d", 200, 200)];
        compare(Protocol.neighbour(grid, "a", 1, 0), "b");
        compare(Protocol.neighbour(grid, "a", 0, 1), "c");
        compare(Protocol.neighbour(grid, "a", -1, 0), "a");
        compare(Protocol.neighbour(grid, "", 1, 0), "d");
        compare(Protocol.neighbour([], "", 1, 0), "");
        compare(Protocol.cycle(grid, "d", 1), "a");
        compare(Protocol.cycle(grid, "a", -1), "d");
    }

    function test_wallpaper(): void {
        const conf = "splash = false\nwallpaper {\n    monitor =\n    path = /a b/c.png\n    fit_mode = contain\n}\n";
        compare(Protocol.wallpaper(conf).path, "/a b/c.png");
        compare(Protocol.wallpaper(conf).fit, "contain");
        compare(Protocol.wallpaper("").path, "");
    }
}
