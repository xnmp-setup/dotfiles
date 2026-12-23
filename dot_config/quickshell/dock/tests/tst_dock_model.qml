import QtQuick
import QtTest
import "../DockModel.js" as DockModel

// Run from the chezmoi source:
//   /usr/lib/qt6/bin/qmltestrunner -input dot_config/quickshell/dock/tests -platform offscreen
TestCase {
    name: "DockModel"

    function keys(items: var): var {
        return items.map(item => item.key);
    }

    function applyOps(start: var, ops: var): var {
        const list = start.slice();
        ops.forEach(op => {
            if (op.op === "remove")
                list.splice(op.at, 1);
            else if (op.op === "move")
                list.splice(op.to, 0, list.splice(op.from, 1)[0]);
            else
                list.splice(op.at, 0, op.key);
        });
        return list;
    }

    // ---- what the dock shows -----------------------------------------

    function test_pinned_apps_come_first_in_pin_order_then_running_ones(): void {
        const items = DockModel.buildItems(["ghostty", "obsidian"], [
            { key: "discord", focused: false },
            { key: "obsidian", focused: true },
            { key: "chrome", focused: false }
        ]);
        compare(keys(items), ["ghostty", "obsidian", "--separator--", "discord", "chrome"]);
    }

    function test_each_app_reports_its_window_count_and_focus(): void {
        const items = DockModel.buildItems(["ghostty"], [
            { key: "ghostty", focused: false },
            { key: "ghostty", focused: true },
            { key: "ghostty", focused: false }
        ]);
        compare(items.length, 1);
        compare(items[0].windowCount, 3);
        compare(items[0].focused, true);
        compare(items[0].pinned, true);
    }

    function test_pinned_app_with_no_windows_is_shown_idle(): void {
        const items = DockModel.buildItems(["zed"], []);
        compare(items[0].windowCount, 0);
        compare(items[0].focused, false);
    }

    function test_no_separator_when_either_group_is_empty(): void {
        compare(keys(DockModel.buildItems([], [{ key: "a" }])), ["a"]);
        compare(keys(DockModel.buildItems(["a"], [{ key: "a" }])), ["a"]);
        compare(DockModel.buildItems([], []).length, 0);
    }

    function test_windows_without_a_key_are_ignored(): void {
        const items = DockModel.buildItems([], [null, {}, { key: "" }, { key: 7 }, { key: "ok" }]);
        compare(keys(items), ["ok"]);
    }

    // ---- pinning -----------------------------------------------------

    function test_pin_appends_and_does_not_mutate_input(): void {
        const pins = ["a", "b"];
        compare(DockModel.pin(pins, "c"), ["a", "b", "c"]);
        compare(pins, ["a", "b"]);
    }

    function test_pin_at_index_inserts_there_and_clamps(): void {
        compare(DockModel.pin(["a", "b"], "c", 1), ["a", "c", "b"]);
        compare(DockModel.pin(["a", "b"], "c", -5), ["c", "a", "b"]);
        compare(DockModel.pin(["a", "b"], "c", 99), ["a", "b", "c"]);
    }

    function test_pinning_an_already_pinned_app_moves_it(): void {
        compare(DockModel.pin(["a", "b", "c"], "a", 2), ["b", "c", "a"]);
        compare(DockModel.pin(["a", "b", "c"], "c", 0), ["c", "a", "b"]);
    }

    function test_pin_ignores_empty_ids(): void {
        compare(DockModel.pin(["a"], ""), ["a"]);
        compare(DockModel.pin(["a"], undefined), ["a"]);
    }

    function test_unpin_removes_only_that_app(): void {
        compare(DockModel.unpin(["a", "b", "c"], "b"), ["a", "c"]);
        compare(DockModel.unpin(["a"], "missing"), ["a"]);
    }

    // ---- saved pin list ----------------------------------------------

    function test_saved_pins_are_cleaned_up(): void {
        compare(DockModel.sanitizePins([" a ", "a", "", 3, null, "b"]), ["a", "b"]);
    }

    function test_unusable_saved_pins_mean_never_saved(): void {
        compare(DockModel.sanitizePins(null), null);
        compare(DockModel.sanitizePins(undefined), null);
        compare(DockModel.sanitizePins("ghostty"), null);
        compare(DockModel.sanitizePins({ pins: [] }), null);
    }

    function test_an_empty_saved_list_is_kept_as_pin_nothing(): void {
        compare(DockModel.sanitizePins([]), []);
    }

    function test_saved_pins_are_capped(): void {
        const many = [];
        for (let i = 0; i < 500; i++)
            many.push("app" + i);
        compare(DockModel.sanitizePins(many).length, DockModel.MAX_PINS);
        compare(DockModel.sanitizePins(["x".repeat(10000), "ok"]), ["ok"]);
    }

    function test_default_pins_only_include_installed_apps_in_order(): void {
        const installed = { "obsidian": true, "com.mitchellh.ghostty": true };
        compare(DockModel.defaultPins(id => installed[id] === true), ["com.mitchellh.ghostty", "obsidian"]);
        compare(DockModel.defaultPins(() => false), []);
    }

    // ---- clicking ----------------------------------------------------

    function test_click_launches_idle_focuses_background_cycles_focused(): void {
        compare(DockModel.clickAction(0, false), "launch");
        compare(DockModel.clickAction(2, false), "focus");
        compare(DockModel.clickAction(2, true), "cycle");
        compare(DockModel.clickAction(undefined, false), "launch");
    }

    function test_click_on_focused_app_hides_it_where_hiding_is_available(): void {
        compare(DockModel.clickAction(1, true, true), "hide");
        compare(DockModel.clickAction(3, true, true), "hide");
        compare(DockModel.clickAction(2, false, true), "focus");
        compare(DockModel.clickAction(0, false, true), "launch");
        compare(DockModel.clickAction(2, true, false), "cycle");
    }

    function test_cycling_steps_to_the_next_window_and_wraps(): void {
        compare(DockModel.pickWindow(["w1", "w2", "w3"], 0, []), 1);
        compare(DockModel.pickWindow(["w1", "w2", "w3"], 2, []), 0);
    }

    function test_focusing_prefers_the_most_recently_used_window(): void {
        compare(DockModel.pickWindow(["w1", "w2", "w3"], -1, ["other", "w3", "w1"]), 2);
        compare(DockModel.pickWindow(["w1", "w2"], -1, []), 0);
        compare(DockModel.pickWindow([], -1, ["w1"]), -1);
    }

    function test_recency_moves_to_front_without_duplicates_and_caps(): void {
        compare(DockModel.touchRecency(["a", "b", "c"], "c"), ["c", "a", "b"]);
        compare(DockModel.touchRecency(["a", "b"], "z", 2), ["z", "a"]);
    }

    function test_tooltip_mentions_window_count_only_when_several(): void {
        compare(DockModel.tooltipLabel("Ghostty", 3), "Ghostty  ·  3 windows");
        compare(DockModel.tooltipLabel("Ghostty", 1), "Ghostty");
        compare(DockModel.tooltipLabel("Zed", 0), "Zed");
    }

    // ---- dragging ----------------------------------------------------

    function test_insertion_index_follows_pointer_and_clamps(): void {
        // slots at 10, 72, 134 (62 px apart)
        compare(DockModel.insertionIndex(20, 10, 62, 3), 0);
        compare(DockModel.insertionIndex(80, 10, 62, 3), 1);
        compare(DockModel.insertionIndex(-400, 10, 62, 3), 0);
        compare(DockModel.insertionIndex(5000, 10, 62, 3), 2);
        compare(DockModel.insertionIndex(50, 10, 62, 0), 0);
    }

    function test_diff_turns_any_list_into_any_other(): void {
        const cases = [
            [["a", "b", "c"], ["c", "a", "b"]],
            [["a", "b", "c"], ["a", "c"]],
            [[], ["a", "b"]],
            [["a", "b"], []],
            [["a", "b", "c", "d"], ["d", "x", "b", "a"]],
            [["a"], ["a"]]
        ];
        cases.forEach(([from, to]) => compare(applyOps(from, DockModel.diffKeys(from, to)), to));
    }

    function test_diff_of_a_reorder_moves_rather_than_recreates(): void {
        const ops = DockModel.diffKeys(["a", "b", "c"], ["b", "a", "c"]);
        verify(ops.every(op => op.op === "move"));
    }

    // ---- theme -------------------------------------------------------

    // An RGBA image `size` px square, opaque where `inside(x, y)` holds.
    function image(size: int, inside: var): var {
        const data = new Array(size * size * 4).fill(0);
        for (let y = 0; y < size; y++)
            for (let x = 0; x < size; x++)
                if (inside(x, y))
                    data[(y * size + x) * 4 + 3] = 255;
        return { width: size, height: size, data: data };
    }

    function test_edge_to_edge_icons_shrink_to_the_common_fill(): void {
        const full = DockModel.iconBounds(image(20, () => true));
        compare(full.width, 1);
        compare(full.height, 1);
        compare(DockModel.fitScale(full), DockModel.ICON_FILL);
    }

    function test_padded_icons_grow_until_their_artwork_fills_the_same_size(): void {
        // A 15px tile in 20px: three quarters of the canvas.
        const bounds = DockModel.iconBounds(image(20, (x, y) => x >= 3 && x < 18 && y >= 3 && y < 18));
        compare(bounds.width, 0.75);
        verify(DockModel.fitScale(bounds) > 1);
        fuzzyCompare(DockModel.fitScale(bounds) * bounds.width, DockModel.ICON_FILL, 1e-9);
    }

    function test_circles_and_squares_of_equal_width_get_equal_scale(): void {
        const square = DockModel.iconBounds(image(40, () => true));
        const circle = DockModel.iconBounds(image(40, (x, y) => (x - 19.5) ** 2 + (y - 19.5) ** 2 <= 400));
        compare(DockModel.fitScale(circle), DockModel.fitScale(square));
    }

    function test_the_longer_side_decides_so_tall_art_never_overflows(): void {
        const tall = DockModel.iconBounds(image(20, (x, y) => x >= 6 && x < 14));
        compare(tall.width, 0.4);
        compare(tall.height, 1);
        compare(DockModel.fitScale(tall), DockModel.ICON_FILL);
    }

    function test_faint_shadows_do_not_count_as_artwork(): void {
        const img = image(20, (x, y) => x >= 5 && x < 15 && y >= 5 && y < 15);
        for (let i = 0; i < 20 * 20; i++)
            if (img.data[i * 4 + 3] === 0)
                img.data[i * 4 + 3] = 30;
        compare(DockModel.iconBounds(img).width, 0.5);
    }

    function test_a_soft_drop_shadow_below_the_tile_is_not_part_of_it(): void {
        // A tile on rows 0-14 with a fading shadow (alpha 100) on rows 15-19.
        const img = image(20, (x, y) => y < 15);
        for (let y = 15; y < 20; y++)
            for (let x = 0; x < 20; x++)
                img.data[(y * 20 + x) * 4 + 3] = 100;
        const bounds = DockModel.iconBounds(img);
        compare(bounds.height, 0.75);
        compare(bounds.width, 1);
    }

    function test_off_centre_artwork_is_shifted_back_to_centre(): void {
        // A 10px tile in the bottom-right quarter of 20px: centre at (15, 15).
        const bounds = DockModel.iconBounds(image(20, (x, y) => x >= 10 && y >= 10));
        compare(bounds.x, 0.25);
        compare(bounds.y, 0.25);
        const offset = DockModel.fitOffset(bounds, 40);
        compare(offset.x, -10);
        compare(offset.y, -10);
    }

    function test_centred_artwork_and_unknown_bounds_stay_put(): void {
        const centred = DockModel.fitOffset(DockModel.iconBounds(image(20, (x, y) => x >= 5 && x < 15 && y >= 5 && y < 15)), 40);
        compare(centred.x, 0);
        compare(centred.y, 0);
        compare(DockModel.fitOffset(null, 40).x, 0);
        compare(DockModel.fitOffset({ x: NaN, y: undefined }, 40).y, 0);
        compare(DockModel.fitOffset({ x: 0.2, y: 0.2 }, NaN).x, 0);
    }

    function test_offsets_are_whole_pixels(): void {
        const offset = DockModel.fitOffset({ x: 0.013, y: -0.037 }, 35);
        compare(offset.x, 0);
        compare(offset.y, 1);
    }

    function test_only_listed_override_files_get_an_optical_adjustment(): void {
        verify(DockModel.overrideAdjust("com.mitchellh.ghostty.png") > 1);
        compare(DockModel.overrideAdjust("obsidian.png"), 1);
        compare(DockModel.overrideAdjust(""), 1);
        compare(DockModel.overrideAdjust(null), 1);
        compare(DockModel.overrideAdjust("toString"), 1);
        compare(DockModel.overrideAdjust("__proto__"), 1);
    }

    function test_tiny_art_is_capped_rather_than_blown_up(): void {
        const dot = DockModel.iconBounds(image(100, (x, y) => x === 50 && y === 50));
        compare(DockModel.fitScale(dot), DockModel.MAX_FIT_SCALE);
    }

    function test_blank_or_malformed_images_keep_their_size(): void {
        compare(DockModel.iconBounds(image(10, () => false)), null);
        compare(DockModel.iconBounds(null), null);
        compare(DockModel.iconBounds({}), null);
        compare(DockModel.iconBounds({ width: 10, height: 10, data: [] }), null);
        compare(DockModel.iconBounds({ width: 0, height: 0, data: [] }), null);
        compare(DockModel.iconBounds({ width: NaN, height: 4, data: new Array(64).fill(255) }), null);
        compare(DockModel.fitScale(null), 1);
        compare(DockModel.fitScale({ width: 0, height: 0.5 }), 1);
        compare(DockModel.fitScale({ width: NaN, height: NaN }), 1);
    }

    function test_icon_pixels_are_whole(): void {
        compare(DockModel.iconPixels(40, 0.93), 37);
        compare(DockModel.iconPixels(40, 1.08), 43);
        compare(DockModel.iconPixels(40, 1), 40);
        compare(DockModel.iconPixels(40, 0.001), 1);
    }

    function test_icon_pixels_reject_malformed_input(): void {
        compare(DockModel.iconPixels(40, undefined), 40);
        compare(DockModel.iconPixels(40, null), 40);
        compare(DockModel.iconPixels(40, 0), 40);
        compare(DockModel.iconPixels(40, -2), 40);
        compare(DockModel.iconPixels(40, NaN), 40);
        compare(DockModel.iconPixels(40, Infinity), 40);
        compare(DockModel.iconPixels(40, "0.5"), 40);
        compare(DockModel.iconPixels(0, 0.9), 0);
        compare(DockModel.iconPixels(NaN, 0.9), 0);
        compare(DockModel.iconPixels(-40, 0.9), 0);
    }

    function test_icons_decode_at_exactly_twice_drawn_size(): void {
        compare(DockModel.decodePixels(37, 1), 74);
        compare(DockModel.decodePixels(37, 2), 148);
        compare(DockModel.decodePixels(37, 1.25), 93);
    }

    function test_decode_pixels_reject_malformed_input(): void {
        compare(DockModel.decodePixels(37, 0), 74);
        compare(DockModel.decodePixels(37, NaN), 74);
        compare(DockModel.decodePixels(37, undefined), 74);
        compare(DockModel.decodePixels(NaN, 1), 0);
        compare(DockModel.decodePixels(-5, 1), 0);
        compare(DockModel.decodePixels(undefined, undefined), 0);
    }

    function test_icon_override_picks_first_listed_name(): void {
        compare(DockModel.iconOverride(["com.mitchellh.ghostty"]), "com.mitchellh.ghostty.png");
        // Obsidian's entry may carry an absolute Icon= path; its id still matches.
        compare(DockModel.iconOverride(["obsidian", "/opt/obsidian/resources/icon.png", "md.obsidian.Obsidian"]), "obsidian.png");
        compare(DockModel.iconOverride(["", "", "md.obsidian.Obsidian"]), "obsidian.png");
        compare(DockModel.iconOverride(["google-chrome", "google-chrome"]), "");
    }

    function test_icon_override_rejects_malformed_input(): void {
        compare(DockModel.iconOverride(null), "");
        compare(DockModel.iconOverride(undefined), "");
        compare(DockModel.iconOverride([]), "");
        compare(DockModel.iconOverride("obsidian"), "");
        compare(DockModel.iconOverride([null, 42, {}, "toString", "__proto__"]), "");
    }

    function test_palette_reads_generated_theme_file(): void {
        const text = 'return {\n    mode = "light",\n    accent = "5DE5D5",\n    text = "e2e8f0",\n}';
        const palette = DockModel.parsePalette(text);
        compare(palette.mode, "light");
        compare(palette.accent, "#5de5d5");
        compare(palette.text, "#e2e8f0");
        compare(palette.surface, DockModel.DEFAULT_PALETTE.surface);
    }

    function test_palette_ignores_malformed_values(): void {
        const palette = DockModel.parsePalette('accent = "zzz", text_dim = "12345", mode = "neon"');
        compare(palette.accent, DockModel.DEFAULT_PALETTE.accent);
        compare(palette.text_dim, DockModel.DEFAULT_PALETTE.text_dim);
        compare(palette.mode, "dark");
        compare(DockModel.parsePalette(null).accent, DockModel.DEFAULT_PALETTE.accent);
    }

    function test_accent_light_is_not_mistaken_for_accent(): void {
        const palette = DockModel.parsePalette('accent_light = "ffffff"');
        compare(palette.accent, DockModel.DEFAULT_PALETTE.accent);
        compare(palette.accent_light, "#ffffff");
    }

    // ---- which screen ----------------------------------------------

    function test_dock_goes_on_the_first_preferred_connected_screen(): void {
        compare(DockModel.dockScreen(["DP-1", "DP-2"], ["DP-2", "DP-1"]), "DP-2");
        compare(DockModel.dockScreen(["DP-1", "DP-2"], ["HDMI-A-1", "DP-1"]), "DP-1");
    }

    function test_dock_falls_back_to_the_first_screen(): void {
        compare(DockModel.dockScreen(["DP-1", "DP-2"], ["", "gone"]), "DP-1");
        compare(DockModel.dockScreen(["DP-1"], null), "DP-1");
        compare(DockModel.dockScreen([null, "", "eDP-1"], []), "eDP-1");
    }

    function test_no_screens_means_no_dock_screen(): void {
        compare(DockModel.dockScreen([], ["DP-2"]), "");
        compare(DockModel.dockScreen(null, ["DP-2"]), "");
        compare(DockModel.dockScreen(undefined, undefined), "");
    }
}
