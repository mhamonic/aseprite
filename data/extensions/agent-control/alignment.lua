-- Measure the proposed animation once. Replay only native cel positions
-- on later previews and Apply, even when earlier steps added the artwork.
local animation = require "animation"
local inspection = require "inspection"
local render = require "render"
local structure = require "structure"
local alignment = {}

-- On the disposable copy, isolate a layer or group using Aseprite's own
-- compositor. Restore its siblings before the next staged operation.
local function isolate(sprite,layer)
  local hidden = {}
  while layer and layer ~= sprite do
    assert(layer.isVisible and layer.opacity ~= 0,"Alignment target is hidden")
    local parent = layer.parent
    for _,other in ipairs(parent.layers) do
      if other ~= layer and other.isVisible then
        hidden[#hidden+1] = other
        other.isVisible = false
      end
    end
    layer = parent
  end
  return hidden
end

local function collect(layers,frame,dx,dy,canvas,moves,byImage)
  for slot,entry in ipairs(layers) do
    local layer = entry.layer
    local cel = entry.visible and layer:cel(frame)
    if cel and cel.opacity > 0 then
      assert(not layer.isBackground and not layer.isTilemap and not layer.isReference,
             "Scope alignment to a raster layer or group")
      local image = cel.image
      local ink = image:shrinkBounds()
      if not ink.isEmpty then
        assert(entry.editable,"Alignment would move a locked layer or group")
        local pos = cel.position
        local x,y = pos.x+ink.x,pos.y+ink.y
        assert(x+math.min(dx,0) >= 0 and x+ink.width+math.max(dx,0) <= canvas.width and
               y+math.min(dy,0) >= 0 and y+ink.height+math.max(dy,0) <= canvas.height,
               "Alignment would clip artwork or move clipped pixels on frame "..frame)
        local target = Point(pos.x+dx,pos.y+dy)
        local move = byImage[image.id]
        if not move then
          move = {slot=slot,frame=frame,position=target,links=0}
          byImage[image.id] = move
          moves[#moves+1] = move
        end
        assert(move.position == target,"Linked cels need different alignment offsets")
        move.links = move.links+1
      end
    end
  end
end

local function coordinates(sprite,first,last,options)
  local values,samples = {},{}
  local reference,target = options.reference,options.target
  if reference and reference ~= "median" then
    assert(reference >= first and reference <= last,"Reference frame must be in the alignment range")
  end
  for frame=first,last do
    local bounds = render.composite(sprite,frame):shrinkBounds()
    if not bounds.isEmpty then
      local value = options.anchor(bounds)
      values[frame] = value
      if reference == "median" then samples[#samples+1] = value end
      if not reference and not target then target = value end
    end
  end
  if reference == "median" then
    table.sort(samples)
    target = samples[(#samples+1)//2]
  elseif reference then
    target = assert(values[reference],"Empty alignment reference frame")
  end
  return values,target
end

local function measure(sprite,layer,options,report)
  local first,last = animation.range(sprite,options)
  local hidden = isolate(sprite,layer)
  local layers = structure.imageLayers(sprite)
  local moves,byImage = {},{}
  local values,target = coordinates(sprite,first,last,options)
  for frame=first,last do
    local value = values[frame]
    if value then
      local delta = target-value
      if math.abs(delta) > options.maxShift then
        report.skipped = report.skipped+1
      elseif math.abs(delta) > options.tolerance then
        local horizontal = options.horizontal
        collect(layers,frame,horizontal and delta or 0,horizontal and 0 or delta,
                sprite.bounds,moves,byImage)
        report.frames[frame] = true
      end
    end
  end
  -- A position belongs to every linked exposure. Count even hidden,
  -- out-of-range and stationary exposures before moving a shared cel.
  for _,cel in ipairs(sprite.cels) do
    local move = byImage[cel.image.id]
    if move then
      move.links = move.links-1
      assert(move.links >= 0,"Alignment would also move another linked cel")
    end
  end
  for _,other in ipairs(hidden) do other.isVisible = true end
  return moves
end

local fields = {edge=true,tag=true,from=true,to=true,reference=true,target=true,
                tolerance=true,maxShift=true,layer=true}

local function integer(value,default,min,max,key)
  if value == nil then return default end
  assert(type(value) == "number" and math.tointeger(value) == value and
         value >= min and value <= max,"Invalid alignment "..key)
  return math.tointeger(value)
end

function alignment.install(stage,plan,queue,layerKey)
  function stage.align(input)
    if input == nil then input = {} end
    assert(type(input) == "table" or
           (type(input) == "userdata" and tostring(input):sub(1,1) == "{"),
           "Expected alignment options")
    local options = {}
    for key,value in pairs(input) do
      assert(fields[key],"Unknown alignment option "..tostring(key))
      options[key] = value
    end
    options.anchor,options.horizontal = inspection.anchor(options.edge)
    local length = options.horizontal and plan.sprite.width or plan.sprite.height
    options.target = integer(options.target,nil,0,length-1,"target")
    if options.reference ~= "median" then
      options.reference = integer(options.reference,nil,1,65535,"reference")
    end
    assert(not (options.reference and options.target),"Choose reference or target")
    options.tolerance = integer(options.tolerance,0,0,0x7fffffff,"tolerance")
    options.maxShift = integer(options.maxShift,0x7fffffff,options.tolerance,0x7fffffff,"maxShift")
    local key
    if options.layer ~= nil then key = layerKey(options.layer) end
    local moves
    queue(function(sprite,targets)
      if not moves then
        assert(sprite ~= plan.sprite,"Alignment requires a preview")
        moves = measure(sprite,key and targets[key],options,plan.alignment)
      end
      local layers = structure.imageLayers(sprite)
      for _,move in ipairs(moves) do
        layers[move.slot].layer:cel(move.frame).position = move.position
      end
      return #moves
    end)
    plan.tilemaps = true
    plan.alignment = plan.alignment or {frames={},skipped=0}
  end
end

function alignment.summary(report)
  local count = 0
  for _ in pairs(report.frames) do count = count+1 end
  local text = "Align "..count..(count == 1 and " frame" or " frames")
  if report.skipped > 0 then text = text.." ("..report.skipped.." over maxShift)" end
  return text
end

return alignment
