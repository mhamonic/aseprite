-- Inspect native composites without returning pixels to the client.
local render = require "render"
local animation = require "animation"
local loop = require "loop"
local inventory = require "inventory"
local inspection = {}
local pc = app.pixelColor
local alpha = pc.rgbaA
local samples = {
  empty=function(frame) return frame end,
  unused=function(frame,index) return {palette_frame=frame,index=index} end,
  strays=function(frame,x,y) return {frame=frame,x=x,y=y} end,
  duplicates=function(frame,match) return {frame=frame,match=match} end,
  alignment=function(frame,delta) return {frame=frame,delta=delta} end
}
local edges = {
  left=function(r) return r.x end, right=function(r) return r.x+r.width-1 end,
  top=function(r) return r.y end, bottom=function(r) return r.y+r.height-1 end,
  centerX=function(r) return r.x+(r.width-1)//2 end,
  centerY=function(r) return r.y+(r.height-1)//2 end
}

-- Inspection and alignment use the same inclusive pixel coordinates.
function inspection.anchor(edge)
  if edge == nil then edge = "bottom" end
  assert(edges[edge], "Unknown alignment edge")
  return edges[edge],edge == "left" or edge == "right" or edge == "centerX"
end

local function checks(list)
  if list == nil then return samples end
  assert(type(list) == "userdata" and tostring(list):sub(1,1) == "[" and #list>0,
         "Expected a nonempty array of checks")
  local selected = {}
  for i=1,#list do
    local name = list[i]
    assert((samples[name] or name == "loop" or name == "structure") and not selected[name],
           "Unknown or repeated inspection check")
    selected[name] = true
  end
  return selected
end

local function integer(value,default,max)
  if value == nil then return default end
  assert(type(value) == "number" and math.tointeger(value) == value and value >= 0 and value <= max,
         "Expected an integer from 0 to "..max)
  return math.tointeger(value)
end

