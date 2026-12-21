-- A session stores native targets, their original values, and frozen edits.
-- Apply never runs the agent's program a second time.

local renderer = require "render"
local export = require "export"
local inspection = require "inspection"
local cleanup = require "cleanup"
local alignment = require "alignment"
local sheets = require "sheets"
local feedback = require "feedback"
local draw = require "drawing"
local colors = require "colors"
local masks = require "masks"
local transform = require "transform"
local structure = require "structure"

-- Aseprite builds can round fractional values in math.tointeger().
local function isInteger(value)
  return type(value) == "number" and math.tointeger(value) == value
end

local function renderOptions(request)
  local sprite = assert(app.sprite, "Open a sprite first")
  local frame, limit, mode = request.frame, request.max_size, request.view
  assert(frame == nil or (isInteger(frame) and frame >= 1), "Frame number is out of range")
  assert(limit == nil or (isInteger(limit) and limit >= 1), "Expected a positive integer max_size")
  assert(mode == nil or mode == "image" or mode == "stats" or mode == "compare" or
         mode == "diff" or mode == "palette" or mode == "mask", "Unknown render view")
  local pending = request.op == "run" or request.preview_id ~= nil
  local sideBySide = mode == "palette" or mode == "mask"
  if mode == "compare" or (sideBySide and pending) then
    assert(not limit or limit >= 3, "Comparison requires max_size of at least 3")
  end
  local region, padding = request.region, request.padding
  assert(not sideBySide or region == nil, "Palette and mask views require the whole frame")
  local auto = region == "changes"
  if auto or (mode and mode ~= "image" and not sideBySide) then
    assert(pending, "A preview is required for comparison")
  end
  assert(padding == nil or (auto and isInteger(padding) and padding >= 0),
         "Use nonnegative integer padding with region changes")
  local options = {mode=mode, limit=limit, auto=auto, padding=padding or 0}
  if region ~= nil and not auto then
    assert(type(region) == "userdata", "Expected a region with x, y, width and height")
    local x, y, w, h = region.x, region.y, region.width, region.height
    assert(isInteger(x) and isInteger(y) and isInteger(w) and isInteger(h) and
           x >= 0 and y >= 0 and w > 0 and h > 0 and
           w <= sprite.width-x and h <= sprite.height-y, "Region must fit inside the sprite")
    options.region = {x=x, y=y, width=w, height=h}
  end
  return options
end

local function checkLayer(sprite, layer)
  assert(type(layer) == "userdata" and layer.sprite == sprite and (layer.isImage or layer.isGroup),
         "Expected a layer of the active sprite")
  local current = layer
  while current ~= sprite do
    assert(current.isEditable, "Layer or group is locked")
    current = current.parent
  end
end

local function regular(layer)
  return not layer.isTilemap and not layer.isReference and not layer.isBackground
end

local function checkRaster(layer)
  assert(regular(layer), "Expected a regular raster cel")
end

local function validate(plan)
  assert(app.sprite == plan.sprite, "Active sprite changed")
  colors.validate(plan)
  structure.validate(plan)
  masks.validate(plan)
  for _, edit in ipairs(plan.fields) do
    checkLayer(plan.sprite, edit.layer)
    assert(edit.layer[edit.key] == edit.before and
           (edit.key ~= "opacity" or not edit.layer.isBackground),
           "Layer " .. edit.key .. " changed")
  end

  if not next(plan.images) then return end
  -- Only a sprite-wide remap targets all links. The structural snapshot
  -- guards their identities as well as newly added or removed links.
  local seen = {}
  for _, cel in ipairs(plan.sprite.cels) do
    local image = cel.image
    local edit = plan.images[image.id]
    if edit then
      assert(edit.allLinks or not seen[image.id], "Linked cel images are unsupported")
      checkLayer(plan.sprite, cel.layer)
      checkRaster(cel.layer)
      assert(cel.position == edit.position and cel.layer == edit.layer, "Cel or pixels changed")
      if not edit.allLinks or cel == edit.cel then
        assert(cel == edit.cel and cel.frameNumber == edit.frame and
               image.spec == edit.spec and image.bytes == edit.before, "Cel or pixels changed")
        seen[image.id] = true
      end
    end
  end
  for id in pairs(plan.images) do
    assert(seen[id], "Cel image was removed or replaced")
  end
