-- Palette indices are zero-based. Palette objects belong to a specific
-- frame, and multiple frames can share one palette.
local colors = {}
local pc = app.pixelColor
local colorType = getmetatable(Color())

local function integer(n, max)
  return type(n) == "number" and math.tointeger(n) == n and n >= 0 and n <= max
end

-- JSON object keys arrive as strings. Normalize once so the pixel loop
-- is a single lookup, including for swaps and cyclic mappings.
local function entries(values, max)
  assert(type(values) == "table" or
         (type(values) == "userdata" and tostring(values):sub(1,1) == "{"),
         "Expected a Lua table or JSON object")
  local result = {}
  for key,value in pairs(values) do
    local index = key
    if type(key) == "string" and key:match("^%d+$") then index = tonumber(key) end
    assert(integer(index,max), "Color index out of range")
    assert(value ~= nil and result[index] == nil, "Missing or duplicate color")
    result[index] = value
  end
  return result
end

local function swatch(value)
  if getmetatable(value) == colorType then return value end
  assert(integer(value, 0xffffffff), "Expected a Color or an RGBA pixel")
  -- Palette:setColor interprets numbers in the active document's mode.
  return Color(pc.rgbaR(value),pc.rgbaG(value),pc.rgbaB(value),pc.rgbaA(value))
end

local function snapshot(plan)
  if plan.palettes then return end
  local list = plan.sprite.palettes
  plan.palettes = {}
  plan.mask = plan.sprite.transparentColor
  for i=1,#list do
    local palette = list[i]
    plan.palettes[i] = {frame=palette.frameNumber, before=Palette(palette)}
  end
end

function colors.validate(plan)
  -- Even an ordinary indexed stroke can change appearance if a swatch
  -- changes between drawing the preview and applying it.
  if (plan.cleanup and plan.cleanup.unused) or
     (plan.sprite.colorMode == ColorMode.INDEXED and (next(plan.images) or plan.steps)) then
    snapshot(plan)
  end
  if not plan.palettes then return end
  local list = plan.sprite.palettes
  assert(#list == #plan.palettes and plan.mask == plan.sprite.transparentColor,
         "Palette or transparent index changed")
  for i,entry in ipairs(plan.palettes) do
    local current = list[i]
    assert(current.frameNumber == entry.frame and current == entry.before, "Palette changed")
    if entry.required then
      local size = #(entry.after or current)
      for id,highest in pairs(entry.required) do
        local edit = plan.images[id]
        -- A later step can remove a temporary high index. Only rescan
        -- that image when the remaps could exceed the final palette.
        if edit and highest >= size then
          for pixel in edit.after.image:pixels() do
            assert(pixel() < size, "Destination index is outside the palette")
          end
        end
      end
    end
  end
end

function colors.apply(plan, sprite)
  if not plan.paletteEdits then return end
  for i,entry in ipairs(plan.palettes) do
    local after = entry.after
    if after then
      if entry.frame == 1 then
        sprite:setPalette(after)
      else
        -- Sprite:setPalette always targets the first palette.
        local target = sprite.palettes[i]
        if #target ~= #after then target:resize(#after) end
        for j=0,#after-1 do
          local color = after:getColor(j)
          if target:getColor(j).rgbaPixel ~= color.rgbaPixel then target:setColor(j,color) end
        end
      end
    end
  end
end

