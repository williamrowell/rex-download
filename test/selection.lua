-- Unit checks for turning copied terminal text into a path.
--   rex do test/selection.lua
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/test/") or "."
package.path = here .. "/?.lua;" .. package.path
local dl = require("download").setup{ key = false, selection_key = false }

local cases = {
  { "report.pdf", "report.pdf" },
  { "  report.pdf  \n", "report.pdf" },
  { "'my file.txt'", "my file.txt" },
  { '"my file.txt"', "my file.txt" },
  { "`a.log`", "a.log" },
  { "src/main.go:42:7", "src/main.go" },
  { "src/main.go:42:", "src/main.go" },
  { "src/main.go:42", "src/main.go" },
  { "file://host/home/me/x.tar.gz", "/home/me/x.tar.gz" },
  { "first.txt\nsecond.txt", "first.txt" },
  { "~/Downloads/x", "~/Downloads/x" },
  { "", nil },
  { "   \n", nil },
  { string.rep("a", 5000), nil },
}
local failed = 0
for _, c in ipairs(cases) do
  local got = dl.clean_selection(c[1])
  if got ~= c[2] then
    failed = failed + 1
    print(("FAIL %q -> %q, want %q"):format(c[1], tostring(got), tostring(c[2])))
  end
end
print(failed == 0 and ("all %d passed"):format(#cases) or (failed .. " failed"))
if failed > 0 then rex.stop(1) end
