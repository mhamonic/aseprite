-- Freeze all poses during run. Each one samples the same source artwork.
local transform = require "transform"
local tween = {}

local easing = {
  linear=function(t) return t end,
  ["in"]=function(t) return t*t end,
  out=function(t) return t*(2-t) end,
  inOut=function(t)
    if t < 0.5 then return 2*t*t end
    return 1-2*(1-t)*(1-t)
  end
}

local function optionsFor(input, total)
  assert(type(input) == "table" or
         (type(input) == "userdata" and tostring(input):sub(1,1) == "{"),
         "Expected tween options")
  local frames, ms, ease = nil, nil, easing.linear
  local motion = {anchor="center",scale=1}
  for key,value in pairs(input) do
    if key == "frames" then frames = value
    elseif key == "ease" then ease = assert(easing[value], "Unknown easing")
    elseif key == "ms" then
      assert(type(value) == "number" and math.tointeger(value) == value and
             value >= 1 and value <= 65535, "Expected a duration of 1..65535 milliseconds")
      ms = value
    elseif key == "dx" or key == "dy" or key == "rotate" or key == "scale" or
           key == "anchor" or key == "clip" then
      motion[key] = value
    else
      error("Unknown tween option "..tostring(key))
    end
  end
  assert(type(frames) == "number" and math.tointeger(frames) == frames and
         frames >= 2 and frames <= 65535, "Expected 2..65535 frames including the source")
  -- The .aseprite header stores the number of frames in a 16-bit word.
  assert(total+frames-1 <= 65535, "Tween exceeds the .aseprite frame limit")
  return transform.optionsFor(motion), frames, ease, ms
end

local function round(x)
  if x < 0 then return -math.floor(-x+0.5) end
  return math.floor(x+0.5)
end

function tween.prepare(stage, cel, input, total)
  local motion, frames, ease, ms = optionsFor(input,total)
  local prepared = assert(transform.prepare(stage,cel), "No selected artwork to tween")
  local poses, previous = {}, nil
  for i=1,frames-1 do
    local t = ease(i/(frames-1))
    local pose = {
      dx=round(motion.dx*t), dy=round(motion.dy*t),
      rotate=motion.rotate*t,
      scale=(1-t)+motion.scale*t,
      anchor=motion.anchor, clip=motion.clip
    }
    -- Slow motion can round several frames to one pixel position. Keep
    -- one detached image for a hold. Native cel assignment copies it.
    if previous and previous.dx == pose.dx and previous.dy == pose.dy and
       previous.rotate == pose.rotate and previous.scale == pose.scale then
      poses[i] = poses[i-1]
    else
      local _, image, pos = transform.render(prepared,pose)
      poses[i] = {image=image,position=pos}
    end
    previous = pose
  end
  return poses, ms
end

function tween.insert(sprite, layer, first, poses)
  -- Duplicate in timeline order so we never shift the frames we just
  -- inserted. Native duplication holds other layers and copies cel data.
  local function insert()
    for i,pose in ipairs(poses) do
      local previous = layer:cel(first+i-1)
      sprite:newFrame(first+i-1)
      local target = layer:cel(first+i)
      assert(target.image.id ~= previous.image.id, "Could not isolate tween cel")
      target.image = pose.image
      if target.position ~= pose.position then target.position = pose.position end
    end
  end
  -- Only the animated layer needs independent copies. Restore its link
  -- setting even if a native operation fails during preview or Apply.
  if not layer.isContinuous then return insert() end
  layer.isContinuous = false
  local ok, err = pcall(insert)
  layer.isContinuous = true
  if not ok then error(err,0) end
end

return tween
