-- Draw on a detached image in sprite coordinates. Keep the original cel's
-- off-canvas pixels and grow its bounds only when new paint needs room.
local function integer(n)
  assert(type(n) == "number" and math.tointeger(n) == n and
         n >= -0x80000000 and n <= 0x7fffffff, "Expected integer coordinates")
  return math.tointeger(n)
end

local function box(x, y, w, h)
  x, y, w, h = integer(x), integer(y), integer(w), integer(h)
  assert(w > 0 and h > 0, "Width and height must be positive")
  return x, y, w, h
end

local function round(n)
  return math.floor(n + 0.5)
end

return function(cel, selection, paint)
  local canvas, original = cel.sprite.bounds, cel.bounds
  assert(original:intersects(canvas), "Cannot draw on a completely off-canvas cel")
  local bounds = canvas | original
  local dx, dy = -bounds.x, -bounds.y
  local old = Rectangle(original.x+dx, original.y+dy, original.width, original.height)
  local image = Image(cel.image, Rectangle(-old.x, -old.y, bounds.width, bounds.height))
  local mode, mask = image.colorMode, image.spec.transparentColor
  local maxPixel = (1 << (image.bytesPerPixel * 8)) - 1
  local width, height = canvas.width, canvas.height
  local selected = not selection.isEmpty
  local d = {}

  local function color(c)
    assert(type(c) == "number" and math.tointeger(c) == c and c >= 0 and c <= maxPixel,
           "Expected a native pixel value for this color mode")
    return math.tointeger(c)
  end

  local function inside(x, y)
    return x >= 0 and x < width and y >= 0 and y < height
  end

  local function writable(x, y)
    return inside(x, y) and (not selected or selection:contains(x, y))
  end

  local function visible(c)
    if mode == ColorMode.INDEXED then return c ~= mask end
    if mode == ColorMode.RGB then return app.pixelColor.rgbaA(c) > 0 end
    return app.pixelColor.grayaA(c) > 0
  end

  local function put(x, y, c)
    if writable(x, y) then image:drawPixel(x+dx, y+dy, c) end
  end

  function d:get(x, y)
    x, y = integer(x), integer(y)
    if inside(x, y) then return image:getPixel(x+dx, y+dy) end
  end

  function d:pixel(x, y, c)
    put(integer(x), integer(y), color(c))
  end

  -- Step along the longer axis, clipping the loop before rasterizing.
  -- Sorting the endpoints keeps the same pixels when drawn in reverse.
  local function line(x, y, u, v, c)
    local steep = math.abs(v-y) > math.abs(u-x)
    if steep then x, y, u, v = y, x, v, u end
    if x > u then x, y, u, v = u, v, x, y end
    local slope = u == x and 0 or (v-y)/(u-x)
    for i=math.max(x, 0),math.min(u, (steep and height or width)-1) do
      local j = round(y + slope*(i-x))
      if steep then put(j, i, c) else put(i, j, c) end
    end
  end

  function d:line(x, y, u, v, c)
    line(integer(x), integer(y), integer(u), integer(v), color(c))
  end

  -- Subdivide a quadratic Bezier until its midpoint is within half a
  -- pixel of the straight segment. Skip entirely off-canvas sections.
  local function curve(x, y, cx, cy, u, v, c)
    if math.max(x,cx,u) < -0.5 or math.min(x,cx,u) >= width-0.5 or
       math.max(y,cy,v) < -0.5 or math.min(y,cy,v) >= height-0.5 then return end
    local mx, my = (x+2*cx+u)/4, (y+2*cy+v)/4
    if math.abs(x-2*cx+u) < 2 and math.abs(y-2*cy+v) < 2 then
      line(round(x), round(y), round(u), round(v), c)
    else
      curve(x, y, (x+cx)/2, (y+cy)/2, mx, my, c)
      curve(mx, my, (cx+u)/2, (cy+v)/2, u, v, c)
    end
  end

  function d:curve(x, y, cx, cy, u, v, c)
    curve(integer(x), integer(y), integer(cx), integer(cy), integer(u), integer(v), color(c))
  end

  local function span(left, right, y, c)
    left, right = math.max(0, left), math.min(width-1, right)
    if right < left then return end
    if selected then
      for x=left,right do put(x, y, c) end
    else
      image:clear(Rectangle(left+dx, y+dy, right-left+1, 1), c)
    end
  end

  function d:rect(x, y, w, h, c, filled)
    x, y, w, h = box(x, y, w, h)
    c = color(c)
    assert(filled == nil or type(filled) == "boolean", "Expected boolean filled")
    for j=math.max(0, y),math.min(height-1, y+h-1) do
      if filled or j == y or j == y+h-1 then
        span(x, x+w-1, j, c)
      else
        put(x, j, c)
        put(x+w-1, j, c)
      end
    end
  end

  function d:ellipse(x, y, w, h, c, filled)
    x, y, w, h = box(x, y, w, h)
    c = color(c)
    assert(filled == nil or type(filled) == "boolean", "Expected boolean filled")
    local cx, cy = (w-1)/2, (h-1)/2
    local function intercept(dy)
      -- Square the half-integer radii before dividing to keep exact
      -- half-pixel intersections symmetric on both axes.
      return cx + math.sqrt(cy*cy-dy*dy)*cx/cy
    end
    local function edge(row)
      if row < 0 or row >= h then return -1 end
      if h == 1 then return w-1 end
      -- Include both the rounded x intercept and columns whose rounded
      -- y intercept reaches this row. Circles stay symmetric at the poles.
      local distance = math.abs(row-cy)
      return math.max(round(intercept(distance)),
                      math.floor(intercept(math.max(0, distance-0.5))))
    end
    for j=math.max(0, y),math.min(height-1, y+h-1) do
      local row = j-y
      local right = edge(row)
      local left = w-1-right
      -- The boundary consists of the end pixels and any pixels exposed
      -- by a shorter row above or below.
      local inner = math.min(right-1, edge(row-1), edge(row+1))
      if filled or inner < cx then
        span(x+left, x+right, j, c)
      else
        span(x+left, x+w-2-inner, j, c)
        span(x+inner+1, x+right, j, c)
      end
    end
  end

  function d:circle(x, y, radius, c, filled)
    radius = integer(radius)
    assert(radius >= 0, "Expected a nonnegative radius")
    d:ellipse(integer(x)-radius, integer(y)-radius, 2*radius+1, 2*radius+1, c, filled)
  end

  -- Iterative four-connected scanline fill. Painted pixels mark visited
  -- runs, so no auxiliary image or recursive call per pixel is needed.
  function d:fill(x, y, c)
    x, y, c = integer(x), integer(y), color(c)
    if not writable(x, y) then return end
    local from = image:getPixel(x+dx, y+dy)
    if from == c then return end
    local function matches(i, j)
      return writable(i, j) and image:getPixel(i+dx, j+dy) == from
    end
    local stack = { y*width+x }
    while #stack > 0 do
      local seed = table.remove(stack)
      x, y = seed%width, seed//width
      if matches(x, y) then
        local left, right = x, x
        while matches(left-1, y) do left = left-1 end
        while matches(right+1, y) do right = right+1 end
        span(left, right, y, c)
        for j=y-1,y+1,2 do
          local previous = false
          for i=left,right do
            local hit = matches(i, j)
            if hit and not previous then stack[#stack+1] = j*width+i end
            previous = hit
          end
        end
      end
    end
  end

  function d:outline(c, diagonal)
    c = color(c)
    assert(diagonal == nil or type(diagonal) == "boolean", "Expected boolean diagonal")
    local source = image:clone()
    local function solid(x, y)
      return inside(x, y) and visible(source:getPixel(x+dx, y+dy))
    end
    for y=0,height-1 do
      for x=0,width-1 do
        if writable(x,y) and not solid(x,y) and
           (solid(x-1,y) or solid(x+1,y) or solid(x,y-1) or solid(x,y+1) or
            (diagonal and (solid(x-1,y-1) or solid(x-1,y+1) or
                           solid(x+1,y-1) or solid(x+1,y+1)))) then
          image:drawPixel(x+dx, y+dy, c)
        end
      end
    end
  end

  -- Explicit ramps keep the same discrete palette in every color mode.
  local function ramp(x, y, w, h, colors, axis, shade)
    x, y, w, h = box(x, y, w, h)
    assert(axis == nil or axis == "x" or axis == "y", "Expected gradient axis x or y")
    assert((type(colors) == "table" or type(colors) == "userdata") and #colors >= 2,
           "Expected at least two ramp colors")
    local values = {}
    for i=1,#colors do values[i] = color(colors[i]) end
    local length = math.max(1, (axis == "x" and w or h)-1)
    for j=math.max(0, y),math.min(height-1, y+h-1) do
      for i=math.max(0, x),math.min(width-1, x+w-1) do
        if writable(i,j) and (not shade or visible(image:getPixel(i+dx,j+dy))) then
          local t = (axis == "x" and i-x or j-y) / length
          image:drawPixel(i+dx, j+dy, values[1+round(t*(#values-1))])
        end
      end
    end
  end

  function d:gradient(x, y, w, h, colors, axis)
    ramp(x, y, w, h, colors, axis, false)
  end

  function d:shade(x, y, w, h, colors, axis)
    ramp(x, y, w, h, colors, axis, true)
  end

  paint(d)
  local crop = old | image:shrinkBounds()
  if crop ~= image.bounds then image = Image(image, crop) end
  return image, Point(crop.x-dx, crop.y-dy)
end
