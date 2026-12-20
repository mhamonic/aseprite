-- A session stores native targets, their original values, and frozen edits.
-- Apply never runs the agent's program a second time.

local function checkLayer(sprite, layer)
  assert(type(layer) == "userdata" and layer.sprite == sprite and (layer.isImage or layer.isGroup),
         "Expected a layer of the active sprite")
  local current = layer
  while current ~= sprite do
    assert(current.isEditable, "Layer or group is locked")
    current = current.parent
  end
end

local function checkRaster(layer)
  assert(not layer.isTilemap and not layer.isReference and not layer.isBackground,
         "Expected a regular raster cel")
end

local function validate(plan)
  assert(app.sprite == plan.sprite, "Active sprite changed")
  for _, edit in ipairs(plan.fields) do
    checkLayer(plan.sprite, edit.layer)
    assert(edit.layer[edit.key] == edit.before and
           (edit.key ~= "opacity" or not edit.layer.isBackground),
           "Layer " .. edit.key .. " changed")
  end

  if not next(plan.images) then return end
  -- Replacing a cel image also replaces all its links. Check for links
  -- both when previewing and when applying, including newly added links.
  local seen = {}
  for _, cel in ipairs(plan.sprite.cels) do
    local image = cel.image
    local edit = plan.images[image.id]
    if edit then
      assert(not seen[image.id], "Linked cel images are unsupported")
      seen[image.id] = true
      checkLayer(plan.sprite, cel.layer)
      checkRaster(cel.layer)
      assert(cel == edit.cel and cel.layer == edit.layer and
             cel.frameNumber == edit.frame and cel.position == edit.position and
             image.spec == edit.spec and image.bytes == edit.before,
             "Cel or pixels changed")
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

  local plan = { sprite=sprite, fields={}, images={}, changes=0 }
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
        assert(layer.opacity ~= nil and type(value) == "number" and math.tointeger(value) and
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

  function stage.image(cel, replacement)
    assert(running, "Preview finished")
    local layer = cel.layer
    checkLayer(sprite, layer)
    checkRaster(layer)
    local image = cel.image
    -- Aseprite's Image:clone() need not preserve the original color space.
    assert(image.width == replacement.width and image.height == replacement.height and
           image.colorMode == replacement.colorMode and
           image.spec.transparentColor == replacement.spec.transparentColor,
           "Image size, mode and transparent color must match the cel")
    assert(not plan.images[image.id], "Duplicate image")
    if image:isEqual(replacement) then return end
    plan.images[image.id] = {
      cel=cel, layer=layer, frame=cel.frameNumber, position=cel.position,
      spec=image.spec, before=image.bytes, after=replacement:clone()
    }
    plan.changes = plan.changes + 1
  end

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
    for _, edit in ipairs(plan.fields) do
      edit.layer[edit.key] = edit.after
    end
    for _, edit in pairs(plan.images) do
      edit.cel.image = edit.after
    end
  end)
end

return function()
  local pending
  local function dispatch(input)
    assert(#input <= 65536, "Request exceeds 64 KiB")
    local request = json.decode(input)
    if request.op == "run" then
      pending = nil
      pending = preview(request)
      return { ok=true, preview_id=pending.id, summary=pending.summary, changes=pending.changes }
    end
    assert(request.op == "apply" or request.op == "discard", "Unknown operation")
    assert(pending and pending.id == request.preview_id, "Unknown or expired preview")
    local plan = pending
    pending = nil
    if request.op == "discard" then return { ok=true, discarded=true } end
    apply(plan)
    return { ok=true, applied=plan.changes }
  end

  return function(input)
    local ok, result = pcall(dispatch, input)
    if not ok then
      local message = tostring(result):gsub("^.-session%.lua:%d+: ", "")
      if not utf8.len(message) then message = "Invalid UTF-8 in error" end
      local cut = utf8.offset(message, 241)
      result = { ok=false, error=cut and message:sub(1, cut - 1) or message }
    end
    return result, pending and pending.id
  end
end
