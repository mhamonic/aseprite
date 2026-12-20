-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

-- Exercise the panel lifecycle in batch mode with the real filesystem.
-- Drive the GUI callbacks explicitly instead of sleeping for a timer.
local fs = app.fs
local dir = "../data/extensions/agent-control/"
local folder = fs.joinPath(fs.userConfigPath, "aseprite-agent-test_" .. tostring(Uuid()):gsub("-", ""))
local marker, ready = fs.joinPath(folder, "start"), fs.joinPath(folder, "ready")
local command, timer, panel, prompted, launchPath
local env = setmetatable({
  app = { fs=fs, isUIAvailable=true, alert=function() prompted=true return 2 end },
  os = { getenv=function(key) if key == "ASEPRITE_AGENT_LAUNCH" then return launchPath end end,
         rename=os.rename },
  Timer = function(t)
    function t:start() timer = self end
    function t:stop() if timer == self then timer = nil end end
    return t
  end,
  Dialog = function(d)
    for _, name in ipairs{"label", "newrow", "entry", "canvas", "number", "button"} do
      d[name] = function() return d end
    end
    function d:show() panel = self end
    function d:close()
      panel = nil
      self.onclose()
    end
    return d
  end
}, { __index=_G })
local plugin = { newCommand=function(_, c) command=c end }
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
assert(loadfile(dir .. "plugin.lua", "t", env))()
package.path = oldPath

-- An ordinary launch only registers the menu. A batch run ignores the
-- launch environment even when the marker exists.
env.init(plugin)
assert(command.onenabled() and not timer and not panel)
command = nil
launchPath = folder
assert(fs.makeDirectory(folder))
assert(io.open(marker, "wb")):close()
env.app.isUIAvailable = false
env.init(plugin)
assert(not command and not timer)

-- A directory with queued work cannot be claimed as a fresh session.
env.app.isUIAvailable = true
local queued = fs.joinPath(folder, string.rep("a", 32) .. ".request")
assert(io.open(queued, "wb")):close()
env.init(plugin)
timer.ontick()
assert(not panel and not timer and fs.isFile(marker))
assert(os.remove(queued))

-- A successful launch consumes the marker once. Stop cleans up, and
-- trying to reopen manually still requires the Start confirmation.
env.init(plugin)
assert(not command.onenabled())
timer.ontick()
assert(panel and timer and not prompted and not command.onenabled())
assert(fs.isFile(ready) and not fs.isFile(marker))
assert(os.remove(ready))
panel:close()
assert(not timer and not fs.isDirectory(folder) and command.onenabled())
command.onclick()
assert(prompted and not panel and not timer)

-- If the launcher times out during the file-access prompt, never poll.
assert(fs.makeDirectory(folder))
assert(io.open(marker, "wb")):close()
env.os.rename = function(src, dest)
  assert(os.remove(src))
  assert(fs.removeDirectory(folder))
  return os.rename(src, dest)
end
env.init(plugin)
timer.ontick()
assert(not panel and not timer and not fs.isDirectory(folder))
env.exit(plugin)