end

local function preview(request)
  local sprite = assert(app.sprite, "Open a sprite first")
  assert(type(request.program) == "string" and #request.program <= 16384,
         "Expected a Lua program of at most 16 KiB")
  local args = request.args
  assert(args == nil or (type(args) == "userdata" and tostring(args):sub(1, 1) == "{"),
         "Expected an args object")

  local plan = { sprite=sprite, fields={}, images={}, changes=0, originals={} }
  -- A single cel may supply several masks and then receive an image edit.
  -- Keep just one pixel snapshot per native image, including linked cels.
  function plan.snapshot(image)
    local id = image.id
    if not plan.originals[id] then plan.originals[id] = image.bytes end
    return plan.originals[id]
  end
  local stage = {}
  local staged = {}
  local running = true

  function stage.layer(layer, patch)
    assert(running, "Preview finished")
    checkLayer(sprite, layer)
    assert(type(patch) == "table", "Expected a layer patch")
    for key, value in pairs(patch) do
      if key == "name" then
        assert(type(value) == "string" and not value:find("%z"), "Invalid layer name")
      elseif key == "opacity" then
        assert(layer.opacity ~= nil and isInteger(value) and
               value >= 0 and value <= 255 and not layer.isBackground,
               "Expected opacity 0..255 on a non-background layer")
      elseif key == "isVisible" then
        assert(type(value) == "boolean", "Expected boolean isVisible")
      else
        error("Unsupported layer property")
      end
      local identity = layer.id .. "/" .. key
      assert(not staged[identity], "Duplicate layer property")
      staged[identity] = true
      if layer[key] ~= value then
        table.insert(plan.fields, { layer=layer, key=key, before=layer[key], after=value })
        plan.changes = plan.changes + 1
      end
    end
  end

  local function checkCel(cel)
    assert(running, "Preview finished")
    assert(cel, "Select an existing raster cel")
    checkLayer(sprite, cel.layer)
    checkRaster(cel.layer)
  end

  -- Native objects stay live. Raster helpers read a detached working
  -- image in canvas coordinates and keep the first snapshot for Apply.
  function plan.current(cel)
    local edit = plan.images[cel.image.id]
    return edit and edit.after or cel
  end

  local function storeImage(cel, frozen, position, allLinks)
    local image = cel.image
    local previous = plan.images[image.id]
    local moved = position ~= cel.position
    if not moved and image:isEqual(frozen) then
      if previous then
        plan.images[image.id] = nil
        plan.changes = plan.changes-1
      end
      return
    end
    -- A single-cel edit must never acquire permission to modify other
    -- links just because a later whole-sprite remap touches it.
    local shared = allLinks and (not previous or previous.allLinks)
    plan.images[image.id] = {
      cel=cel, layer=cel.layer, frame=cel.frameNumber, position=cel.position,
      spec=image.spec, before=plan.snapshot(image), allLinks=shared,
      after={sprite=sprite,layer=cel.layer,frameNumber=cel.frameNumber,image=frozen,
             position=position,bounds=Rectangle(position.x,position.y,frozen.width,frozen.height)},
      write=function(target)
        target.image = frozen
        if moved then target.position = position end
      end
    }
    if not previous then plan.changes = plan.changes + 1 end
  end

  function stage.copy(cel)
    checkCel(cel)
    local current = plan.current(cel)
    return current.image:clone(),Point(current.position.x,current.position.y)
  end

  function stage.image(cel, replacement)
    checkCel(cel)
    local current = plan.current(cel)
    local image = current.image
    -- Aseprite's Image:clone() need not preserve the original color space.
    assert(image.width == replacement.width and image.height == replacement.height and
           image.colorMode == replacement.colorMode and
           image.spec.transparentColor == replacement.spec.transparentColor,
           "Image size, mode and transparent color must match the cel")
    storeImage(cel,replacement:clone(),current.position)
  end

  local function active() return running end
  local selection = masks.install(stage, plan, active, regular)

  local function paintCel(cel, paint)
    assert(type(paint) == "function", "Expected a drawing callback")
    return draw(cel, selection(), paint)
  end

  function stage.draw(cel, paint)
    checkCel(cel)
    local current = plan.current(cel)
    local pending = plan.images[cel.image.id]
    local replacement, position = paintCel(current, paint)
    checkCel(cel)
    assert(plan.images[cel.image.id] == pending, "Overlapping edits inside a drawing callback")
    -- A program can keep the drawing callback after it returns.
    storeImage(cel,replacement:clone(),position)
  end

  function stage.transform(cel, options)
    checkCel(cel)
    local n, image, pos = transform.single(stage,cel,options,plan.current(cel))
    if image then storeImage(cel,image,pos) end
    return n
  end

  colors.install(stage, plan, active, selection, regular, checkCel, storeImage)
  local queue, layerKey = structure.install(stage, plan, paintCel, checkLayer, checkRaster,
                                            active, selection)
  sheets.install(stage, plan, queue, active)
  alignment.install(stage, plan, queue, layerKey)
  cleanup.install(stage, plan, queue, selection)

  -- Trusted code has the native API. The environment separates request
  -- variables only. Direct native writes can bypass staging and Undo.
  local env = setmetatable({ args=args or {}, sprite=sprite, stage=stage }, { __index=_G })
  local program = assert(load(request.program, "=agent", "t", env))
  local summary = program()
  running = false
  if summary == nil then summary = "" end
  assert(type(summary) == "string" and #summary <= 512 and utf8.len(summary) and
         not summary:find("%z"), "Return a UTF-8 summary of at most 512 bytes")
  validate(plan)
  plan.id = tostring(Uuid())
  plan.summary = summary
  return plan
