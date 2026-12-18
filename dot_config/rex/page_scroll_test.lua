-- Offline contracts for Rex page-key routing. Run: lua page_scroll_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local page = require("page_scroll")

local checks, failures = 0, 0
local function equal(label, got, want)
  checks = checks + 1
  if got ~= want then
    failures = failures + 1
    io.write(("FAIL  %s: got %s, want %s\n"):format(label, tostring(got), tostring(want)))
  end
end

-- plan
equal("zsh PageUp scrolls up half a screen", page.plan("zsh", 34, -1), -17)
equal("zsh PageDown scrolls down half a screen", page.plan("zsh", 34, 1), 17)
equal("odd rows round down", page.plan("bash", 35, -1), -17)
equal("login shell argv0 counts as the shell", page.plan("-zsh", 40, 1), 20)
equal("Codex scrolls the terminal", page.plan("codex", 34, -1), -17)
equal("Claude Code keeps the key", page.plan("claude", 34, -1), nil)
equal("agy keeps the key", page.plan("agy", 34, -1), nil)
equal("a pager keeps the key", page.plan("less", 34, 1), nil)
equal("an unresolved pty proxy keeps the key", page.plan("lig", 34, 1), nil)
equal("a name merely containing a shell keeps the key", page.plan("zshx", 34, 1), nil)
equal("unknown foreground keeps the key", page.plan(nil, 34, 1), nil)
equal("non-string foreground keeps the key", page.plan({}, 34, 1), nil)
equal("tiny pane still scrolls one line", page.plan("zsh", 1, -1), -1)
equal("missing size still scrolls one line", page.plan("zsh", nil, 1), 1)
equal("malformed size still scrolls one line", page.plan("zsh", "lots", 1), 1)
equal("huge pane scrolls half", page.plan("fish", 1e6, 1), 500000)
equal("bad direction keeps the key", page.plan("zsh", 34, 0), nil)

-- is_pty_proxy
equal("lig is a pty proxy", page.is_pty_proxy("lig"), true)
equal("zsh is not a pty proxy", page.is_pty_proxy("zsh"), false)
equal("nil is not a pty proxy", page.is_pty_proxy(nil), false)

-- tpgid_from_stat (field 8 of /proc/<pid>/stat)
equal("reads tpgid",
  page.tpgid_from_stat("541167 (zsh) S 541143 541167 541167 34817 541503 4194304 0"), 541503)
equal("command names with spaces and parens",
  page.tpgid_from_stat("9 (a) b (c)) S 1 9 9 34817 777 0"), 777)
equal("no controlling terminal gives nil",
  page.tpgid_from_stat("9 (zsh) S 1 9 9 0 -1 0"), nil)
equal("truncated stat gives nil", page.tpgid_from_stat("9 (zsh) S 1"), nil)
equal("garbage gives nil", page.tpgid_from_stat("not a stat line"), nil)
equal("empty gives nil", page.tpgid_from_stat(""), nil)
equal("nil gives nil", page.tpgid_from_stat(nil), nil)

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
