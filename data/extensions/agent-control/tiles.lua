-- Tilemap images store one packed tile index and flip flags per cell.
-- Work in the visible grid, independent of how tightly a cel was cropped.
local tiles = {}
local draw = require "drawing"
local pc = app.pixelColor

-- Sprite(source) can turn flips into extra tiles or merge references
-- to identical artwork. Restore the original IDs before replaying edits
-- so an appended tile receives the same index in preview and Apply.
function tiles.restore(source, copy, targets)
  for _,cel in ipairs(source.cels) do
    if cel.layer.isTilemap then
      local other = targets[cel.layer.id]:cel(cel.frameNumber)
      if not other.image:isEqual(cel.image) then other.image = cel.image end
      if other.position ~= cel.position then other.position = cel.position end
    end
  end
  local sets = copy.tilesets
  for i=1,#sets do
    local set = sets[i]
    for j=#set-1,#source.tilesets[i],-1 do copy:deleteTile(set,j) end
  end
end

local function integer(n, min, max, message)
  assert(type(n) == "number" and math.tointeger(n) == n and n >= min and n <= max, message)
  return math.tointeger(n)
end

local function paintMap(sprite, cel, size, limit, mask, paint)
  assert(type(paint) == "function", "Expected a tilemap callback")
  local tw, th = size.width, size.height
  local pos = cel and cel.position or Point(0,0)
  local ox, oy = -((-pos.x)%tw), -((-pos.y)%th)
  local width, height = (sprite.width-ox+tw-1)//tw, (sprite.height-oy+th-1)//th
  local grid = Rectangle(0,0,width,height)
  local original = cel and cel.image
  local old = grid
  if original then
    old = Rectangle((pos.x-ox)//tw,(pos.y-oy)//th,original.width,original.height)
  end
  assert(old:intersects(grid), "Cannot paint a completely off-canvas tilemap")
  local bounds = old | grid
  local dx, dy = -bounds.x, -bounds.y
  assert(bounds.width*bounds.height <= 33554432, "Tilemap too large")
  local image
  if original then
    image = Image(original,Rectangle(bounds.x-old.x,bounds.y-old.y,bounds.width,bounds.height))
  else
    image = Image(width,height,ColorMode.TILEMAP)
  end
  local selected = not mask.isEmpty
  local m = {width=width, height=height, origin=Point(ox,oy)}

  local function index(i)
    return integer(i, 0, limit-1, "Tile index out of range")
  end

  local function point(x,y)
    return integer(x,0,width-1,"Tile column out of range"),
           integer(y,0,height-1,"Tile row out of range")
  end

  local function put(x,y,value)
    if selected then
      local px = math.min(sprite.width-1,math.max(0,ox+x*tw+tw//2))
      local py = math.min(sprite.height-1,math.max(0,oy+y*th+th//2))
      if not mask:contains(px,py) then return end
    end
    image:drawPixel(x+dx,y+dy,value)
  end

  function m:get(x,y)
    x,y = point(x,y)
    local value = image:getPixel(x+dx,y+dy)
    return pc.tileI(value),pc.tileF(value)
  end

  local function tile(i,flags)
    i = index(i)
    if flags == nil then flags = 0 end
    assert(type(flags) == "number" and math.tointeger(flags) == flags and
           pc.tileF(flags) == flags, "Invalid tile flags")
    return i == 0 and 0 or pc.tile(i,flags)
  end

  function m:set(x,y,i,flags)
    x,y = point(x,y)
    put(x,y,tile(i,flags))
  end

  local function area(x,y,w,h)
    x,y = point(x,y)
    return x,y,integer(w,1,width-x,"Invalid tile width"),integer(h,1,height-y,"Invalid tile height")
  end

  function m:fill(x,y,w,h,i,flags)
    x,y,w,h = area(x,y,w,h)
    local value = tile(i,flags)
    if not selected then
      image:clear(Rectangle(x+dx,y+dy,w,h),value)
      return
    end
    for row=y,y+h-1 do
      for col=x,x+w-1 do put(col,row,value) end
    end
  end

  function m:copy(x,y,w,h,toX,toY)
    x,y,w,h = area(x,y,w,h)
    toX,toY = area(toX,toY,w,h)
    local block = Image(image,Rectangle(x+dx,y+dy,w,h))
    for pixel in block:pixels() do
      put(toX+pixel.x,toY+pixel.y,pixel())
    end
  end

  local visible = Rectangle(dx,dy,width,height)
  local function match(i,replacement)
    i = index(i)
    local count = 0
    for pixel in image:pixels(visible) do
      local value = pixel()
      if pc.tileI(value) == i then
        count = count+1
        if replacement then
          put(pixel.x-dx,pixel.y-dy,replacement == 0 and 0 or pc.tile(replacement,pc.tileF(value)))
        end
      end
    end
    return count
  end
  function m:count(i) return match(i) end
  function m:replace(i,replacement) match(i,index(replacement)) end

  paint(m)
  -- Count net edits, including erasures. Native shrinkBounds does not
  -- handle tilemap images. Retain off-canvas cells and the old extent.
  local count = 0
  local x0,y0,w,h = old.x,old.y,old.width,old.height
  local left,top,right,bottom = x0,y0,x0+w,y0+h
  for pixel in image:pixels(visible) do
    local x, y = pixel.x-dx, pixel.y-dy
    local inside = original and x>=x0 and x<x0+w and y>=y0 and y<y0+h
    local before = inside and original:getPixel(x-x0,y-y0) or 0
    if pixel() ~= before then
      count = count+1
      left,top = math.min(left,x),math.min(top,y)
      right,bottom = math.max(right,x+1),math.max(bottom,y+1)
    end
  end
  if count == 0 and original then return 0 end
  local frozen = Image(image,Rectangle(left+dx,top+dy,right-left,bottom-top))
  return count,frozen,Point(ox+left*tw,oy+top*th)
end

-- A tile's entire image is the drawing canvas. Its artwork is shared
-- across layers and frames, independent of the sprite's pixel selection.
local function artwork(base, content)
  local image = content
  if type(content) == "function" then
    local canvas = {bounds=base.bounds}
    image = draw({sprite=canvas,bounds=base.bounds,image=base},Selection(),content)
  end
  assert(type(image) == "userdata" and image.width == base.width and image.height == base.height and
         image.colorMode == base.colorMode and image.spec.transparentColor == base.spec.transparentColor,
         "Expected a matching tile image or drawing callback")
  return image:clone()
end

function tiles.install(stage, plan, queue, key, selection, frame, newLayer)
  local sprite, sets, edited, created = plan.sprite, {}, {}, {}
  local links
  local function resolve(layer)
    local dest = key(layer)
    if created[dest] then return dest,created[dest] end
    assert(layer.isTilemap, "Expected a tilemap layer")
    local set = layer.tileset
    for _,info in ipairs(sets) do
      if info.set == set then return dest,info end
    end
    local info = {set=set,size=set.grid.tileSize,count=#set,changed={}}
    sets[#sets+1] = info
    return dest,info
  end

  function stage.newTilemap(name,w,h,parent,index)
    w = integer(w,1,65535,"Invalid tile width")
    h = integer(h,1,65535,"Invalid tile height")
    assert(w*h <= 33554432, "Tile too large")
    local handle = newLayer(false,name,parent,index,Rectangle(0,0,w,h))
    created[handle] = {size=Size(w,h),count=1}
    plan.tilemaps = true
    return handle
  end

  local function checkShared(parent,set)
    for _,layer in ipairs(parent.layers) do
      if layer.isGroup then checkShared(layer,set)
      elseif layer.isTilemap and layer.tileset == set then key(layer) end
    end
  end

  function stage.tile(layer,i,content)
    local dest, info = resolve(layer)
    assert(info.set, "Expected an existing tileset")
    i = integer(i,1,#info.set-1,"Expected an existing nonzero tile index")
    assert(not info.changed[i], "Duplicate tile edit")
    local original = info.set:tile(i).image
    local image = artwork(original,content)
    if original:isEqual(image) then return end
    if not next(info.changed) then checkShared(sprite,info.set) end
    info.changed[i] = true
    plan.tilemaps = true
    queue(function(_,targets)
      targets[dest].tileset:tile(i).image = image
    end)
  end

  function stage.newTile(layer,content)
    local dest, info = resolve(layer)
    local spec = sprite.spec
    spec.width,spec.height = info.size.width,info.size.height
    local base = Image(spec)
    base:clear(base.spec.transparentColor)
    local image = artwork(base,content)
    local index = info.count
    info.count = index+1
    plan.tilemaps = true
    queue(function(target,targets)
      local set = targets[dest].tileset
      assert(#set == index, "Tileset changed")
      target:newTile(set).image = image
    end)
    return index
  end

  function stage.newTileCel(layer,at,paint)
    local dest, info = resolve(layer)
    at = frame(at)
    local count,image = paintMap(sprite,nil,info.size,info.count,selection(),paint)
    plan.tilemaps = true
    queue(function(target,targets)
      local layer = targets[dest]
      assert(not layer:cel(at), "Destination already has a cel")
      target:newCel(layer,at,image)
    end)
    return count
  end

  function stage.tiles(cel,paint)
    assert(cel and cel.sprite == sprite and cel.layer.isTilemap, "Expected a tilemap cel")
    local dest, info = resolve(cel.layer)
    local n, image, pos = paintMap(sprite,cel,info.size,info.count,selection(),paint)
    if not image then return 0 end
    if not links then
      links = {}
      for _,item in ipairs(sprite.cels) do
        local id = item.image.id
        links[id] = (links[id] or 0)+1
      end
    end
    local id = cel.image.id
    assert(links[id] == 1, "Linked tilemap cels are unsupported")
    assert(not edited[id], "Duplicate tilemap edit")
    edited[id] = true
    local ref = {layer=dest,frame=cel.frameNumber}
    plan.celSources = plan.celSources or {}
    table.insert(plan.celSources,ref)
    plan.tilemaps = true
    queue(function(_,targets,_,sources)
      local target = sources[ref]
      assert(targets[dest]:cel(ref.frame) == target, "Tilemap cel moved or was removed")
      target.image = image
      if target.position ~= pos then target.position = pos end
    end)
    return n
  end
end

return tiles
