-- Exercises the remote branches without a second machine.
--   rex do test/remote.lua server=unix:///run/user/$UID/rex/server.sock session=SESSION
-- "server" can be any address or host label `rex -S` accepts; the local
-- server's own socket stands in for a remote host.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/test/") or "."
package.path = here .. "/?.lua;" .. package.path
local dl = require("download").setup{ key = false, selection_key = false, notify = false, hosts = { sshbox = { scp = "alice@box" } } }

local function check(cond, msg) if not cond then error("FAIL: " .. msg, 0) end print("ok   " .. msg) end
local tmp = rex.exec({ "mktemp", "-d" }).stdout:gsub("%s+$", "")
local src = tmp .. "/we[i]rd *name?.txt"
local decoy = tmp .. "/wei rd *name?.txt"
local f = assert(io.open(src, "w")) f:write("payload\n") f:close()
f = assert(io.open(decoy, "w")) f:write("decoy\n") f:close()

-- rex cp branch, with pattern characters in the name
local dest = tmp .. "/out/got.txt"
rex.exec({ "mkdir", "-p", tmp .. "/out" })
local job, via = dl.job(rex.args.server, rex.args.session, src, dest)
check(via == "rex cp", "remote server uses rex cp")
local r = rex.exec(job)
check(r and r.ok, "rex cp job exits 0 " .. (r and r.stderr or ""))
local g = io.open(dest) local body = g and g:read("*a") if g then g:close() end
check(body == "payload\n", "copied the exact file, not a pattern match")
check(io.open(dest .. ".part") == nil, "no .part left behind")

-- failure leaves nothing
local bad = tmp .. "/out/bad.txt"
r = rex.exec((dl.job(rex.args.server, rex.args.session, tmp .. "/missing", bad)))
check(io.open(bad) == nil and io.open(bad .. ".part") == nil, "failed copy leaves no file")

-- scp override
local argv, v2 = dl.copy_argv("sshbox", "session:x", "/srv/a b.txt")
check(v2 == "scp" and argv[#argv] == "alice@box:/srv/a b.txt", "hosts[label].scp switches to scp")

rex.exec({ "rm", "-r", tmp })
print("all passed")
