-- Rose Pine palette (rose-pine/palette).
local style = require "core.style"
local common = require "core.common"

style.background = { common.color "#faf4ed" }
style.background2 = { common.color "#f2e9e1" }
style.background3 = { common.color "#dfdad9" }
style.text = { common.color "#575279" }
style.caret = { common.color "#d7827e" }
style.accent = { common.color "#d7827e" }
style.dim = { common.color "#9893a5" }
style.divider = { common.color "#dfdad9" }
style.selection = { common.color "#dfdad990" }
style.line_number = { common.color "#9893a5" }
style.line_number2 = { common.color "#464261" }
style.line_highlight = { common.color "#f2e9e190" }
style.scrollbar = { common.color "#dfdad980" }
style.scrollbar2 = { common.color "#9893a5b0" }

style.syntax["normal"] = { common.color "#575279" }
style.syntax["symbol"] = { common.color "#575279" }
style.syntax["comment"] = { common.color "#9893a5" }
style.syntax["keyword"] = { common.color "#286983" }
style.syntax["keyword2"] = { common.color "#56949f" }
style.syntax["number"] = { common.color "#ea9d34" }
style.syntax["literal"] = { common.color "#d7827e" }
style.syntax["string"] = { common.color "#ea9d34" }
style.syntax["operator"] = { common.color "#797593" }
style.syntax["function"] = { common.color "#d7827e" }

style.linter_warning = { common.color "#ea9d34" }
style.bracketmatch_color = { common.color "#d7827e" }
style.guide = { common.color "#dfdad960" }
style.guide_width = 1
