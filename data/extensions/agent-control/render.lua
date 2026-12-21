-- Keep compositing in Aseprite so layer order, groups, blending, cel
-- positions, frame palettes and transparency match the editor.
local structure = require "structure"
local animation = require "animation"
local duration = require("timing").duration
local colors = require "colors"
local render = {}

local function composite(sprite, frame, area)
  area = area or sprite.bounds
  local image = Image(area.width, area.height, ColorMode.RGB)
  if frame <= #sprite.frames then image:drawSprite(sprite, frame, Point(-area.x, -area.y)) end
  return image
end

local function affectsFrame(plan, frame)
  if plan.steps or plan.paletteEdits then return true end
  for _, edit in ipairs(plan.fields) do
    if edit.key ~= "name" then return true end
  end
  for _, edit in pairs(plan.images) do
    if edit.allLinks or edit.frame == frame then return true end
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

render.composite = composite
render.duration = duration

-- Both preview copies and export documents activate a new tab. Always
-- restore the editor, including when a setter or an encoder fails.
function render.temporary(create, inspect)
  local sprite, layer, activeFrame, range = app.sprite, app.layer, app.frame, app.range
  local copy = create()
  local ok, result = pcall(inspect, copy)
  copy:close()
  if app.sprite ~= sprite then app.sprite = sprite end
  if app.layer ~= layer then app.layer = layer end
  if app.frame ~= activeFrame then app.frame = activeFrame end
  restoreRange(range)
  if not ok then error(result, 0) end
  return result
end

-- Only used on a disposable sprite. Keep the selected group's children
-- as drawn and restore siblings before processing the next layer.
function render.isolate(sprite,layer,reveal)
  local changed = {}
  while layer and layer ~= sprite do
    if not reveal then
      assert(layer.isVisible and layer.opacity ~= 0,"Alignment target is hidden")
    end
    local parent = layer.parent
    for _,sibling in ipairs(parent.layers) do
      local visible = sibling == layer
      if sibling.isVisible ~= visible then
        changed[#changed+1] = sibling
        sibling.isVisible = visible
      end
    end
    layer = parent
  end
  return function()
    for _,item in ipairs(changed) do item.isVisible = not item.isVisible end
  end
end

local function proposed(sprite, plan, frame, inspect)
  return render.temporary(function() return Sprite(sprite) end, function(copy)
    local function target(source)
      if source == sprite then return copy end
      return target(source.parent).layers[source.stackIndex]
    end

    colors.apply(plan, copy)
    for _, edit in ipairs(plan.fields) do
      target(edit.layer)[edit.key] = edit.after
    end
    for _, edit in pairs(plan.images) do
      if not frame or plan.steps or plan.shrunkSize or edit.allLinks or edit.frame == frame then
        edit.write(target(edit.layer):cel(edit.frame))
      end
    end
    if plan.steps then structure.replay(plan, copy) end
    colors.checkIndices(plan, copy)
    if inspect then return inspect(copy) end
  end)
end

function render.inspect(sprite, plan, inspect)
  if not plan then return inspect(sprite) end
  return proposed(sprite, plan, nil, inspect)
end

function render.check(plan)
  proposed(plan.sprite, plan)
end

function render.frame(sprite, plan, frame, options)
  frame = math.tointeger(frame or app.frame.frameNumber)
  local count = #sprite.frames
  local palette = options.mode == "palette"
  local function captureFrame(target)
    if palette then return colors.capture(target,frame) end
    return composite(target,frame,options.region)
  end
  local live = captureFrame(sprite)
  local ms = duration(sprite, frame)
  local view = { live=live, frame=frame, duration_ms=ms, region=options.region }
  if plan then
    view.preview = live
    if affectsFrame(plan, frame) then
      view.preview = proposed(sprite, plan, frame, function(copy)
        view.duration_ms = duration(copy, frame)
        if view.duration_ms ~= ms then view.live_duration_ms = ms end
        return captureFrame(copy)
      end)
    end
  end
  -- The first replay can consolidate frames during cleanup.
  local proposedCount = plan and plan.frames or count
  view.frame_count = math.max(count, proposedCount)
  assert(frame <= view.frame_count, "Frame number is out of range")
  if count ~= proposedCount then
    view.live_frame_count, view.preview_frame_count = count, proposedCount
  end
  if palette then colors.grids(view,plan ~= nil) end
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
  return render.inspect(sprite, plan, function(target)
    return capture(target, plan and "Preview" or "Live", selected)
  end)
end

return render
