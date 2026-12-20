-- Keep compositing in Aseprite so layer order, groups, blending, cel
-- positions, frame palettes and transparency match the editor.
local structure = require "structure"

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

local function proposed(sprite, plan, frame)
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
      if plan.steps or edit.frame == frame then edit.write(target(edit.layer):cel(edit.frame)) end
    end
    if plan.steps then structure.replay(plan, copy) end
    if frame then return composite(copy, frame) end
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

return function(sprite, plan, frame, checkOnly)
  if checkOnly then return proposed(sprite, plan, nil) end
  frame = math.tointeger(frame or app.frame.frameNumber)
  local count = #sprite.frames
  local proposedCount = plan and plan.frames or count
  local slots = math.max(count, proposedCount)
  assert(frame <= slots, "Frame number is out of range")
  local live = composite(sprite, frame)
  local view = { live=live, frame=frame, frame_count=slots }
  if count ~= proposedCount then
    view.live_frame_count, view.preview_frame_count = count, proposedCount
  end
  if plan then
    view.preview = affectsFrame(plan, frame) and proposed(sprite, plan, frame) or live
    view.pixels_changed = differences(live, view.preview)
  end
  return view
end