end

local function apply(plan)
  assert(app.sprite == plan.sprite, "Active sprite changed")
  if plan.changes == 0 then return end
  app.transaction("Apply agent preview", function()
    validate(plan)
    colors.apply(plan, plan.sprite)
    for _, edit in ipairs(plan.fields) do
      edit.layer[edit.key] = edit.after
    end
    for _, edit in pairs(plan.images) do
      edit.write(edit.cel)
    end
    if plan.steps then structure.replay(plan, plan.sprite) end
    colors.checkIndices(plan, plan.sprite)
    masks.apply(plan)
  end)
end

return function(directory)
  local pending
  local files = {}

  local function removeFile(key)
    local path = files[key]
    if path and app.fs.isFile(path) then assert(os.remove(path)) end
    files[key] = nil
  end

  local function close()
    pending = nil
    removeFile("image")
    removeFile("preview_image")
  end

  local function render(request, options, plan, panelOnly)
    local sprite = assert(app.sprite, "Open a sprite first")
    local view = renderer.frame(sprite, plan, request.frame, options)
    if options.mode == "mask" or (options.mode == "stats" and plan.newSelection) then
      masks.review(view,sprite,plan)
    end
    local image = feedback.prepare(view, options)
    local result = {
      ok=true, width=image and image.width, height=image and image.height,
      frame=view.frame, frame_count=view.frame_count, pixels_changed=view.pixels_changed,
      duration_ms=view.duration_ms, live_duration_ms=view.live_duration_ms, region=view.region,
      changed_bounds=view.changed_bounds, added=view.added, removed=view.removed, modified=view.modified
    }
    if view.preview_frame_count then
      result.live_frame_count = view.live_frame_count
      result.preview_frame_count = view.preview_frame_count
    end
    if view.palette_size then
      result.palette_size, result.palette_columns = view.palette_size, view.palette_columns
      result.live_palette_size, result.swatches_changed = view.live_palette_size, view.swatches_changed
    end
    if view.selected_pixels then
      result.selected_pixels = view.selected_pixels
      result.live_selected_pixels = view.live_selected_pixels
      result.selection_pixels_changed = view.selection_pixels_changed
      result.selection_bounds = view.selection_bounds
    end
    if plan then result.preview_id = plan.id end
    if image and directory and not panelOnly then
      local key = plan and "preview_image" or "image"
      local path = app.fs.joinPath(directory, tostring(Uuid()) .. ".png")
      removeFile(key)
      files[key] = path
      assert(image:saveAs(path), "Could not save the rendered PNG")
      result[key] = path
    end
    return result, view
  end

  local function dispatch(input, panelOnly)
    assert(#input <= 65536, "Request exceeds 64 KiB")
    local request = json.decode(input)
    if request.op == "run" then pending = nil end
    local options
    if request.op == "render" or (request.op == "run" and request.render) then
      options = renderOptions(request)
    end
    if request.op == "run" then
      assert(request.render == nil or type(request.render) == "boolean", "Expected boolean render")
      assert(request.play == nil or request.play == "all" or request.play == "tag",
             "Expected play to be all or tag")
      local inspect = request.inspect and inspection.prepare(request.inspect, true)
      local plan = preview(request)
      local result, view = { ok=true, preview_id=plan.id }
      local report
      if inspect then report = renderer.inspect(plan.sprite, plan, inspect) end
      local clip
      if request.play then
        local selected
        if request.play == "tag" then
          selected = request.frame
          if selected == nil then selected = app.frame.frameNumber end
        end
        clip = renderer.playback(plan.sprite, plan, selected)
      end
      if request.render then
        result, view = render(request, options, plan, panelOnly)
      elseif (plan.steps or plan.shrunkSize) and not clip and not report then
        -- Even summary-only structural previews must detect collisions
        -- and invalid combinations of edits before issuing a preview ID.
        renderer.check(plan)
      end
      result.report, result.cleanup = report, plan.cleanup
      -- The clip stays with the panel. Only result crosses the mailbox.
      if clip then
        view = view or {}
        view.playback = clip
      end
      pending = plan
      if plan.summary == "" then
        local parts = {}
        if plan.importFrames then parts[#parts+1] = sheets.summary(plan) end
        if plan.alignment then parts[#parts+1] = alignment.summary(plan.alignment) end
        if plan.retimeSummary then parts[#parts+1] = plan.retimeSummary end
        if plan.cleanup then parts[#parts+1] = cleanup.summary(plan.cleanup) end
        plan.summary = table.concat(parts,". ")
      end
      result.summary, result.changes = plan.summary, plan.changes
      return result, view
    end
    if request.op == "render" or request.op == "export" or request.op == "inspect" then
      local plan
      if request.preview_id ~= nil then
        assert(pending and pending.id == request.preview_id, "Unknown or expired preview")
        validate(pending)
        plan = pending
      end
      local sprite = assert(app.sprite, "Open a sprite first")
      if request.op == "inspect" then
        local report = renderer.inspect(sprite, plan, inspection.prepare(request))
        return {ok=true, report=report, preview_id=request.preview_id}
      elseif request.op == "export" then
        return export(request, directory, sprite, plan)
      end
      return render(request, options, plan, panelOnly)
    end
    assert(request.op == "apply" or request.op == "discard", "Unknown operation")
    assert(pending and pending.id == request.preview_id, "Unknown or expired preview")
    local plan = pending
    pending = nil
    if request.op == "discard" then return { ok=true, discarded=true } end
    apply(plan)
    return { ok=true, applied=plan.changes }
  end

  local function message(err)
    local text = tostring(err):gsub("^.-%.lua:%d+: ", "")
    if not utf8.len(text) then return "Invalid UTF-8 in error" end
    local cut = utf8.offset(text, 241)
    return cut and text:sub(1, cut - 1) or text
  end

  local function handle(input, panelOnly)
    local ok, result, view = pcall(dispatch, input, panelOnly)
    if not ok then result = { ok=false, error=message(result) } end
    return result, pending and pending.id, view
  end

  local function playback(selected)
    local ok, clip = pcall(function()
      if pending then validate(pending) end
      return renderer.playback(assert(app.sprite, "Open a sprite first"), pending, selected)
    end)
    if not ok then return nil, message(clip) end
    return clip
  end
  return handle, close, playback
end
