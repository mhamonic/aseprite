-- Work only with detached RGBA composites. Keep measurements at source
-- resolution and convert crop coordinates back to the sprite for clients.
local feedback = {}
local legend = {
  {label="Added", color=Color(51,229,179)},
  {label="Removed", color=Color(255,95,132)},
  {label="Modified", color=Color(255,197,77)},
  {label="Mixed", color=Color(255,255,255)}
}

local alpha = app.pixelColor.rgbaA
local function category(old, new)
  if alpha(old) == 0 and alpha(new) ~= 0 then return 1 end
  if alpha(new) == 0 and alpha(old) ~= 0 then return 2 end
  return 3
end

local function changes(a, b, visit)
  if a == b or a:isEqual(b) then return end
  local left, right = a.bytes, b.bytes
  local stride, width = a.rowStride, a.width * 4
  for y=0,a.height-1 do
    local start = y * stride + 1
    local last = start + width - 1
    if left:sub(start, last) ~= right:sub(start, last) then
      for pos=start,last,4 do
        local old, new = string.unpack("I4", left, pos), string.unpack("I4", right, pos)
        if old ~= new then visit((pos-start)//4, y, old, new) end
      end
    end
  end
end

function feedback.changedPixels(a,b)
  local count = 0
  changes(a,b,function() count = count+1 end)
  return count
end

local function measure(view, options)
  local live, preview = view.live, view.preview
  local left, top, right, bottom = live.width, live.height, -1, -1
  local count, added, removed = 0, 0, 0
  local stats = options.mode == "stats"
  changes(live, preview, function(x,y,old,new)
    count = count+1
    if stats or options.auto then
      if x < left then left = x end
      if x > right then right = x end
      if y < top then top = y end
      if y > bottom then bottom = y end
    end
    if stats then
      local kind = category(old, new)
      if kind == 1 then added = added+1
      elseif kind == 2 then removed = removed+1 end
    end
  end)
  view.pixels_changed = count
  if stats then
    view.added, view.removed, view.modified = added, removed, count-added-removed
    if count > 0 then
      local origin = view.region or {x=0, y=0}
      view.changed_bounds = {x=origin.x+left, y=origin.y+top, width=right-left+1, height=bottom-top+1}
    end
  end
  if options.auto and count > 0 then
    local pad = options.padding
    left, top = math.max(0, left-pad), math.max(0, top-pad)
    right, bottom = math.min(live.width-1, right+pad), math.min(live.height-1, bottom+pad)
    local area = Rectangle(left,top,right-left+1,bottom-top+1)
    view.region = {x=area.x, y=area.y, width=area.width, height=area.height}
    if area ~= live.bounds then
      view.live, view.preview = Image(live, area), Image(preview, area)
    end
  end
end

local function fit(image, width, height)
  if not width then return image end
  local scale = math.min(width/image.width, (height or width)/image.height)
  if scale >= 1 then return image end
  local copy = image:clone()
  copy:resize(math.max(1, math.floor(image.width * scale + 0.5)),
              math.max(1, math.floor(image.height * scale + 0.5)))
  return copy
end

local function compare(view, limit)
  -- Scale each side separately so the divider stays exactly one pixel.
  local width = limit and (limit-1)//2
  local a, b = fit(view.live, width, limit), fit(view.preview, width, limit)
  local image = Image(2*a.width+1, a.height, ColorMode.RGB)
  image:drawImage(a, Point(0,0), 255, BlendMode.SRC)
  image:clear(Rectangle(a.width,0,1,a.height), app.pixelColor.rgba(100,116,139))
  image:drawImage(b, Point(a.width+1,0), 255, BlendMode.SRC)
  return image
end

local function highlight(view, limit)
  local preview = view.preview
  local context = fit(preview, limit)
  local w, h = context.width, context.height
  local image = Image(w, h, ColorMode.RGB)
  image:clear(app.pixelColor.rgba(15,20,32))
  image:drawImage(context, Point(0,0), 42)
  local colors, marks = {}, {}
  for i,entry in ipairs(legend) do
    colors[i] = entry.color.rgbaPixel
    marks[colors[i]] = true
  end
  -- Project every changed pixel onto the dimmed preview. Nearest-neighbor
  -- resizing of a finished mask would lose isolated changes.
  local width, height = preview.width, preview.height
  changes(view.live, preview, function(x,y,old,new)
    local color = colors[category(old, new)]
    if w ~= width or h ~= height then
      x, y = (2*x+1)*w//(2*width), (2*y+1)*h//(2*height)
      local current = image:getPixel(x,y)
      if marks[current] and current ~= color then color = colors[4] end
    end
    image:drawPixel(x,y,color)
  end)
  view.legend, view.highlight = legend, image
  return image
end

-- Dim unselected artwork and show a bright edge even on a blank sprite.
-- Project the mask before outlining so single pixels survive a thumbnail.
local function overlay(source, mask, width, limit)
  local context = fit(source,width,limit)
  local w, h = context.width, context.height
  local result = Image(w,h,ColorMode.RGB)
  local rgb = app.pixelColor.rgba
  result:clear(rgb(15,20,32))
  result:drawImage(context,Point(0,0),78)
  if mask.isEmpty then return result end
  local selected = Image(w,h,ColorMode.INDEXED)
  selected:clear(0)
  local b, sw, sh = mask.bounds, source.width, source.height
  for y=b.y,b.y+b.height-1 do
    local row = (2*y+1)*h//(2*sh)
    for x=b.x,b.x+b.width-1 do
      if mask:contains(x,y) then selected:drawPixel((2*x+1)*w//(2*sw),row,1) end
    end
  end
  local bright = Image(w,h,ColorMode.RGB)
  bright:clear(rgb(22,144,135))
  bright:drawImage(context,Point(0,0),200)
  local edge = rgb(77,255,219)
  for pixel in selected:pixels() do
    if pixel() == 1 then
      local x, y = pixel.x, pixel.y
      local border = x==0 or y==0 or x==w-1 or y==h-1 or
                     selected:getPixel(x-1,y)==0 or selected:getPixel(x+1,y)==0 or
                     selected:getPixel(x,y-1)==0 or selected:getPixel(x,y+1)==0
      result:drawPixel(x,y,border and edge or bright:getPixel(x,y))
    end
  end
  return result
end

function feedback.prepare(view, options)
  if options.mode == "mask" then
    local limit = options.limit
    local width = view.preview and limit and (limit-1)//2 or limit
    view.showMask = true
    view.live = overlay(view.live,view.liveMask,width,limit)
    if view.preview then
      view.preview = overlay(view.preview,view.previewMask,width,limit)
      return compare(view)
    end
    return view.live
  elseif options.mode == "palette" then
    if view.preview then return compare(view, options.limit) end
    return fit(view.live, options.limit)
  end
  if view.preview then measure(view, options) end
  if options.mode == "stats" or (options.auto and view.pixels_changed == 0) then return nil end
  if options.mode == "compare" then return compare(view, options.limit) end
  if options.mode == "diff" then return highlight(view, options.limit) end
  return fit(view.preview or view.live, options.limit)
end

return feedback
