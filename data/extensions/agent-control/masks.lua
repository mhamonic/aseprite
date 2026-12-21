-- Work on detached native selections. Only Apply writes the document mask.
local masks = {}
local colors = require "colors"
local selectionType = getmetatable(Selection())

local function copy(mask, canvas)
  assert(getmetatable(mask) == selectionType, "Expected a Selection")
  local result = Selection()
  -- Reading isEmpty or copying an invisible document selection can clear
  -- Aseprite's saved Reselect mask. Its bounds are safe to inspect.
  if not mask.bounds.isEmpty then
    result:select(mask)
    if canvas then result:intersect(canvas) end
  end
  return result
end

local function same(a, b)
  -- Native equality compares the pixels but ignores the mask's origin.
  return a.bounds == b.bounds and (a.bounds.isEmpty or a == b)
end

function masks.validate(plan)
  if plan.selection then
    assert(plan.canvas == plan.sprite.bounds and same(plan.selection,plan.sprite.selection),
           "Canvas or selection changed")
  end
  if plan.maskSources then
    local checked = {}
    for _,src in pairs(plan.maskSources) do
      local cel = src.layer:cel(src.frame)
      assert(cel == src.cel and cel.position == src.position and
             cel.image.id == src.id and cel.image.spec == src.spec,
             "Mask source cel changed")
      if not plan.before and not plan.images[src.id] and not checked[src.id] then
        assert(cel.image.bytes == plan.originals[src.id], "Mask source pixels changed")
        checked[src.id] = true
      end
    end
  end
end

-- Feed every pixel in the area in row order. Reserve the extent with
-- two points outside the crop so adding spans never grows the bitmap.
function masks.builder(area)
  local right = area.x+area.width
  local mask = Selection(area.x-1,area.y-1,1,1)
  mask:add(right,area.y+area.height,1,1)
  local left
  local function record(x,y,hit)
    if hit and not left then left = x end
    if left and (not hit or x == right-1) then
      mask:add(left,y,x-left+(hit and 1 or 0),1)
      left = nil
    end
  end
  local function finish()
    mask:intersect(area)
    return mask
  end
  return record, finish
end

local function fromCel(plan, cel, exact)
  local matches = colors.pixelTest(plan,cel,exact)
  local image, pos = cel.image, cel.position
  plan.snapshot(image)
  plan.maskSources = plan.maskSources or {}
  local key = cel.layer.id .. "/" .. cel.frameNumber
  plan.maskSources[key] = plan.maskSources[key] or {
    cel=cel, layer=cel.layer, frame=cel.frameNumber, position=pos,
    id=image.id, spec=image.spec
  }
  local current = plan.current(cel)
  image,pos = current.image,current.position
  local area = current.bounds & plan.canvas
  if area.isEmpty then return Selection() end
  local record, finish = masks.builder(area)
  local rect = Rectangle(area.x-pos.x,area.y-pos.y,area.width,area.height)
  for pixel in image:pixels(rect) do
    record(pixel.x+pos.x,pixel.y+pos.y,matches(pixel()))
  end
  return finish()
end

local function count(mask, other)
  local b, n, overlap = mask.bounds, 0, 0
  for y=b.y,b.y+b.height-1 do
    for x=b.x,b.x+b.width-1 do
      if mask:contains(x,y) then
        n = n+1
        if other and other:contains(x,y) then overlap = overlap+1 end
      end
    end
  end
  return n, overlap
end

function masks.review(view, sprite, plan)
  local before = copy(sprite.selection,sprite.bounds)
  local after = plan and plan.newSelection or before
  view.liveMask = before
  if plan then
    view.previewMask = after
    if plan.selectionChanged then
      local live, overlap = count(before,after)
      view.live_selected_pixels = live
      view.selected_pixels = plan.selected
      view.selection_pixels_changed = live+plan.selected-2*overlap
    else
      view.selected_pixels = plan.selected or count(before)
      view.live_selected_pixels = view.selected_pixels
      view.selection_pixels_changed = 0
    end
  else
    view.selected_pixels = count(before)
  end
  local b = after.bounds
  if not b.isEmpty then
    view.selection_bounds = {x=b.x,y=b.y,width=b.width,height=b.height}
  end
