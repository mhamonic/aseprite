-- Analyze the disposable preview once. Keep only detached replacements
-- and timeline coordinates for subsequent reviews and Apply.
local inspection = require "inspection"
local render = require "render"
local animation = require "animation"
local colors = require "colors"
local cleanup = {}
local pc = app.pixelColor

-- Layer IDs differ on every preview copy. Layer order is stable after
-- replaying the preceding steps against the validated document.
local function imageLayers(sprite)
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

local function linkedImages(sprite)
  local seen,shared = {},{}
  for _,cel in ipairs(sprite.cels) do
    local id = cel.image.id
    if seen[id] then shared[id] = true end
    seen[id] = true
  end
  return shared
end

local function removeStrays(sprite,layers,shared,frame,mask,edit,report)
  local image = render.composite(sprite,frame)
  local bounds = image:shrinkBounds()
  if bounds.isEmpty then return end
  local indexed = sprite.colorMode == ColorMode.INDEXED
  local clear = indexed and sprite.transparentColor or 0
  local alpha = sprite.colorMode == ColorMode.GRAY and pc.grayaA or pc.rgbaA
  local palette = indexed and colors.capture(sprite,frame)
  local sources = {}
  for i,entry in ipairs(layers) do
    local layer = entry.layer
    local cel = entry.visible and layer:cel(frame)
    if cel and cel.opacity > 0 then
      local special = layer.isBackground or layer.isTilemap or layer.isReference
      sources[#sources+1] = {
        slot=i, bounds=cel.bounds, image=cel.image, special=special,
        editable=entry.editable and not shared[cel.image.id]
      }
    end
  end
  -- Only erase a point with one unambiguous, editable raster source.
  local function source(x,y)
    local target
    for _,item in ipairs(sources) do
      local b = item.bounds
      if x >= b.x and x < b.x+b.width and y >= b.y and y < b.y+b.height then
        if item.special then return end
        local value = item.image:getPixel(x-b.x,y-b.y)
        local visible
        if indexed then
          visible = value ~= clear and (value >= #palette or palette:getColor(value).alpha > 0)
        else
          visible = alpha(value) > 0
        end
        if visible then
          if target or not item.editable then return end
          target = item
        end
      end
    end
    return target
  end
  inspection.scan(image,bounds,function(x,y)
    if mask and not mask:contains(x,y) then return end
    local item = source(x,y)
    if not item then
      report.skipped_strays = (report.skipped_strays or 0)+1
      return
    end
    if not item.after then item.after = item.image:clone() end
    item.after:drawPixel(x-item.bounds.x,y-item.bounds.y,clear)
    report.strays = report.strays+1
  end)
  for _,item in ipairs(sources) do
    if item.after then
      local slot,after = item.slot,item.after
      edit(function(_,targets) targets[slot].layer:cel(frame).image = after end)
    end
  end
end

-- Composite equality alone could lose hidden artwork, cel metadata or a
-- link to a different frame. Empty frames can be intentional pauses.
local function sameFrame(sprite,layers,shared,i)
  for _,entry in ipairs(layers) do
    local layer = entry.layer
    local a,b = layer:cel(i-1),layer:cel(i)
    if a or b then
      if not a or not b or layer.isReference or a.bounds ~= b.bounds or a.opacity ~= b.opacity or
         a.zIndex ~= b.zIndex or a.data ~= b.data or a.color.rgbaPixel ~= b.color.rgbaPixel or
         #b.properties > 0 or #a.properties > 0 then return false end
      local left,right = a.image,b.image
      if left.id ~= right.id and (shared[left.id] or shared[right.id] or
         left.spec ~= right.spec or not left:isEqual(right)) then return false end
    end
  end
  local image = render.composite(sprite,i)
  return not image:isEmpty() and image:isEqual(render.composite(sprite,i-1))
end

local function mergeFrames(sprite,layers,shared,first,last,edit,report)
  -- Never join frames across a tag boundary. Ping-pong endpoints play
  -- once per cycle while interior frames play twice.
  local boundary = {}
  for _,tag in ipairs(sprite.tags) do
    local a,b = tag.fromFrame.frameNumber,tag.toFrame.frameNumber
    boundary[a],boundary[b+1] = true,true
    if tag.aniDir == AniDir.PING_PONG or tag.aniDir == AniDir.PING_PONG_REVERSE then
      boundary[a+1],boundary[b] = true,true
    end
  end
  for i=last,first+1,-1 do
    local ms = render.duration(sprite,i-1)+render.duration(sprite,i)
    if not boundary[i] and ms <= 65535 and sameFrame(sprite,layers,shared,i) then
      edit(function(target)
        -- Deleting the last frame can leave the native cursor at frame
        -- zero in batch mode. Keep it on the same pose in the editor.
        local cursor = app.sprite == target and app.frame.frameNumber
        target:deleteFrame(i)
        target.frames[i-1].duration = (ms+0.01)/1000
        if cursor then
          if cursor >= i then cursor = cursor-1 end
          if app.frame.frameNumber ~= cursor then app.frame = cursor end
        end
      end)
      report.duplicates = report.duplicates+1
    end
  end
end

local function remap(image,map)
  local copy = image:clone()
  local changed = false
  for pixel in copy:pixels() do
    local value = pixel()
    local index = assert(map[value],"Indexed artwork has no matching swatch")
    if index ~= value then
      pixel(index)
      changed = true
    end
  end
  if changed then return copy end
end

local function compact(sprite,layers,edit,report)
  local old = sprite.palettes[1]
  local unused,map = {},{}
  inspection.unused(sprite,1,#sprite.frames,function(_,_,i) unused[i] = true end)
  local size = 0
  for i=0,#old-1 do
    if not unused[i] then
      map[i] = size
      size = size+1
    end
  end
  -- Even a truecolor sprite needs at least one swatch.
  if size == 0 then size,map[0] = 1,0 end
  if size == #old then return end
  local palette = Palette(size)
  for i,index in pairs(map) do palette:setColor(index,old:getColor(i)) end
  report.unused = #old-size

  if sprite.colorMode == ColorMode.INDEXED then
    local mask = assert(map[sprite.transparentColor],"Invalid transparent index")
    local seen = {}
    for slot,entry in ipairs(layers) do
      if not entry.layer.isTilemap then
        for _,cel in ipairs(entry.layer.cels) do
          if not seen[cel.image.id] then
            local frame,after = cel.frameNumber,remap(cel.image,map)
            if after then
              edit(function(_,targets) targets[slot].layer:cel(frame).image = after end)
            end
            -- Native replacement updates every link to the new image ID.
            seen[cel.image.id] = true
          end
        end
      end
    end
    local sets = sprite.tilesets
    for i=1,#sets do
      local set = sets[i]
      if set then
        for j=1,#set-1 do
          local after = remap(set:tile(j).image,map)
          if after then edit(function(target) target.tilesets[i]:tile(j).image = after end) end
        end
      end
    end
    if mask ~= sprite.transparentColor then
      edit(function(target) target.transparentColor = mask end)
    end
  end
  edit(function(target) target:setPalette(palette) end)
end

function cleanup.install(stage,plan,queue,selection)
  function stage.cleanup(options)
    assert(type(options) == "table" or
           (type(options) == "userdata" and tostring(options):sub(1,1) == "{"),
           "Expected cleanup options")
    local range,report = {},{}
    for key,value in pairs(options) do
      if key == "strays" or key == "duplicates" or key == "unused" then
        assert(type(value) == "boolean","Expected boolean cleanup option")
        if value then report[key] = 0 end
      else
        assert(key == "tag" or key == "from" or key == "to","Unknown cleanup option")
        range[key] = value
      end
    end
    assert(next(report),"Choose strays, duplicates or unused")
    assert(not report.unused or not next(range),"Palette cleanup requires the whole sprite")
    assert(not (report.unused or report.duplicates) or #plan.sprite.palettes == 1,
           "Palette and duplicate cleanup require a single palette")
    assert(not report.duplicates or #plan.sprite.slices == 0,
           "Cannot consolidate frames with slice keys")
    local mask = report.strays and selection()
    if mask and mask.isEmpty then mask = nil end
    local edits,changes
    queue(function(sprite)
      local layers = imageLayers(sprite)
      if edits then
        for _,apply in ipairs(edits) do apply(sprite,layers) end
        return changes
      end
      edits = {}
      local function edit(apply)
        apply(sprite,layers)
        edits[#edits+1] = apply
      end
      local first,last = animation.range(sprite,range)
      local shared = (report.strays or report.duplicates) and linkedImages(sprite)
      if report.strays then
        for i=first,last do removeStrays(sprite,layers,shared,i,mask,edit,report) end
      end
      if report.duplicates then
        mergeFrames(sprite,layers,shared,first,last,edit,report)
        plan.frames = #sprite.frames
      end
      if report.unused then compact(sprite,layers,edit,report) end
      changes = (report.strays or 0)+(report.duplicates or 0)+(report.unused or 0)
      return changes
    end)
    plan.cleanup = report
    plan.tilemaps = true
    if report.duplicates or (report.unused and plan.sprite.colorMode == ColorMode.INDEXED) then
      plan.timeline = true
    end
  end
end

function cleanup.summary(report)
  local parts = {}
  local function count(n,one,many)
    if n then parts[#parts+1] = n.." "..(n == 1 and one or many) end
  end
  count(report.strays,"stray","strays")
  count(report.duplicates,"frame","frames")
  count(report.unused,"swatch","swatches")
  local text = "Remove "..table.concat(parts,", ")
  if report.skipped_strays then text = text.." ("..report.skipped_strays.." skipped)" end
  return text
end

return cleanup
