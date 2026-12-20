-- Keep compositing in Aseprite so layer order, groups, blending, cel
-- positions, frame palettes and transparency match the editor.
local structure = require "structure"
local animation = require "animation"
local render = {}

local function composite(sprite, frame)
  local image = Image(sprite.width, sprite.height, ColorMode.RGB)
  if frame <= #sprite.frames then image:drawSprite(sprite, frame) end
  return image
end

local function affectsFrame(plan, frame)
  if plan.steps then return true end
  for _, edit in ipairs(plan.fields) do
    if edit.key ~= "name" then return true end
  end
  for _, edit in pairs(plan.images) do
    if edit.frame == frame then return true end
  end
  return false
end

local function list(items)
  local result = {}
  for i, item in ipairs(items) do result[i] = item end
  return result
end

local function restoreRange(range)
  -- Switching tabs can clear the timeline selection in the GUI. Set the
  -- primary axis last, since that determines the range type in Aseprite.
  if not range.isEmpty and app.range.isEmpty then
    local layers, frames = list(range.layers), list(range.frames)
    if range.type == RangeType.LAYERS then
      if #frames > 0 then app.range.frames = frames end
      app.range.layers = layers
    else
      if #layers > 0 then app.range.layers = layers end
      app.range.frames = frames
    end
  end
  if #range.colors > 0 then app.range.colors = range.colors end
  if #range.tiles > 0 then app.range.tiles = range.tiles end
  if #range.slices > 0 then app.range.slices = range.slices end
end

local function duration(sprite, frame)
  if frame <= #sprite.frames then return math.floor(sprite.frames[frame].duration * 1000 + 0.5) end
end

local function proposed(sprite, plan, frame, inspect)
  local layer, activeFrame, range = app.layer, app.frame, app.range
  local copy = Sprite(sprite)
  local function target(source)
    if source == sprite then return copy end
    return target(source.parent).layers[source.stackIndex]
  end

  local ok, image = pcall(function()
    for _, edit in ipairs(plan.fields) do
      if edit.key ~= "name" then target(edit.layer)[edit.key] = edit.after end
    end
    for _, edit in pairs(plan.images) do
      if not frame or plan.steps or edit.frame == frame then
        edit.write(target(edit.layer):cel(edit.frame))
      end
    end
    if plan.steps then structure.replay(plan, copy) end
    if inspect then return inspect(copy) end
  end)
  -- Sprite(sprite) activates a temporary document. Close it even when
  -- a setter or the renderer fails, before making any file-access requests.
  copy:close()
  if app.sprite ~= sprite then app.sprite = sprite end
  if app.layer ~= layer then app.layer = layer end
  if app.frame ~= activeFrame then app.frame = activeFrame end
  restoreRange(range)
  if not ok then error(image, 0) end
  return image
end

local function differences(a, b)
  if a == b or a:isEqual(b) then return 0 end
  local left, right = a.bytes, b.bytes
  local stride, width = a.rowStride, a.width * 4
  local changed = 0
  for y = 0, a.height - 1 do
    local start = y * stride + 1
    local last = start + width - 1
    if left:sub(start, last) ~= right:sub(start, last) then
      for pos = start, last, 4 do
        if string.unpack("I4", left, pos) ~= string.unpack("I4", right, pos) then
          changed = changed + 1
        end
      end
    end
  end
  return changed
end

function render.check(plan)
  proposed(plan.sprite, plan)
end

function render.frame(sprite, plan, frame)
  frame = math.tointeger(frame or app.frame.frameNumber)
  local count = #sprite.frames
  local proposedCount = plan and plan.frames or count
  local slots = math.max(count, proposedCount)
  assert(frame <= slots, "Frame number is out of range")
  local live = composite(sprite, frame)
  local ms = duration(sprite, frame)
  local view = { live=live, frame=frame, frame_count=slots, duration_ms=ms }
  if count ~= proposedCount then
    view.live_frame_count, view.preview_frame_count = count, proposedCount
  end
  if plan then
    view.preview = live
    if affectsFrame(plan, frame) then
      view.preview = proposed(sprite, plan, frame, function(copy)
        view.duration_ms = duration(copy, frame)
        if view.duration_ms ~= ms then view.live_duration_ms = ms end
        return composite(copy, frame)
      end)
    end
    view.pixels_changed = differences(live, view.preview)
  end
  return view
end

-- Composite once per frame. Keep only panel-sized images, reducing
-- resolution further for long clips to target 32 MiB of RGBA pixels.
local function capture(sprite, title, selected)
  local first, last, name, advance = animation.sequence(sprite, selected)
  if name then title = title .. " - " .. name end
  local views, count = {}, #sprite.frames
  local w, h = sprite.width, sprite.height
  local scale = math.min(1, 326/w, 126/h, math.sqrt(8388608/(w*h*(last-first+1))))
  for i=first,last do
    local image = composite(sprite, i)
    if scale < 1 then
      image:resize(math.max(1, math.floor(w*scale)), math.max(1, math.floor(h*scale)))
    end
    views[i] = {motion=image, title=title, frame=i, frame_count=count, duration_ms=duration(sprite,i)}
  end
  return function()
    return views[advance()]
  end
end

function render.playback(sprite, plan, selected)
  if not plan then return capture(sprite, "Live", selected) end
  return proposed(sprite, plan, nil, function(copy) return capture(copy, "Preview", selected) end)
end

return render
