-- rex-download: download a file from the focused terminal's machine to a
-- folder on this machine (default ~/Downloads).
-- https://github.com/williamrowell/rex-download
--
-- Install: save this file as ~/.config/rex/download.lua, then in init.lua:
--
--   require("download").setup()             -- defaults below
--   require("download").setup{
--     dir = "~/Desktop/inbox",
--     key = "alt+cmd+s",                     -- false leaves it unbound
--     selection_key = "alt+shift+cmd+s",
--     hosts = { devbox = { scp = "alice@devbox" } },
--   }
--
-- Press the key (or run "Download File…" from the palette). A picker lists the
-- terminal's working directory; Enter on a folder opens it, Enter on a file
-- asks you to confirm, then the copy runs in the background and a system
-- notification says when it's done. Type a path instead of picking to jump
-- straight to it (relative to the listed folder, or absolute, or ~/…).
--
-- Or double-click a filename in the terminal (with Copy on Selection on, or
-- then Cmd+C) and press Option+Shift+Cmd+S: the same confirmation appears for that file.
-- If the text isn't a file there, the picker opens filtered to it.
--
-- Install this in the configuration of the machine you want files to land
-- on. In Rex for Mac that's the Mac's own ~/.config/rex/init.lua: Mac actions
-- run on the Mac even when the focused session is on a remote host.

local M = {}

M.defaults = {
  dir = "~/Downloads",   -- where files land, on the machine running this config
  key = "alt+cmd+s",     -- browse and pick; false to leave it unbound
  selection_key = "alt+shift+cmd+s", -- download the copied selection; false to leave it unbound
  confirm = true,        -- ask before copying
  show_hidden = false,   -- list dotfiles in the picker
  notify = true,         -- system notification when a download finishes
  rex = nil,             -- path to the rex binary, if it can't be found
  hosts = {},            -- per-server overrides: [label] = { scp = "user@host" }
}

local T = "com.superlogical.terminal"
local HOME = os.getenv("HOME") or ""
local opts = M.defaults

-- helpers -------------------------------------------------------------------

local function expand(p)
  if p == "~" then return HOME end
  return (p:gsub("^~/", HOME .. "/"))
end