end

-- A square neighborhood can be processed one axis at a time. At radius r
-- the center and two copies shifted by up to 2r+1 still cover every
-- offset. Grow the radius in logarithmically many native mask operations.
local function resize(source, canvas, radius, expand)
  assert(type(radius) == "number" and math.tointeger(radius) == radius and radius >= 0,
         "Expected a nonnegative integer radius")
  local mask = copy(source,canvas)
  local combine = expand and mask.add or mask.intersect
  radius = math.min(radius,math.max(canvas.width,canvas.height))
  local function axis(dx,dy)
    local r = 0
    while r < radius and not mask.isEmpty do
      local step = math.min(2*r+1,radius-r)
      local shifted, p = copy(mask), mask.origin
      shifted.origin = Point(p.x-step*dx, p.y-step*dy)
      combine(mask,shifted)
      if mask.isEmpty then break end
      shifted.origin = Point(p.x+step*dx, p.y+step*dy)
      combine(mask,shifted)
      if expand then mask:intersect(canvas) end
      r = r+step
    end
  end
  axis(1,0)
  axis(0,1)
  return mask
end

function masks.install(stage, plan, running, regular)
  local temporary
  local function current()
    if not plan.selection then
      plan.canvas = plan.sprite.bounds
      plan.selection = copy(plan.sprite.selection)
    end
    return temporary or plan.newSelection or plan.selection
  end

  function stage.mask(...)
    assert(running(), "Preview finished")
    local selection = current()
    if select("#",...) == 0 then return copy(selection) end
    local cel, exact = ...
    assert(cel and cel.sprite == plan.sprite and cel.layer and regular(cel.layer),
           "Expected a regular raster cel of the active sprite")
    return fromCel(plan,cel,exact)
  end

  function stage.expand(mask, radius)
    assert(running(), "Preview finished")
    return resize(mask,plan.sprite.bounds,radius,true)
  end

  function stage.contract(mask, radius)
    assert(running(), "Preview finished")
    return resize(mask,plan.sprite.bounds,radius,false)
  end

  function stage.invert(mask)
    assert(running(), "Preview finished")
    local canvas = plan.sprite.bounds
    local result = Selection(canvas)
    result:subtract(copy(mask,canvas))
    return result
  end

  function stage.withMask(mask, fn)
    assert(running(), "Preview finished")
    assert(type(fn) == "function", "Expected a masked edit callback")
    local previous = temporary
    local clipped = copy(mask,plan.sprite.bounds)
    assert(not clipped.isEmpty, "Empty mask on canvas")
    temporary = clipped
    local result = table.pack(pcall(fn))
    temporary = previous
    if not result[1] then error(result[2],0) end
    return table.unpack(result,2,result.n)
  end

  local function set(mask, clear)
    assert(running(), "Preview finished")
    assert(not temporary, "Cannot change the selection inside withMask")
    assert(not plan.newSelection, "Duplicate selection")
    local before = current()
    local after = clear and Selection() or copy(mask,plan.canvas)
    assert(clear or not after.isEmpty, "Empty selection on canvas. Use stage.deselect() to clear it")
    plan.newSelection = after
    if not same(before,after) then
      plan.selectionChanged = true
      plan.changes = plan.changes+1
    end
    plan.selected = count(after)
    return plan.selected
  end

  function stage.selection(mask) return set(mask,false) end
  function stage.deselect() return set(nil,true) end

  return current
end

function masks.apply(plan)
  if not plan.selectionChanged then return end
  if plan.newSelection.isEmpty then
    plan.sprite.selection:deselect()
  else
    plan.sprite.selection = plan.newSelection
  end
end

return masks
