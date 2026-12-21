-- Each transform reads its input snapshot. A detached destination allows
-- moves and copies to overlap without sampling previously written pixels.
local masks = require "masks"
local transform = {}

function transform.optionsFor(input)
  assert(type(input) == "table" or
         (type(input) == "userdata" and tostring(input):sub(1,1) == "{"),
         "Expected transform options")
  local options = {dx=0,dy=0,rotate=0}
  for key,value in pairs(input) do
    if key == "dx" or key == "dy" or key == "width" or key == "height" then
      local min = (key == "dx" or key == "dy") and -0x80000000 or 1
      assert(type(value) == "number" and math.tointeger(value) == value and
             value >= min and value <= 0x7fffffff, "Invalid integer "..key)
      value = math.tointeger(value)
    elseif key == "rotate" then
      assert(type(value) == "number" and value > -math.huge and value < math.huge,
             "Expected a finite angle in degrees")
    elseif key == "scale" then
      assert(type(value) == "number" and value > 0 and value < math.huge, "Invalid scale")
    elseif key == "flip" then
      assert(value == "x" or value == "y" or value == "both", "Expected flip x, y or both")
    elseif key == "anchor" then
      assert(value == "center" or value == "topLeft", "Expected center or topLeft anchor")
    elseif key == "clip" or key == "copy" or key == "select" then
      assert(type(value) == "boolean", "Expected boolean "..key)
    else
      error("Unknown transform option "..tostring(key))
    end
    options[key] = value
  end
  assert(not (options.scale and (options.width or options.height)), "Use scale or dimensions")
  return options
end

-- Use exact coefficients for right angles, including negative turns.
local turns = {
  [0]={1,0}, [90]={0,1}, [180]={-1,0}, [270]={0,-1}
}

local function geometry(box, canvas, options)
  local angle = options.rotate%360
  local turn = turns[angle]
  local c = turn and turn[1] or math.cos(math.rad(angle))
  local s = turn and turn[2] or math.sin(math.rad(angle))
  local sw, sh = box.width, box.height
  local w, h = options.width or sw, options.height or sh
  if options.scale then
    w = math.max(1,math.floor(sw*(options.scale+0.0)+0.5))
    h = math.max(1,math.floor(sh*(options.scale+0.0)+0.5))
  end
  assert(w <= 0x7fffffff and h <= 0x7fffffff, "Scaled dimensions are too large")
  local width = math.ceil(math.abs(c)*w + math.abs(s)*h)
  local height = math.ceil(math.abs(s)*w + math.abs(c)*h)
  -- A rotated 1x1 box otherwise rounds to 2x2, whose four sample
  -- centers all miss the single source pixel.
  if w == 1 and h == 1 then width, height = 1, 1 end
  local left, top = box.x+options.dx, box.y+options.dy
  if options.anchor == "center" then
    left, top = left+(sw-width)//2, top+(sh-height)//2
  end
  local right, bottom = left+width, top+height
  assert(options.clip or (left>=0 and top>=0 and right<=canvas.width and bottom<=canvas.height),
         "Transform leaves the canvas")
  local x0, y0 = math.max(0,left), math.max(0,top)
  local x1, y1 = math.min(canvas.width,right), math.min(canvas.height,bottom)
  assert(x1>x0 and y1>y0, "Transform is outside the canvas")
  local flipX = options.flip == "x" or options.flip == "both"
  local flipY = options.flip == "y" or options.flip == "both"
  local centerX, centerY = left+(width-1)/2, top+(height-1)/2
  -- Map destination pixel centers back to the source in one pass.
  -- Only one nearest-neighbor sample is taken, even for combined edits.
  local function sample(x,y)
    local u, v = x-centerX, y-centerY
    local sx = math.floor((c*u+s*v+w/2)*sw/w)
    local sy = math.floor((c*v-s*u+h/2)*sh/h)
    if sx<0 or sy<0 or sx>=sw or sy>=sh then return end
    if flipX then sx = sw-1-sx end
    if flipY then sy = sh-1-sy end
    return box.x+sx, box.y+sy
  end
  return Rectangle(x0,y0,x1-x0,y1-y0), sample
end

-- Prepare the source just once when generating a sequence of poses.
function transform.prepare(stage, cel, current)
  local canvas = cel.sprite.bounds
  local source = stage.mask(cel)
  if source.isEmpty then return end
  local mask = stage.mask()
  if not mask.isEmpty then
    mask:intersect(canvas)
    if mask.isEmpty then return end
    source:intersect(mask)
    if source.isEmpty then return end
  end
  cel = current or cel
  return {source=source, box=mask.isEmpty and source.bounds or mask.bounds,
          canvas=canvas, old=cel.bounds, original=cel.image, clear=cel.sprite.transparentColor}
end

function transform.render(prepared, options)
  local source = prepared.source
  local b = source.bounds
  local dest, sample = geometry(prepared.box,prepared.canvas,options)
  local old, original = prepared.old, prepared.original
  local bounds = old | dest
  local clear = original.colorMode == ColorMode.INDEXED and prepared.clear or 0
  -- A manually supplied cel image can have a different mask index from
  -- its sprite. Use the document's transparent value in all new space.
  local spec = original.spec
  spec.width, spec.height, spec.transparentColor = bounds.width, bounds.height, clear
  local image = Image(spec)
  image:clear(clear)
  image:drawImage(original,Point(old.x-bounds.x,old.y-bounds.y),255,BlendMode.SRC)
  if not options.copy then
    for y=b.y,b.y+b.height-1 do
      for x=b.x,b.x+b.width-1 do
        if source:contains(x,y) then image:drawPixel(x-bounds.x,y-bounds.y,clear) end
      end
    end
  end
  local record, finish
  if options.select then record, finish = masks.builder(dest) end
  local n = 0
  for y=dest.y,dest.y+dest.height-1 do
    for x=dest.x,dest.x+dest.width-1 do
      local sx, sy = sample(x,y)
      local hit = sx and source:contains(sx,sy)
      if record then record(x,y,hit) end
      if hit then
        local pixel = original:getPixel(sx-old.x,sy-old.y)
        image:drawPixel(x-bounds.x,y-bounds.y,pixel)
        n = n+1
      end
    end
  end
  assert(n > 0, "Transform would discard all selected artwork")
  -- Empty margins in the selection define the pivot, but don't grow a
  -- cropped cel. Retain the full original extent, including off-canvas data.
  local previous = Rectangle(old.x-bounds.x,old.y-bounds.y,old.width,old.height)
  local crop = previous | image:shrinkBounds()
  if crop ~= image.bounds then image = Image(image,crop) end
  return n, image, Point(bounds.x+crop.x,bounds.y+crop.y), finish and finish()
end

function transform.single(stage,cel,input,current)
  local options = transform.optionsFor(input)
  local prepared = transform.prepare(stage,cel,current)
  if not prepared then return 0 end
  local n, image, pos, selection = transform.render(prepared,options)
  if selection then stage.selection(selection) end
  return n, image, pos
end

return transform