local function tilde(p)
  if HOME ~= "" and p:sub(1, #HOME + 1) == HOME .. "/" then
    return "~" .. p:sub(#HOME + 1)
  end
  return p
end

local function exists(p)
  local f = io.open(p, "r")
  if f then f:close() return true end
  return false
end

local function human(n)
  if not n then return "?" end
  local units, i = { "B", "KB", "MB", "GB", "TB" }, 1
  while n >= 1024 and i < #units do n, i = n / 1024, i + 1 end
  return (i == 1 and "%d %s" or "%.1f %s"):format(n, units[i])
end

local function basename(p) return p:match("([^/]+)/*$") or p end

local function join(dir, name)
  if name:sub(1, 1) == "/" or name:sub(1, 1) == "~" then return name end
  return (dir:gsub("/+$", "")) .. "/" .. name
end

local function parent(p)
  local up = p:gsub("/+$", ""):match("^(.*)/[^/]*$")
  return (up == nil or up == "") and "/" or up
end

-- rex cp treats * ? [ ] as patterns; escape them so a path means one file.
local function cp_escape(p) return (p:gsub("([\\%*%?%[%]])", "\\%1")) end

-- version-4 UUID for download_begin's ref (it only stats here; the ticket expires)
local function uuid()
  local t = {}
  for i = 1, 16 do t[i] = math.random(0, 255) end
  t[7] = t[7] % 16 + 64
  t[9] = t[9] % 64 + 128
  local h = {}
  for i = 1, 16 do h[i] = ("%02x"):format(t[i]) end
  local s = table.concat(h)
  return ("%s-%s-%s-%s-%s"):format(s:sub(1, 8), s:sub(9, 12), s:sub(13, 16), s:sub(17, 20), s:sub(21))
end

-- The server's PATH is minimal on macOS, so also try the app's own copy.
local rex_bin_cache
local function rex_bin()
  if rex_bin_cache then return rex_bin_cache end
  for _, bin in ipairs({ opts.rex or "rex",
    HOME .. "/.local/bin/rex",
    "/opt/homebrew/bin/rex", "/usr/local/bin/rex", "/usr/bin/rex",
    HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex" }) do
    local r = rex.exec({ bin, "version" })
    if r and r.ok then rex_bin_cache = bin; return bin end
  end
  error("download: can't find the rex binary, set setup{ rex = \"/path/to/rex\" }", 0)
end

-- Background job: copy to DEST.part, rename on success, then notify.
-- $1 dest, $2 label for messages, $3 notify (1/0), rest: copy argv (dest appended).
local JOB = [[
dest=$1 label=$2 notify=$3; shift 3
tmp="$dest.part"
if out=$("$@" "$tmp" 2>&1) && mv -f "$tmp" "$dest"; then
  msg="Saved $(basename "$dest")"
else
  rm -f "$tmp"
  msg="Failed: $label: $out"
  printf '%s %s\n' "$(date '+%F %T')" "$msg" >> "${XDG_STATE_HOME:-$HOME/.local/state}/rex-download.log" 2>/dev/null
fi
[ "$notify" = 1 ] || exit 0
if command -v osascript >/dev/null 2>&1; then
  osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "Rex Download"' -e 'end run' "$msg"
elif command -v notify-send >/dev/null 2>&1; then
  notify-send "Rex Download" "$msg"
fi
]]

-- picking ---------------------------------------------------------------------

local function call(ctx, method, args)
  args.block_id = ctx.block_id
  local r, err = rex.block.call(T, method, args)
  if r == nil then error("download: " .. method .. ": " .. tostring(err), 0) end
  return r
end

local function host_name(ctx) return ctx.server or "this machine" end

-- Returns an absolute path chosen by the person, or nil if they gave up.
local function browse(ctx, start, filter)
  local dir = start
  while true do
    local l = call(ctx, "list_dir", { path = dir, files = true })
    if l.status ~= "ok" then
      error(("download: can't list %s (%s)"):format(l.path, l.status), 0)
    end
    dir = l.path
    local dirs, files = {}, {}
    for _, e in ipairs(l.entries or {}) do
      if opts.show_hidden or e.name:sub(1, 1) ~= "." then
        table.insert(e.file and files or dirs, e)
      end
    end
    local byname = function(a, b) return a.name:lower() < b.name:lower() end
    table.sort(dirs, byname)
    table.sort(files, byname)

    local items = {}
    if dir ~= "/" then
      items[#items + 1] = { id = "d:" .. parent(dir), title = "..", icon = "folder", subtitle = tilde(parent(dir)) }
    end
    for _, e in ipairs(dirs) do
      items[#items + 1] = { id = "d:" .. join(dir, e.name), title = e.name .. "/", icon = "folder" }
    end
    for _, e in ipairs(files) do
      items[#items + 1] = { id = "f:" .. join(dir, e.name), title = e.name, icon = "document",
        detail = e.symlink and "link" or nil }
    end

    local choice, why = rex.ui.pick{
      title = ("Download from %s: %s%s"):format(host_name(ctx), tilde(dir), l.truncated and "  (truncated, type a name)" or ""),
      placeholder = "Filter, or type a path",
      value = filter,
      items = items,
      allow_other = true,
    }
    filter = nil -- only for the first listing
    if choice == nil then
      if why ~= "cancelled" then rex.log("warn", "download: picker: " .. tostring(why)) end
      return nil
    end
    if type(choice) == "table" then
      -- typed text: a folder opens, anything else is taken as a file
      local p = join(dir, choice.text)
      local probe = rex.block.call(T, "list_dir", { block_id = ctx.block_id, path = p, limit = 1 })
      if probe and probe.status == "ok" then dir = probe.path else return p end
    elseif choice:sub(1, 2) == "d:" then
      dir = choice:sub(3)
    else
      return choice:sub(3)
    end
  end
end

local function unique_dest(dir, name)
  local stem, ext = name:match("^(.+)(%.[^.]+)$")
  if not stem then stem, ext = name, "" end
  local p, n = dir .. "/" .. name, 1
  while exists(p) or exists(p .. ".part") do
    p = ("%s/%s (%d)%s"):format(dir, stem, n, ext)
    n = n + 1
  end
  return p
end

-- copying -----------------------------------------------------------------------

-- The command that copies SRC (absolute, on SERVER) to a file path given as its
-- last argument. SERVER nil means the session is on the server running this.
function M.copy_argv(server, session_id, src)
  local hostcfg = server and opts.hosts[server] or {}
  if not server then
    return { "cp", "-p", "--", src }, "cp"
  elseif hostcfg.scp then
    return { "scp", "-p", "-B", hostcfg.scp .. ":" .. src }, "scp"
  end
  local argv = { rex_bin(), "-S", server, "cp" }
  if session_id then argv[#argv + 1] = "-s"; argv[#argv + 1] = session_id end
  argv[#argv + 1] = ":" .. cp_escape(src)
  return argv, "rex cp"
end

-- The background job: copy, rename into place, notify.
function M.job(server, session_id, src, dest)
  local argv, via = M.copy_argv(server, session_id, src)
  local job = { "/bin/sh", "-c", JOB, "rex-download", dest, basename(src), opts.notify and "1" or "0" }
  for _, a in ipairs(argv) do job[#job + 1] = a end
  return job, via
end

-- the action --------------------------------------------------------------------

-- download_begin resolves a path the way the terminal would and checks it's a
-- regular file. We only use its answer (absolute path, size), not its ticket.
local function stat(ctx, path)
  return rex.block.call(T, "download_begin",
    { block_id = ctx.block_id, path = path, ref = "download:" .. uuid() })
end

-- Confirm, then start the copy. INFO is download_begin's answer.
local function fetch(ctx, args, info)
  local src = info.path

  local dir = expand(args.dir or opts.dir)
  rex.exec({ "mkdir", "-p", dir })
  local dest = unique_dest(dir, info.name)

  if opts.confirm and not args.yes then
    local ok = rex.ui.pick{
      title = ("Download %s (%s)?"):format(info.name, human(info.size)),
      confirm = "Download",
      items = {
        { id = "yes", title = "Download to " .. tilde(dest), icon = "package",
          subtitle = host_name(ctx) .. ":" .. tilde(src) },
        { id = "no", title = "Cancel" },
      },
    }
    if ok ~= "yes" then return { cancelled = true } end
  end

  local server = ctx.server
  local job, via = M.job(server, ctx.session_id, src, dest)

  if args.wait then -- scripts and tests: block until done (subject to the 30s action limit)
    local r = rex.exec(job)
    if not (r and r.ok and exists(dest)) then
      error("download: copy failed: " .. ((r and (r.stderr .. r.stdout)) or "?"), 0)
    end
  else
    local h, err = rex.exec.start(job, { detach = true, stdout = false, stderr = false })
    if not h then error("download: " .. tostring(err), 0) end
  end
  return { source = src, dest = dest, size = info.size, via = via, server = server }
end

local function run(ctx, args)
  if not ctx.block_id then error("download: no focused terminal", 0) end
  local path = args.path or browse(ctx, "")
  if not path then return { cancelled = true } end
  local info, err = stat(ctx, path)
  if not info then error("download: " .. tostring(err), 0) end
  return fetch(ctx, args, info)
end

-- selection --------------------------------------------------------------------

local READERS = { { "pbpaste" }, { "wl-paste", "-n" }, { "xclip", "-o", "-selection", "clipboard" },
  { "xsel", "-ob" } }

local function clipboard()
  for _, argv in ipairs(READERS) do
    local r = rex.exec(argv, { timeout = 2 })
    if r and r.ok then return r.stdout end
  end
end

-- Turn copied terminal text into a path: first line, trimmed, without quotes,
-- a file:// prefix, or a grep/compiler style :LINE[:COL] suffix.
function M.clean_selection(text)
  if not text or #text > 4096 then return nil end
  local line = text:match("^%s*([^\r\n]*)") or ""
  line = line:gsub("%s+$", "")
  local q = line:sub(1, 1)
  if (q == "'" or q == '"' or q == "`") and line:sub(-1) == q and #line > 1 then
    line = line:sub(2, -2)
  end
  line = line:gsub("^file://[^/]*", "")
  line = line:gsub(":%d+:%d+:?$", ""):gsub(":%d+:?$", "")
  return line ~= "" and line or nil
end

local function run_selection(ctx, args)
  if not ctx.block_id then error("download: no focused terminal", 0) end
  local path = M.clean_selection(args.path or clipboard())
  local info
  if path then info = stat(ctx, path) end
  if not info then
    -- not a file we can find: open the picker where it would have been,
    -- filtered to its name, so a near miss is one keystroke away
    local start, filter = "", path
    if path and path:find("/") then
      start, filter = path:match("^(.*)/([^/]*)$")
      if start == "" then start = "/" end
    end
    local listed = rex.block.call(T, "list_dir", { block_id = ctx.block_id, path = start, limit = 1 })
    if not (listed and listed.status == "ok") then start, filter = "", path end
    local picked = browse(ctx, start, filter)
    if not picked then return { cancelled = true } end
    local err
    info, err = stat(ctx, picked)
    if not info then error("download: " .. tostring(err), 0) end
  end
  return fetch(ctx, args, info)
end

function M.setup(user)
  opts = {}
  for k, v in pairs(M.defaults) do opts[k] = v end
  for k, v in pairs(user or {}) do opts[k] = v end
  math.randomseed(os.time())

  rex.action{
    name = "download_file",
    title = "Download File…",
    description = "Copy a file from the focused terminal's machine to " .. opts.dir,
    keywords = "fetch get copy save scp file transfer",
    category = "Files",
    args = { path = "string?", dir = "string?", yes = "boolean?", wait = "boolean?" },
    run = run,
  }
  rex.action{
    name = "download_selection",
    title = "Download Selected File",
    description = "Download the file named by the copied selection, after confirming",
    keywords = "fetch get copy save scp file transfer selection clipboard",
    category = "Files",
    args = { path = "string?", dir = "string?", yes = "boolean?", wait = "boolean?" },
    run = run_selection,
  }
  if opts.key then rex.bind(opts.key, "download_file") end
  if opts.selection_key then rex.bind(opts.selection_key, "download_selection") end
  return M
end

return M
