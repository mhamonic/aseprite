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
  app = setmetatable({ fs=fs, isUIAvailable=true, alert=function() prompted=true return 2 end },
                     { __index=function(_, key) return app[key] end }),
  os = { getenv=function(key) if key == "ASEPRITE_AGENT_LAUNCH" then return launchPath end end,
         rename=os.rename },
  Timer = function(t)
    function t:start() self.isRunning = true timer = self end
    function t:stop()
      self.isRunning = false
      if timer == self then timer = nil end
    end
    return t
  end,
  Dialog = function(d)
    d.data, d.buttons = {}, {}
    for _, name in ipairs{"label", "newrow", "entry", "canvas", "number", "button"} do
      d[name] = function(self, t)
        if t and t.onclick then self.buttons[t.id or t.text] = t end
        if t and t.onpaint then self.paint = t.onpaint end
        return self
      end
    end
    function d:modify(t)
      if t.id == "frame" then self.data.frame = tonumber(t.text) end
      if t.id == "status" then self.data.status = t.text end
      if t.id == "details" then self.data.details = t.text end
      if self.buttons[t.id] then self.buttons[t.id].enabled = t.enabled end
    end
    function d:repaint()
      self.labels = {}
      self.paint{context={
        width=338, height=148, fillRect=function() end,
        drawImage=function(_, image) self.image = image end,
        measureText=function() return {width=50} end,
        fillText=function(_, text) self.labels[text] = true end
      }}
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

-- Review can reach a new frame even though it doesn't exist in the
-- live document. It can also show the live side of a deleted frame.
local sprite = Sprite(4,4)
local poll = timer
local function exchange(input)
  local file = assert(io.open(queued, "wb"))
  file:write(json.encode(input))
  file:close()
  poll.ontick()
  local response = queued:gsub("%.request$", ".response")
  file = assert(io.open(response, "rb"))
  local result = json.decode(file:read("a"))
  file:close()
  assert(result.ok and result.preview_id and not result.preview_image)
  assert(os.remove(response))
  assert(panel.buttons.apply.enabled)
  return result
end
local function request(program, play, frame)
  return exchange{op="run", program=program, play=play, frame=frame}
