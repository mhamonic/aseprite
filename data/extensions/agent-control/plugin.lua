local newSession = require "session"
local poll = require "mailbox"
local dialog, startup

local function inspectionText(result)
  local report = result.report
  local counts = {}
  local function add(n,label,plural)
    if n and n > 0 then
      counts[#counts+1] = n .. " " .. (n == 1 and label or plural or label)
    end
  end
  if report.structure then
    add(report.structure.layers,"layer","layers")
    add(report.structure.tags,"tag","tags")
  end
  if report.loop then add(report.loop.jumps,"jump","jumps") end
  add(report.empty,"empty")
  add(report.strays,"isolated pixel","isolated pixels")
  add(report.duplicates,"duplicate","duplicates")
  add(report.alignment,"misaligned")
  add(report.unused,"unused swatch","unused swatches")
  local title = result.preview_id and "Preview" or "Live"
  return title .. "  " .. (#counts == 0 and "No findings" or table.concat(counts,", "))
end

local function paint(gc, view)
  local width, height = gc.width, gc.height
  local ink = Color{ r=231, g=232, b=236 }
  local tiles = { Color{ r=70, g=72, b=82 }, Color{ r=88, g=90, b=100 } }
  local function label(text, x, y, color)
    gc.color = color or ink
    gc:fillText(text, x - gc:measureText(text).width // 2, y)
  end
  gc.color = Color{ r=39, g=40, b=48 }
  gc:fillRect(Rectangle(0, 0, width, height))
  if not view then
    label("Select Review to inspect a frame", width // 2, height // 2 - 5)
    return
  end
  local function draw(image, x, area, title)
    local scale = math.min((area - 12) / image.width, (height - 24) / image.height)
    if scale >= 1 then scale = math.floor(scale) end
    local w = math.max(1, math.floor(image.width * scale))
    local h = math.max(1, math.floor(image.height * scale))
    if title then label(title, x + area // 2, 4) end
    local left, top = x + (area - w) // 2, 18 + (height - 22 - h) // 2
    for y = 0, h - 1, 8 do
      for dx = 0, w - 1, 8 do
        gc.color = tiles[1 + (dx // 8 + y // 8) % 2]
        gc:fillRect(Rectangle(left + dx, top + y, math.min(8, w - dx), math.min(8, h - y)))
      end
    end
    gc:drawImage(image, 0, 0, image.width, image.height, left, top, w, h)
  end
  if view.motion then
    draw(view.motion, 0, width, view.title)
  elseif view.highlight then
    draw(view.highlight, 0, width)
    for i,entry in ipairs(view.legend) do
      label(entry.label, (2*i-1)*width//(2*#view.legend), 4, entry.color)
    end
  elseif view.preview then
    local added = view.live_frame_count and view.frame > view.live_frame_count
    local removed = view.preview_frame_count and view.frame > view.preview_frame_count
    local suffix = view.palette_size and " palette" or view.showMask and " mask" or ""
    draw(view.live, 0, width // 2, added and "Live (no frame)" or "Live" .. suffix)
    draw(view.preview, width // 2, width // 2, removed and "Preview (no frame)" or "Preview" .. suffix)
  else
    draw(view.live, 0, width, view.palette_size and "Live palette" or view.showMask and "Live mask" or "Live")
  end
end

local function openPanel(directory, marker)
  local handle, close, playback = newSession(directory)
  local pending, timer, view, summary
  local player, nextFrame, playingSprite

  local function count(n)
    return n .. (n == 1 and " change" or " changes")
  end

  local function display(images)
    view = images
    local frame = view and view.frame or (app.frame and app.frame.frameNumber or 1)
    local details = ""
    if view then
      details = "of " .. view.frame_count
      if view.palette_size then
        local before = view.live_palette_size and view.live_palette_size .. " -> " or ""
        details = details .. "    " .. before .. view.palette_size .. " colors"
      elseif view.showMask then
        local before = view.live_selected_pixels and view.live_selected_pixels .. " -> " or ""
        details = details .. "    " .. before .. view.selected_pixels .. " selected"
      elseif view.live then
        details = details .. "    " .. view.live.width .. " x " .. view.live.height
        if view.region then
          details = details .. string.format(" at (%d,%d)", view.region.x, view.region.y)
        end
      end
      if view.duration_ms then
        local before = view.live_duration_ms and view.live_duration_ms .. " -> " or ""
        details = details .. "    " .. before .. view.duration_ms .. " ms"
      end
      if view.showMask and view.preview then
        details = details .. "    " .. view.selection_pixels_changed .. " toggled"
      elseif view.swatches_changed then
        details = details .. "    " .. view.swatches_changed ..
                  (view.swatches_changed == 1 and " swatch changed" or " swatches changed")
      elseif view.preview then
        details = details .. "    " .. view.pixels_changed ..
                  (view.pixels_changed == 1 and " pixel changed" or " pixels changed")
      end
    end
    dialog:modify{ id="frame", text=tostring(frame) }
    dialog:modify{ id="details", text=details }
    dialog:modify{ id="prev", enabled=frame > 1 }
    local frames = view and view.frame_count or (app.sprite and #app.sprite.frames or 0)
    dialog:modify{ id="next", enabled=frame < frames }
    dialog:repaint()
  end

  local function stopPlayback()
    player:stop()
    nextFrame, playingSprite = nil, nil
    if dialog then dialog:modify{ id="stopPlayback", enabled=false } end
  end

  local function advance()
    player:stop()
    if not dialog or app.sprite ~= playingSprite or not nextFrame then return stopPlayback() end
    local images = nextFrame()
    if not images then return stopPlayback() end
    display(images)
    player.interval = (images.duration_ms+0.01)/1000
    player:start()
  end

  local function startPlayback(clip)
    playingSprite, nextFrame = app.sprite, clip
    dialog:modify{ id="stopPlayback", enabled=true }
    advance()
  end

  local function show(result, id, images)
    if not result or not dialog then return end
    stopPlayback()
    pending = id
    if not id then summary = nil end
    if result.changes then summary = count(result.changes) .. "  " .. result.summary end
    local text
    if not result.ok then
      text = result.error
    elseif result.report then
      text = inspectionText(result)
      if result.changes then
        text = summary .. "  " .. text
      else
        images = view
      end
    elseif result.manifest then
      text = "Exported " .. result.assets .. (result.assets == 1 and " asset" or " assets") ..
             " to " .. app.fs.fileName(result.directory)
      images = view
    elseif result.sheet or result.gif then
      text = "Exported " .. result.frames .. (result.frames == 1 and " frame" or " frames") ..
             " to " .. app.fs.fileName(result.directory)
      images = view
    elseif result.preview_id then
      text = summary
    elseif images then
      text = id and "Live sprite. Select Review to see pending changes." or "Live sprite"
    elseif result.discarded then
      text = "Preview discarded"
    else
      text = "Applied " .. count(result.applied)
    end
    dialog:modify{ id="status", text=text:gsub("%c", " ") }
    dialog:modify{ id="apply", enabled=id ~= nil }
    dialog:modify{ id="discard", enabled=id ~= nil }
    dialog:modify{ id="focus", enabled=id ~= nil }
    dialog:modify{ id="highlight", enabled=id ~= nil }
    if images and images.playback then
      startPlayback(images.playback)
    else
      display(images)
    end
  end

  local function play(selected)
    stopPlayback()
    local clip, err = playback(selected)
    if not clip then return show({ok=false, error=err}, pending) end
    dialog:modify{ id="status", text=(summary or "Live sprite"):gsub("%c", " ") }
    startPlayback(clip)
  end

  local function review(offset, focus)
    local frame = dialog.data.frame + offset
    if offset ~= 0 and view then
      focus = view.palette_size and "palette" or view.showMask and "mask" or view.focus
    end
    local request = {op="render", frame=frame, preview_id=pending}
    if focus == "palette" or focus == "mask" then
      request.view = focus
      if focus == "mask" then request.max_size = 309 end
    elseif focus then
      request.region, request.padding = "changes", 2
      -- Project even isolated differences into the visible canvas.
      if focus == "diff" then request.view, request.max_size = "diff", 124 end
    end
    show(handle(json.encode(request), true))
    if view then view.focus = focus end
  end

  local function finish(op)
    if pending then
      show(handle(json.encode{ op=op, preview_id=pending }))
    end
  end

  local function tick()
    -- Aseprite's permission prompts can run a nested UI event loop.
    timer:stop()
    local ok, result, id, images = pcall(poll, directory, handle)
    if not dialog then return end
    if ok then
      show(result, id, images)
      timer:start()
    else
      dialog:close()
      app.alert("Agent Control stopped. " .. tostring(result))
    end
  end

  timer = Timer{ interval=0.2, ontick=tick }
  player = Timer{ ontick=advance }
  dialog = Dialog{
    title="Agent Control",
    onclose=function()
      timer:stop()
      dialog = nil
      stopPlayback()
      close()
      if app.fs.isDirectory(directory) and #app.fs.listFiles(directory) == 0 then
        app.fs.removeDirectory(directory)
      end
    end
  }
  dialog:label{ text="Trusted Lua enabled. Close to stop the session." }
        :newrow()
        :entry{ label="Session", text=directory }
        :button{ text="Copy session path", onclick=function() app.clipboard.text = directory end }
        :newrow()
        :entry{ id="status", label="Last request", text="Waiting for a request" }
        :newrow()
        :canvas{ width=338, height=148, autoscaling=true, onpaint=function(ev) paint(ev.context, view) end }
        :newrow()
        :number{ id="frame", label="Frame", text=tostring(app.frame and app.frame.frameNumber or 1) }
        :button{ id="prev", text="<", enabled=false, onclick=function() review(-1) end }
        :button{ id="next", text=">", enabled=false, onclick=function() review(1) end }
        :button{ text="Review", onclick=function() review(0) end }
        :label{ id="details", text="" }
        :newrow()
        :button{ id="focus", text="Zoom to changes", enabled=false, onclick=function() review(0,"image") end }
        :button{ id="highlight", text="Highlight changes", enabled=false, onclick=function() review(0,"diff") end }
        :button{ text="Palette", onclick=function() review(0,"palette") end }
        :button{ text="Mask", onclick=function() review(0,"mask") end }
        :newrow()
        :button{ text="Inspect", onclick=function()
          show(handle(json.encode{op="inspect",preview_id=pending}, true))
        end }
        :button{ text="Play all", onclick=function() play() end }
        :button{ text="Play tag", onclick=function() play(dialog.data.frame) end }
        :button{ id="stopPlayback", text="Stop playback", enabled=false, onclick=stopPlayback }
        :newrow()
        :button{ id="apply", text="Apply", enabled=false, onclick=function() finish("apply") end }
        :button{ id="discard", text="Discard", enabled=false, onclick=function() finish("discard") end }
        :button{ text="Stop", onclick=function() dialog:close() end }
        :show{ wait=false }
  -- Do not poll until the launcher has handed us the session. A timeout
  -- can remove the marker while Aseprite is asking for file access.
  if marker and not os.rename(marker, app.fs.joinPath(directory, "ready")) then
    dialog:close()
    return
  end
  timer:start()
end

local function start()
  if dialog then return end
  local choice = app.alert{
    title="Start Agent Control?",
    text={
      "Anyone who can write to this session folder can run Lua in Aseprite.",
      "Direct API writes can bypass preview and Undo. Use trusted code only."
    },
    buttons={ "Start", "Cancel" }
  }
  if choice ~= 1 then return end

  local directory = app.fs.joinPath(app.fs.userConfigPath, "agent-" .. tostring(Uuid()))
  assert(app.fs.makeDirectory(directory), "Cannot create the session folder")
  openPanel(directory)
end

local function launch(directory)
  startup:stop()
  startup = nil
  if dialog or not app.fs.isDirectory(directory) then return end
  local marker = app.fs.joinPath(directory, "start")
  local files = app.fs.listFiles(directory)
  if #files ~= 1 or files[1] ~= "start" or not app.fs.isFile(marker) then return end
  openPanel(directory, marker)
end

function init(plugin)
  if app.isUIAvailable then
    plugin:newCommand{
      id="AgentControl", title="Agent Control...", group="file_scripts",
      onclick=start, onenabled=function() return dialog == nil and startup == nil end
    }
    local directory = os.getenv("ASEPRITE_AGENT_LAUNCH")
    if directory and app.fs.fileName(directory):match("^aseprite%-agent%-[%w_]+$") then
      -- Let Aseprite finish opening any sprite passed on the command line.
      startup = Timer{ interval=0.1, ontick=function() launch(directory) end }
      startup:start()
    end
  end
end

function exit(plugin)
  if startup then startup:stop() end
  if dialog then dialog:close() end
end
