-- Structural commands are frozen during run. Replay the same commands on
-- a disposable sprite for review and on the original inside Apply.
local structure = {}
local animation = require "animation"
local tween = require "tween"
local tiles = require "tiles"

-- Frame, group and global color edits can affect otherwise untargeted cels.
-- Compare a structural snapshot locally, including pixel writes that
-- bypass Undo. Keep only one copy of the bytes of each linked image.
function structure.validate(plan)
  local sprite = plan.sprite
  local indexedPalette = plan.paletteEdits and sprite.colorMode == ColorMode.INDEXED
  if not plan.steps and not indexedPalette and not plan.bulkRemap then return end
  local merging = plan.cleanup and plan.cleanup.duplicates
  local previous = plan.before
  local state, seen, i = {}, {}, 0
  local function check(...)
    for j=1,select("#", ...) do
      i = i+1
      local value = select(j, ...)
      if previous then
        assert(previous[i] == value, "Sprite structure or content changed")
      else
        state[i] = value
      end
    end
  end
  local function layers(parent)
    local children = parent.layers
    check(#children)
    for _,layer in ipairs(children) do
      if plan.timeline or indexedPalette then
        assert(layer.isEditable, "Layer or group is locked")
      end
      check(layer.id, layer.name, layer.isEditable, layer.isVisible, layer.isContinuous,
            layer.opacity, layer.blendMode, layer.isBackground, layer.isReference,
            layer.data, layer.color.rgbaPixel)
      if plan.tilemaps and layer.isTilemap then check(layer.tileset) end
      if layer.isGroup then layers(layer) end
    end
  end
  check(sprite.spec, sprite.undoHistory.undoSteps, #sprite.frames, #sprite.tags)
  if merging then check(#sprite.slices) end
  -- Native empty frames fill a background layer with the current color.
  if plan.addsFrame and sprite.backgroundLayer then check(app.bgColor) end
  layers(sprite)
  -- Map pixels are references. Direct writes to their tile artwork can
  -- change a preview without changing the map bytes or Undo history.
  if indexedPalette or plan.tilemaps then
    local sets = sprite.tilesets
    check(#sets)
    for i=1,#sets do
      local set = sets[i]
      check(set)
      if set then
        check(#set, set.grid.tileSize, set.grid.origin)
        for j=0,#set-1 do
          local image = set:tile(j).image
          check(image.id, image.spec, image.bytes)
        end
      end
    end
  end
  for _,frame in ipairs(sprite.frames) do check(frame.duration) end
  for _,tag in ipairs(sprite.tags) do
    check(tag, tag.name, tag.fromFrame.frameNumber, tag.toFrame.frameNumber,
          tag.aniDir, tag.repeats, tag.color.rgbaPixel, tag.data)
  end
  local cels = sprite.cels
  check(#cels)
  for _,cel in ipairs(cels) do
    local image = cel.image
    check(cel, cel.layer.id, cel.frameNumber, cel.position, cel.opacity, cel.zIndex,
          cel.data, cel.color.rgbaPixel, image.id, image.spec)
    if merging then check(#cel.properties) end
    -- Edits and mask sources already have byte snapshots in the session.
    if not plan.originals[image.id] and not seen[image.id] then
      check(image.bytes)
      seen[image.id] = true
    end
  end
  if not previous then plan.before = state end
end

-- Layer IDs differ on every preview copy. Layer order is stable after
-- replaying the preceding steps against the validated document.
function structure.imageLayers(sprite)
  local layers = {}
  local function visit(parent,visible,editable)
    for _,layer in ipairs(parent.layers) do
      local shown = visible and layer.isVisible and layer.opacity ~= 0
      local unlocked = editable and layer.isEditable
      if layer.isGroup then
        visit(layer,shown,unlocked)
      else
        layers[#layers+1] = {layer=layer,visible=shown,editable=unlocked}
      end
    end
  end
  visit(sprite,true,true)
  return layers
end

local function checkIndex(index, limit)
  assert(type(index) == "number" and math.tointeger(index) == index and
         index >= 1 and index <= limit, "Index out of range")
  return math.tointeger(index)
end

local function checkTree(layer)
  assert(layer.isEditable, "Layer or group is locked")
  if layer.isGroup then
    for _,child in ipairs(layer.layers) do checkTree(child) end
  end
end

local function place(sprite, layer, parent, index)
  assert(parent == sprite or parent.isGroup, "Expected a group or sprite")
  local ancestor = parent
  while ancestor ~= sprite do
    assert(ancestor ~= layer, "Cannot move a group into itself or a descendant")
    assert(ancestor.isEditable, "Destination group is locked")
    ancestor = ancestor.parent
  end
  local same = parent == layer.parent
  local count = #parent.layers + (same and 0 or 1)
  index = index == nil and count or checkIndex(index, count)
  if same and index == layer.stackIndex then return false end
  assert(index > 1 or not sprite.backgroundLayer or parent ~= sprite,
         "Cannot place a layer below the background")
  if not same then layer.parent = parent end
  if layer.stackIndex ~= index then layer.stackIndex = index end
  return true
end

-- Two reversals rotate a contiguous range while keeping native cel links,
-- timing and metadata. As in Reverse Frames, tag ranges stay in place.
local function moveFrame(sprite, from, to)
  local range = app.range
  local function reverse(first, last)
    if first >= last then return end
    assert(app.sprite == sprite, "Active sprite changed")
    app.range.frames = {first, last}
    assert(app.range.type == RangeType.FRAMES and app.command.ReverseFrames(),
           "Could not reverse frames")
  end
  local ok, err = pcall(function()
    if from < to then
      reverse(from, to)
      reverse(from, to-1)
    else
      reverse(to, from)
      reverse(to+1, from)
    end
  end)
  local frames = {}
  if not range.isEmpty then
    for i,frame in ipairs(range.frames) do frames[i] = frame end
  end
  app.range.frames = frames
  if range.type == RangeType.LAYERS then
    local layers = {}
    for i,layer in ipairs(range.layers) do layers[i] = layer end
    app.range.layers = layers
  end
  if not ok then error(err, 0) end
end

function structure.replay(plan, sprite)
  -- Resolve original IDs before moving any layers. New layers have opaque
  -- per-run handles so placement never depends on names or current focus.
  local targets = setmetatable({ [plan.sprite.id]=sprite }, {
    __index=function() error("Layer has already been deleted") end
  })
  local function map(source, target)
    local children = target.layers
    for i,layer in ipairs(source.layers) do
      local other = children[i]
      targets[layer.id] = other
      if layer.isGroup then map(layer, other) end
    end
  end
  map(plan.sprite, sprite)
  if plan.tilemaps and sprite ~= plan.sprite then tiles.restore(plan.sprite, sprite, targets) end
  -- Resolve existing cels before any queued frame moves or insertions.
  -- The same frame number can point to a different key after such edits.
  local sources = {}
  if plan.celSources then
    for _,ref in ipairs(plan.celSources) do
      assert(not ref.image or not plan.images[ref.image], "Cannot edit a tween source in the same run")
      sources[ref] = targets[ref.layer]:cel(ref.frame)
    end
  end
  -- Tag indices can change when an earlier operation adjusts a range.
  local tags = {}
  for i,tag in ipairs(sprite.tags) do tags[i] = tag end
  local changed = 0
  for _,step in ipairs(plan.steps) do
    local result = step(sprite, targets, tags, sources)
    if result ~= false then
      changed = changed + (type(result) == "number" and result or 1)
    end
  end
  if plan.structuralChanges == nil then
    plan.structuralChanges = changed
    plan.changes = plan.changes + changed
  else
    assert(changed == plan.structuralChanges, "Structural preview changed")
  end
end

function structure.install(stage, plan, paint, checkLayer, checkRaster, running, selection)
  local source, handles = plan.sprite, {}
  local function queue(step)
    assert(running(), "Preview finished")
    assert(not plan.cleanup, "Stage cleanup last")
    if not plan.steps then
      plan.steps = {}
      plan.frames = #source.frames
    end
    plan.steps[#plan.steps+1] = step
  end

  local function key(layer)
    assert(running(), "Preview finished")
    if handles[layer] then return layer end
    checkLayer(source, layer)
    return layer.id
  end

  local function parentKey(parent)
    if parent == nil or parent == source then return source.id end
    return key(parent)
  end

  local function newLayer(group, name, parent, index, grid)
    assert(type(name) == "string" and not name:find("%z"), "Expected a layer name")
    local handle, dest = {}, parentKey(parent)
    handles[handle] = true
    queue(function(sprite, targets)
      local layer
      if grid then
        local count = #sprite.layers
        assert(app.sprite == sprite and app.command.NewLayer{
          tilemap=true, name=name, gridBounds=grid, top=true, ask=false
        }, "Could not create tilemap")
        layer = sprite.layers[count+1]
        assert(layer and layer.isTilemap and layer.tileset.grid.tileSize == grid.size,
               "Unexpected tilemap grid")
      else
        layer = group and sprite:newGroup() or sprite:newLayer()
      end
      targets[handle] = layer
      layer.name = name
      place(sprite, layer, targets[dest], index)
    end)
    return handle
  end

  function stage.newGroup(name, parent, index)
    return newLayer(true, name, parent, index)
  end

  function stage.newLayer(name, parent, index)
    return newLayer(false, name, parent, index)
  end

  function stage.moveLayer(layer, parent, index)
    local src, dest = key(layer), parentKey(parent)
    queue(function(sprite, targets)
      local target = targets[src]
      assert(not target.isBackground, "Cannot move the background")
      checkTree(target)
      return place(sprite, target, targets[dest], index)
    end)
  end

  function stage.deleteLayer(layer)
    local src = key(layer)
    queue(function(sprite, targets)
      local target = targets[src]
      checkTree(target)
      assert(not target.isBackground, "Cannot remove the background")
      assert(target.parent ~= sprite or #sprite.layers > 1, "Cannot remove the last layer")
      -- Forget the whole subtree before its native objects become invalid.
      for id,item in pairs(targets) do
        while item ~= sprite do
          if item == target then
            targets[id] = nil
            break
          end
          item = item.parent
        end
      end
      sprite:deleteLayer(target)
    end)
  end

  local function frameCount()
    return plan.frames or #source.frames
  end

  local function frame(index) return checkIndex(index, frameCount()) end
  animation.install(stage, source, queue, frame)
  tiles.install(stage, plan, queue, key, selection, frame, newLayer)

  local function timeline(step)
    -- All layers must be editable. Check once in the snapshot traversal
    -- even when a program generates many frames in one loop.
    queue(step)
    plan.timeline = true
  end

  function stage.newFrame(index)
    local n = frameCount()+1
    index = index == nil and n or checkIndex(index, n)
    timeline(function(sprite) sprite:newEmptyFrame(index) end)
    plan.addsFrame = true
    plan.frames = n
    return index
  end

  function stage.deleteFrame(index)
    local n = frameCount()
    assert(n > 1, "Cannot remove the last frame")
    index = checkIndex(index, n)
    timeline(function(sprite) sprite:deleteFrame(index) end)
    plan.frames = n-1
  end

  function stage.moveFrame(from, to)
    from, to = checkIndex(from, frameCount()), checkIndex(to, frameCount())
    if from ~= to then timeline(function(sprite) moveFrame(sprite, from, to) end) end
  end

  function stage.duration(index, ms)
    index = checkIndex(index, frameCount())
    assert(type(ms) == "number" and math.tointeger(ms) == ms and ms >= 1 and ms <= 65535,
           "Expected a duration of 1..65535 milliseconds")
    timeline(function(sprite)
      local frame = sprite.frames[index]
      if frame.duration == ms/1000 then return false end
      -- Aseprite truncates seconds * 1000. Stay inside the requested
      -- millisecond even when floating point conversion rounds down.
      frame.duration = (ms + 0.01)/1000
    end)
  end

  local function position(p)
    local function coordinate(v)
      return type(v) == "number" and math.tointeger(v) == v and
             v >= -0x80000000 and v <= 0x7fffffff
    end
    assert(coordinate(p.x) and coordinate(p.y), "Expected integer position")
    return Point(p.x, p.y)
  end

  local function raster(target)
    assert(target.isImage, "Expected a raster layer")
    checkRaster(target)
    return target
  end

  function stage.tween(cel, options)
    assert(running(), "Preview finished")
    assert(cel and cel.sprite == source, "Expected a cel of the active sprite")
    local dest = key(raster(cel.layer))
    local first = checkIndex(cel.frameNumber,frameCount())
    local poses, ms = tween.prepare(stage,cel,options,frameCount())
    if ms then stage.duration(first,ms) end
    local ref = {layer=dest,frame=first,image=cel.image.id,position=cel.position}
    plan.celSources = plan.celSources or {}
    table.insert(plan.celSources,ref)
    timeline(function(sprite, targets, _, sources)
      local layer = targets[dest]
      local original = sources[ref]
      assert(original and layer:cel(first) == original and original.position == ref.position,
             "Tween source moved or was removed")
      tween.insert(sprite,layer,first,poses)
      return #poses
    end)
    plan.frames = plan.frames+#poses
    return first, first+#poses
  end

  function stage.newCel(layer, frame, content, pos)
    local dest = key(layer)
    frame = checkIndex(frame, frameCount())
    local at = pos == nil and Point(0,0) or position(pos)
    local image
    if type(content) == "function" then
      assert(pos == nil, "New drawing uses sprite coordinates")
      image = Image(source.spec)
      image, at = paint({sprite=source, image=image, bounds=source.bounds}, content)
      image = image:clone()
    elseif content == nil then
      image = Image(source.spec)
    else
      assert(type(content) == "userdata" and content.colorMode == source.colorMode and
             content.spec.transparentColor == source.spec.transparentColor,
             "Image mode and transparent color must match the sprite")
      image = content:clone()
    end
    queue(function(sprite, targets)
      local target = raster(targets[dest])
      assert(not target:cel(frame), "Destination already has a cel")
      sprite:newCel(target, frame, image, at)
    end)
  end

  function stage.deleteCel(layer, frame)
    local src = key(layer)
    frame = checkIndex(frame, frameCount())
    queue(function(sprite, targets)
      local target = raster(targets[src])
      sprite:deleteCel(assert(target:cel(frame), "No cel to delete"))
    end)
  end

  function stage.moveCel(layer, from, to, pos)
    local src = key(layer)
    from, to = checkIndex(from, frameCount()), checkIndex(to, frameCount())
    local at = pos ~= nil and position(pos)
    queue(function(sprite, targets)
      local target = raster(targets[src])
      local cel = assert(target:cel(from), "No cel to move")
      if from == to and (not at or at == cel.position) then return false end
      if from ~= to then
        assert(not target:cel(to), "Destination already has a cel")
        cel.frameNumber = to
      end
      if at and cel.position ~= at then
        for _,other in ipairs(sprite.cels) do
          assert(other == cel or other.image.id ~= cel.image.id, "Cannot reposition linked cels")
        end
        cel.position = at
      end
    end)
  end
  return queue,key
end

return structure