end
local staged = request("stage.newFrame()")
panel.buttons.Review.onclick()
assert(panel.buttons.next.enabled and panel.data.frame == 1)
panel.buttons.next.onclick()
assert(panel.labels["Live (no frame)"] and panel.labels.Preview and #sprite.frames == 1)
assert(not panel.buttons.next.enabled and panel.buttons.prev.enabled)
panel.buttons.Inspect.onclick()
assert(panel.data.status:find("Preview") and panel.data.status:find("2 empty"))
assert(panel.labels.Preview and panel.data.frame==2 and panel.buttons.apply.enabled)
local checked = exchange{op="inspect", checks={"empty"}, preview_id=staged.preview_id}
assert(checked.report.empty==2 and checked.report.examples.empty[2]==2)
assert(panel.buttons.apply.enabled and panel.data.frame==2 and #fs.listFiles(folder)==0)
local output = exchange{op="export", name="Test", preview_id=staged.preview_id}
assert(output.frames==2 and panel.data.status=="Exported 2 frames to Test")
assert(panel.labels.Preview and panel.data.frame==2 and panel.buttons.discard.enabled)
assert(os.remove(fs.joinPath(output.directory,output.sheet)))
assert(os.remove(fs.joinPath(output.directory,output.data)))
assert(fs.removeDirectory(output.directory))
panel.buttons.apply.onclick()
assert(#sprite.frames == 2)
request("stage.deleteFrame(2)")
panel.data.frame = 2
panel.buttons.Review.onclick()
assert(panel.labels.Live and panel.labels["Preview (no frame)"])
panel.buttons.discard.onclick()
assert(#sprite.frames == 2 and not panel.buttons.apply.enabled)
panel.buttons.Inspect.onclick()
assert(panel.data.status:find("Live") and panel.data.status:find("2 empty"))
assert(not panel.buttons.apply.enabled and #fs.listFiles(folder)==0)

-- The panel plays a local snapshot at native frame durations without
-- changing the editor's current frame or pausing mailbox polling.
sprite.frames[1].duration = 0.035
sprite.frames[2].duration = 0.14
sprite.layers[1]:cel(1).image:drawPixel(0,0,0xffffffff)
local active = app.frame
panel.buttons["Play all"].onclick()
local player = timer
assert(player ~= poll and player.isRunning and poll.isRunning)
assert(panel.data.frame == 1 and panel.image:getPixel(0,0) == 0xffffffff)
assert(math.floor(player.interval*1000) == 35)
player.ontick()
assert(panel.data.frame == 2 and panel.image:isEmpty() and math.floor(player.interval*1000) == 140)
player.ontick()
assert(panel.data.frame == 1 and app.frame == active)
panel.buttons.stopPlayback.onclick()
assert(not player.isRunning and poll.isRunning)
assert(#fs.listFiles(folder) == 0)

-- A pending animation plays the proposed image even when a different
-- frame was selected. Review interrupts playback, preserving Apply.
request([[
  stage.draw(sprite.layers[1]:cel(1), function(d) d:pixel(1,1,0xffffffff) end)
]])
panel.data.frame = 2
panel.buttons["Play all"].onclick()
assert(panel.labels.Preview and panel.image:getPixel(1,1) == 0xffffffff)
assert(sprite.layers[1]:cel(1).image:getPixel(1,1) == 0 and #app.sprites == 1)
assert(app.frame == active and player.isRunning)
panel.buttons.Review.onclick()
assert(not player.isRunning and panel.labels.Live and panel.labels.Preview)
panel.buttons.apply.onclick()
assert(sprite.layers[1]:cel(1).image:getPixel(1,1) == 0xffffffff)

-- Play the shortest tag containing the chosen frame, starting at its
-- directed endpoint. Two ping-pong passes share the turning frame.
request([[
  stage.newFrame()
  stage.newFrame()
  stage.duration(3,1001)
  stage.newTag("Outer",1,4)
  stage.newTag("Inner",2,4,{aniDir=AniDir.PING_PONG_REVERSE,repeats=2})
]])
panel.data.frame = 3
panel.buttons["Play tag"].onclick()
for _,frame in ipairs{4,3,2,3,4} do
  assert(panel.data.frame == frame and player.isRunning and panel.labels["Preview - Inner"])
  if frame == 3 then assert(math.floor(player.interval*1000) == 1001) end
  player.ontick()
end
assert(not player.isRunning and not panel.buttons.stopPlayback.enabled)
assert(#sprite.frames == 2 and #sprite.tags == 0 and #app.sprites == 1)
assert(panel.buttons.apply.enabled and #fs.listFiles(folder) == 0)
panel.buttons.discard.onclick()

-- Inspect a tiny change at the bottom right of a frame, then return
-- to a full comparison. Neither tool should export a file.
assert(not panel.buttons.focus.enabled and not panel.buttons.highlight.enabled)
request([[
  stage.newCel(app.layer,2,function(d) d:pixel(3,3,0xffffffff) end)
]])
panel.data.frame = 2
assert(panel.buttons.focus.enabled and panel.buttons.highlight.enabled)
panel.buttons.focus.onclick()
assert(panel.labels.Live and panel.labels.Preview and panel.image.width == 3)
assert(panel.data.details:find("(1,1)",1,true))
panel.buttons.highlight.onclick()
assert(panel.labels.Added and panel.labels.Removed and panel.labels.Modified and panel.labels.Mixed)
assert(panel.image:getPixel(2,2) == app.pixelColor.rgba(51,229,179))
panel.buttons.prev.onclick()
assert(panel.data.frame == 1 and panel.data.details:find("0 pixels changed"))
panel.buttons.next.onclick()
assert(panel.labels.Added and panel.data.frame == 2)
panel.buttons.Review.onclick()
assert(panel.labels.Preview and panel.image.width == 4 and #fs.listFiles(folder) == 0)
panel.buttons.discard.onclick()

-- Palette review is local even when palette changes don't affect RGB
-- artwork. Preserve the chosen view as we navigate across frames.
request("stage.palette(sprite.palettes[1],{[1]=Color(227,80,104)})")
panel.data.frame = 1
panel.buttons.Palette.onclick()
assert(panel.labels["Live palette"] and panel.labels["Preview palette"])
assert(panel.data.details:find("1 swatch changed") and #fs.listFiles(folder)==0)
panel.buttons.next.onclick()
assert(panel.labels["Preview palette"] and panel.data.frame == 2)
panel.buttons.Review.onclick()
assert(panel.labels.Preview and panel.data.details:find("0 pixels changed"))
panel.buttons.discard.onclick()
panel.buttons.Palette.onclick()
assert(panel.labels["Live palette"] and not panel.labels["Preview palette"])

-- Use the same preview to inspect a proposed selection and the artwork.
request("stage.selection(Selection(1,1,2,2))")
panel.data.frame = 1
panel.buttons.Mask.onclick()
assert(panel.labels["Live mask"] and panel.labels["Preview mask"])
assert(panel.data.details:find("4 selected") and #fs.listFiles(folder)==0)
panel.buttons.next.onclick()
assert(panel.labels["Preview mask"] and panel.data.frame==2)
panel.buttons.Review.onclick()
assert(panel.labels.Preview and panel.data.details:find("0 pixels changed"))
panel.buttons.apply.onclick()
panel.buttons.Mask.onclick()
assert(panel.labels["Live mask"] and panel.data.details:find("4 selected"))
assert(sprite.selection.bounds==Rectangle(1,1,2,2) and #fs.listFiles(folder)==0)
app.undo()

-- Automatic playback in the same run doesn't export frames. Zero
-- repeats loops until another request replaces the pending preview.
request("stage.newTag('Back',1,2,{aniDir=AniDir.REVERSE})", "tag", 1)
for _,frame in ipairs{2,1,2,1,2} do
  assert(player.isRunning and poll.isRunning and panel.data.frame == frame)
  player.ontick()
end
request("stage.newFrame()", "all")
assert(player.isRunning and panel.data.frame == 1)
player.ontick()
player.ontick()
assert(panel.data.frame == 3 and #sprite.frames == 2 and #fs.listFiles(folder) == 0)
request("return 'Replaced'")
assert(not player.isRunning and poll.isRunning)
panel.buttons.discard.onclick()

-- Invalid playback reports a short message in the panel. A stale
-- preview cannot be played or applied and closing stops both timers.
panel.buttons["Play tag"].onclick()
assert(not player.isRunning and panel.data.status == "Choose a frame inside a tag")
request("stage.duration(1,70)")
sprite.frames[1].duration = 0.12
panel.buttons["Play all"].onclick()
assert(not player.isRunning and panel.data.status == "Sprite structure or content changed")
panel.buttons.apply.onclick()
assert(sprite.frames[1].duration == 0.12 and not panel.buttons.apply.enabled)
panel.buttons["Play all"].onclick()
assert(player.isRunning and panel.data.status == "Live sprite")
panel:close()
assert(not player.isRunning and not poll.isRunning and not fs.isDirectory(folder))
assert(command.onenabled())
sprite:close()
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
