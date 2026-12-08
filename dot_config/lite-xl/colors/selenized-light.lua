-- Selenized Light palette (jan-warchol/selenized).
local style = require "core.style"
local common = require "core.common"

style.background = { common.color "#fbf3db" }
style.background2 = { common.color "#ece3cc" }
style.background3 = { common.color "#d5cdb6" }
style.text = { common.color "#53676d" }
style.caret = { common.color "#0072d4" }
style.accent = { common.color "#0072d4" }
style.dim = { common.color "#909995" }
style.divider = { common.color "#d5cdb6" }
style.selection = { common.color "#d5cdb690" }
style.line_number = { common.color "#909995" }
style.line_number2 = { common.color "#3a4d53" }
style.line_highlight = { common.color "#ece3cc90" }
style.scrollbar = { common.color "#d5cdb680" }
style.scrollbar2 = { common.color "#909995b0" }

style.syntax["normal"] = { common.color "#53676d" }
style.syntax["symbol"] = { common.color "#53676d" }
style.syntax["comment"] = { common.color "#909995" }
style.syntax["keyword"] = { common.color "#8762c6" }
style.syntax["keyword2"] = { common.color "#ad8900" }
style.syntax["number"] = { common.color "#c25d1e" }
style.syntax["literal"] = { common.color "#c25d1e" }
style.syntax["string"] = { common.color "#489100" }
style.syntax["operator"] = { common.color "#6f7f83" }
style.syntax["function"] = { common.color "#0072d4" }

style.linter_warning = { common.color "#c25d1e" }
style.bracketmatch_color = { common.color "#0072d4" }
style.guide = { common.color "#d5cdb660" }
style.guide_width = 1
