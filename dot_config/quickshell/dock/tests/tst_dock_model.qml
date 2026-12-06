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

    function test_full_bleed_round_icons_are_shrunk_others_untouched(): void {
        verify(DockModel.iconScale("google-chrome") < 1);
        verify(DockModel.iconScale("google-chrome") > 0.5);
        compare(DockModel.iconScale("obsidian"), 1);
        compare(DockModel.iconScale(""), 1);
        compare(DockModel.iconScale(null), 1);
        compare(DockModel.iconScale(undefined), 1);
        compare(DockModel.iconScale("toString"), 1);
        compare(DockModel.iconScale("__proto__"), 1);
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

    function test_files_decode_at_exactly_twice_drawn_size(): void {
        compare(DockModel.decodePixels("file:///x/icon.png", 37, 1), 74);
        compare(DockModel.decodePixels("file:///x/icon.png", 37, 2), 148);
        compare(DockModel.decodePixels("file:///x/icon.png", 37, 1.25), 93);
    }

    function test_theme_icons_decode_large(): void {
        compare(DockModel.decodePixels("image://icon/dev.shuv.rex-rune", 43, 1), 256);
        // A huge or very dense icon still gets its exact double.
        compare(DockModel.decodePixels("image://icon/x", 200, 2), 800);
        // Only the prefix counts, not the text appearing elsewhere.
        compare(DockModel.decodePixels("file:///image://icon/x.png", 37, 1), 74);
    }

    function test_decode_pixels_reject_malformed_input(): void {
        compare(DockModel.decodePixels("file:///x.png", 37, 0), 74);
        compare(DockModel.decodePixels("file:///x.png", 37, NaN), 74);
        compare(DockModel.decodePixels("file:///x.png", 37, undefined), 74);
        compare(DockModel.decodePixels("file:///x.png", NaN, 1), 0);
        compare(DockModel.decodePixels("file:///x.png", -5, 1), 0);
        compare(DockModel.decodePixels(null, 37, 1), 74);
        compare(DockModel.decodePixels(undefined, undefined, undefined), 0);
        compare(DockModel.decodePixels("image://icon/x", 0, 1), 256);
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
}
