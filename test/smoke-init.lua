-- Loads the plugin from this checkout for `rex do test/smoke-init.lua --action download_file ...`
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/test/") or "."
package.path = here .. "/?.lua;" .. package.path
require("download").setup{ key = false, selection_key = false, notify = false }