-- Track palette entries, not every distinct color in a truecolor image.
-- A linked image can refer to different swatches on different frames.
function inspection.unused(sprite,first,last,record)
  local indexed = sprite.colorMode == ColorMode.INDEXED
  local gray = sprite.colorMode == ColorMode.GRAY
  local palettes,entries,byFrame = sprite.palettes,{},{}
  local missingFromTiles = {}
  for i=1,#palettes do
    local palette = palettes[i]
    local start = math.max(first,palette.frameNumber)
    local stop = i<#palettes and math.min(last,palettes[i+1].frameNumber-1) or last
    if start <= stop then
      local entry = {frame=palette.frameNumber, size=#palette, values={}, missing={}, seen={}}
      entries[#entries+1] = entry
      for frame=start,stop do byFrame[frame] = entry end
      for index=0,#palette-1 do
        if not indexed or index ~= sprite.transparentColor then
          local value = indexed and index or palette:getColor(index).rgbaPixel
          entry.values[index] = value
          entry.missing[value],missingFromTiles[value] = true,true
        end
      end
    end
  end
  local function remove(image,missing)
    if not next(missing) then return end
    for pixel in image:pixels() do
      local value = pixel()
      if gray then
        local v = pc.grayaV(value)
        value = pc.rgba(v,v,v,pc.grayaA(value))
      end
      if missing[value] then
        missing[value] = nil
        if not next(missing) then break end
      end
    end
  end
  for _,cel in ipairs(sprite.cels) do
    local entry = byFrame[cel.frameNumber]
    if entry and not cel.layer.isTilemap then
      local image = cel.image
      if not entry.seen[image.id] then
        entry.seen[image.id] = true
        remove(image,entry.missing)
      end
    end
  end
  -- A tile can be placed on any frame. Tile zero is reserved for empty cells.
  local sets = sprite.tilesets
  for i=1,#sets do
    local set = sets[i]
    if set then
      for j=1,#set-1 do remove(set:tile(j).image,missingFromTiles) end
    end
  end
  for _,entry in ipairs(entries) do
    for index=0,entry.size-1 do
      local value = entry.values[index]
      if entry.missing[value] and missingFromTiles[value] then
        record("unused",entry.frame,index)
      end
    end
  end
end

local function isolated(image,x,y,w,h)
  for row=math.max(0,y-1),math.min(h-1,y+1) do
    for col=math.max(0,x-1),math.min(w-1,x+1) do
      if (row ~= y or col ~= x) and alpha(image:getPixel(col,row)) > 0 then return false end
    end
  end
  return true
end

function inspection.scan(image,bounds,stray,hash)
  local width,height = image.width,image.height
  local key,prevX,prevY = 0,-2,-2
  for pixel in image:pixels(bounds) do
    local value = pixel()
    if hash then key = key*31+value end
    if stray and alpha(value)>0 then
      -- Only the start of a visible horizontal run can be isolated.
      local x,y = pixel.x,pixel.y
      if (y ~= prevY or x ~= prevX+1) and isolated(image,x,y,width,height) then
        stray(x,y)
      end
      prevX,prevY = x,y
    end
  end
  return key
end

-- Store a short key and frame numbers for each distinct composite.
-- Re-render candidates to confirm every match with native pixel equality.
local function duplicate(sprite, seen, key, frame, image)
  local candidates = seen[key]
  if not candidates then
    seen[key] = {frame}
    return
  end
  for _,previous in ipairs(candidates) do
    if image:isEqual(render.composite(sprite,previous)) then return previous end
  end
  candidates[#candidates+1] = frame
end

local function inspect(sprite, options, selected, limit, edge, tolerance, offset)
  local first,last,direction = animation.range(sprite,options)
  local report = {width=sprite.width, height=sprite.height, first=first, last=last,
                  frames=last-first+1, duration_ms=0}
  for name in pairs(selected) do report[name] = 0 end
  local function record(check,...)
    report[check] = report[check]+1
    if report[check] > limit then return end
    report.examples = report.examples or {}
    local list = report.examples[check] or {}
    list[#list+1] = samples[check](...)
    report.examples[check] = list
  end

  local visit,finish
  if selected.loop then visit,finish = loop.begin(direction,limit) end
  local seen = {}
  local function scan(frame)
    local image = render.composite(sprite,frame)
    local bounds = image:shrinkBounds()
    if visit then visit(frame,image,bounds) end
    if bounds.isEmpty then
      if selected.empty then record("empty",frame) end
      return
    end
    if selected.alignment then
      local value = edges[edge](bounds)
      if not report.baseline then report.baseline = {edge=edge,frame=frame,value=value} end
      local delta = value-report.baseline.value
      if math.abs(delta) > tolerance then record("alignment",frame,delta) end
    end
    if not selected.strays and not selected.duplicates then return end
    local function stray(x,y) record("strays",frame,x,y) end
    local key = inspection.scan(image,bounds,selected.strays and stray,selected.duplicates)
    if selected.duplicates then
      local match = duplicate(sprite,seen,tostring(bounds).."/"..key,frame,image)
      if match then record("duplicates",frame,match) end
    end
  end
  local visual = selected.loop or selected.duplicates or selected.strays or selected.alignment or selected.empty
  for i=first,last do
    report.duration_ms = report.duration_ms+render.duration(sprite,i)
    if visual then scan(i) end
  end
  if selected.structure then
    report.structure = inventory.scan(sprite,first,last,limit,offset)
  end
  if finish then report.loop = finish() end
  if selected.unused then inspection.unused(sprite,first,last,record) end
  return report
end

-- Check the request before running any program. Resolve the timeline on
-- the inspected sprite, which can include newly staged frames and tags.
local fields = {checks=true,limit=true,offset=true,from=true,to=true,tag=true,edge=true,tolerance=true}
function inspection.prepare(options, nested)
  if options == true then
    options = {}
  else
    assert(type(options) == "userdata" and tostring(options):sub(1,1) == "{",
           "Expected true or an object of inspection options")
  end
  for key in pairs(options) do
    assert(fields[key] or (not nested and (key == "op" or key == "preview_id")),
           "Unknown inspection option "..key)
  end
  local selected = checks(options.checks)
  local limit = integer(options.limit,2,16)
  assert(selected.structure or options.offset == nil, "Offset requires the structure check")
  local offset = integer(options.offset,0,0x7fffffff)
  local tolerance = integer(options.tolerance,0,0x7fffffff)
  local edge = options.edge
  if edge == nil then edge = "bottom" end
  inspection.anchor(edge)
  assert(selected.alignment or (options.edge == nil and options.tolerance == nil),
         "Edge and tolerance require the alignment check")
  return function(sprite) return inspect(sprite,options,selected,limit,edge,tolerance,offset) end
end

return inspection