-- A smaller palette must also cover hidden and off-canvas pixels.
-- Inspect the final document so a single plan can retire an index
-- and replace all its uses, in either staging order.
function colors.checkIndices(plan, sprite)
  -- Imported indexed cels use the destination frame's palette.
  if not plan.shrunkSize and not (plan.importFrames and sprite.colorMode == ColorMode.INDEXED) then
    return
  end
  local checked = {}
  local function check(image, size)
    if image.colorMode == ColorMode.INDEXED and size < (checked[image.id] or 256) then
      for pixel in image:pixels() do
        assert(pixel() < size, "Pixel index is outside the frame palette")
      end
      checked[image.id] = size
    end
  end
  local palettes = sprite.palettes
  for _,cel in ipairs(sprite.cels) do
    local i = #palettes
    while i > 1 and palettes[i].frameNumber > cel.frameNumber do i = i-1 end
    check(cel.image,#palettes[i])
  end
  if not plan.shrunkSize then return end
  -- Tiles can be placed on any frame, including previously unused tiles.
  local sets = sprite.tilesets
  for i=1,#sets do
    local set = sets[i]
    for j=0,#set-1 do check(set:tile(j).image,plan.shrunkSize) end
  end
end

-- A palette is active from its key frame up to the next key.
local function paletteFor(plan, frame)
  for i=#plan.palettes,1,-1 do
    local entry = plan.palettes[i]
    if frame >= entry.frame then return entry end
  end
  error("Missing frame palette")
end

local function difference(before, after)
  local a, b = before and #before or 0, after and #after or 0
  local count = math.abs(b-a)
  for i=0,math.min(a,b)-1 do
    if before:getColor(i).rgbaPixel ~= after:getColor(i).rgbaPixel then count = count+1 end
  end
  return count
end

-- The preview sprite is closed before the panel paints. Detach the
-- frame's palette and keep both grids aligned across size changes.
function colors.capture(sprite, frame)
  if frame > #sprite.frames then return nil end
  local list = sprite.palettes
  for i=#list,1,-1 do
    if list[i].frameNumber <= frame then return Palette(list[i]) end
  end
end

function colors.grids(view, pending)
  local before = view.live and #view.live or 0
  local after = view.preview and #view.preview or 0
  local size = math.max(1,before,after)
  local columns = math.min(size,math.max(16,math.ceil(math.sqrt(size))))
  local step = math.max(1,math.min(8,1024//columns))
  local side = step >= 4 and step-1 or step
  local function grid(palette)
    local image = Image(columns*step,math.ceil(size/columns)*step,ColorMode.RGB)
    if palette then
      for i=0,#palette-1 do
        local rect = Rectangle(i%columns*step,i//columns*step,side,side)
        image:clear(rect,palette:getColor(i).rgbaPixel)
      end
    end
    return image
  end
  view.palette_columns = columns
  view.palette_size = pending and after or before
  if pending then
    if before ~= after then view.live_palette_size = before end
    view.swatches_changed = difference(view.live,view.preview)
    view.preview = grid(view.preview)
  end
  view.live = grid(view.live)
end

local function pixels(cel, image, selection, visit)
  local area = cel.bounds & cel.sprite.bounds
  local selected = not selection.isEmpty
  if selected then area = area & selection.bounds end
  if area.width < 1 or area.height < 1 then return end
  local x, y = cel.position.x, cel.position.y
  local rect = Rectangle(area.x-x, area.y-y, area.width, area.height)
  for pixel in image:pixels(rect) do
    if not selected or selection:contains(pixel.x+x,pixel.y+y) then visit(pixel) end
  end
end

-- Content masks and histograms use the same definition of a visible
-- stored pixel. Explicit matches include transparent pixels.
function colors.pixelTest(plan, cel, exact)
  local mode = plan.sprite.colorMode
  if mode == ColorMode.INDEXED then snapshot(plan) end
  if exact ~= nil then
    assert(integer(exact,(1 << (cel.image.bytesPerPixel*8))-1), "Invalid pixel for this color mode")
    return function(value) return value == exact end
  end
  if mode ~= ColorMode.INDEXED then
    local alpha = mode == ColorMode.RGB and pc.rgbaA or pc.grayaA
    return function(value) return alpha(value) ~= 0 end
  end
  local entry = paletteFor(plan,cel.frameNumber)
  local palette = entry.after or entry.before
  entry.visible = entry.visible or {}
  local cache = entry.visible
  return function(value)
    if cache[value] == nil then
      cache[value] = value ~= plan.mask and value < #palette and palette:getColor(value).alpha > 0
    end
    return cache[value]
  end
end

function colors.install(stage, plan, running, selection, regular, checkCel, storeImage)
  local sprite = plan.sprite
  function stage.palette(target, patch)
    assert(running(), "Preview finished")
    assert(getmetatable(target) == getmetatable(sprite.palettes[1]) and
           target.frame and target.frame.sprite == sprite, "Expected a palette of the active sprite")
    snapshot(plan)
    local entry
    for _,item in ipairs(plan.palettes) do
      if item.frame == target.frameNumber then entry = item break end
    end
    assert(entry and not entry.after, "Duplicate or unknown palette")
    local after, count
    if getmetatable(patch) == getmetatable(target) then
      assert(not patch.frame and #patch > 0, "Expected a nonempty detached palette")
      if sprite.colorMode == ColorMode.INDEXED then
        assert(#patch <= 256 and #patch > plan.mask, "Invalid indexed palette size or transparent index")
        if #patch < #target then
          plan.shrunkSize = math.min(plan.shrunkSize or 256,#patch)
        end
      end
      after, count = Palette(patch), difference(target,patch)
    else
      after, count = Palette(target), 0
      for index,value in pairs(entries(patch,#target-1)) do
        after:setColor(index, swatch(value))
        if after:getColor(index).rgbaPixel ~= target:getColor(index).rgbaPixel then count = count+1 end
      end
    end
    if count > 0 then
      entry.after,entry.visible = after,nil
      plan.paletteEdits = true
      plan.changes = plan.changes+1
    end
    return count
  end

  local function visit(target, fn)
    assert(running(), "Preview finished")
    if sprite.colorMode == ColorMode.INDEXED then snapshot(plan) end
    if target == sprite then
      for _,cel in ipairs(sprite.cels) do
        if regular(cel.layer) then fn(cel) end
      end
    else
      assert(target and target.sprite == sprite and regular(target.layer),
             "Expected a regular raster cel of the active sprite")
      fn(target)
    end
  end

  function stage.histogram(target)
    local counts, best, high, total = {}, nil, 0, 0
    visit(target, function(cel)
      local visible = colors.pixelTest(plan,cel)
      local current = plan.current(cel)
      pixels(current, current.image, selection(), function(pixel)
        local value = pixel()
        if not visible(value) then return end
        local n = (counts[value] or 0)+1
        counts[value], total = n, total+1
        if n > high or (n == high and value < best) then best, high = value, n end
      end)
    end)
    return counts, best, total
  end

  function stage.remap(target, mapping)
    local mode = sprite.colorMode
    local max = mode == ColorMode.RGB and 0xffffffff or mode == ColorMode.GRAY and 0xffff or 255
    mapping = entries(mapping,max)
    for _,to in pairs(mapping) do
      assert(integer(to,max), "Invalid pixel for this color mode")
    end
    local total, seen = 0, {}
    local bulk = target == sprite
    visit(target, function(cel)
      local image = cel.image
      local info = seen[image.id]
      if not info then
        info = {count=0, max=-1}
        seen[image.id] = info
        local current = plan.current(cel)
        local replacement = current.image:clone()
        pixels(current, replacement, selection(), function(pixel)
          local old = pixel()
          local new = mapping[old]
          if new ~= nil and new ~= old then
            pixel(new)
            info.count = info.count+1
            if new > info.max then info.max = new end
          end
        end)
        if info.count > 0 then
          checkCel(cel)
          storeImage(cel, replacement, current.position, bulk)
          if bulk then plan.bulkRemap = true end
        end
      end
      if mode == ColorMode.INDEXED and info.count > 0 then
        local entry = paletteFor(plan,cel.frameNumber)
        entry.required = entry.required or {}
        entry.required[image.id] = math.max(entry.required[image.id] or -1,info.max)
      end
      total = total+info.count
    end)
    return total
  end

  function stage.replace(target, from, to)
    assert(from ~= nil and to ~= nil, "Expected source and destination pixels")
    return stage.remap(target, {[from]=to})
  end
end

return colors
