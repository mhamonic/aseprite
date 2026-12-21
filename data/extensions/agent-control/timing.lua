-- Compute in integer milliseconds. Native Frame.duration uses seconds.
local animation = require "animation"
local timing = {}
local maxMs = 65535

function timing.duration(sprite,index)
  if index <= #sprite.frames then
    return math.floor(sprite.frames[index].duration*1000+0.5)
  end
end

function timing.set(frame,ms)
  if frame.duration == ms/1000 then return false end
  -- Aseprite truncates seconds * 1000. Stay inside the requested
  -- millisecond even when floating point conversion rounds down.
  frame.duration = (ms+0.01)/1000
  return true
end

-- Scale the original holds proportionally. If any fall outside the
-- native range, pin the shortest or longest first and share the rest
-- of the budget among the remaining frames.
local function proportional(weights,sum,total)
  local times = {}
  local low,high = maxMs,1
  for _,ms in ipairs(weights) do
    low,high = math.min(low,ms),math.max(high,ms)
  end
  if low*total < sum or high*total > maxMs*sum then
    local shorter = total < sum
    local order = {}
    for i=1,#weights do order[i] = i end
    table.sort(order,function(a,b) return weights[a] < weights[b] end)
    local limit = shorter and 1 or maxMs
    for i=1,#order do
      local index = order[shorter and i or #order+1-i]
      local weight = weights[index]
      if weight*total >= sum and weight*total <= maxMs*sum then break end
      times[index] = limit
      total = total-limit
      sum = sum-weight
    end
  end

  -- Carry each fractional remainder into the next duration. This rounds
  -- cumulative boundaries to the nearest ms without rounding every
  -- frame independently or multiplying two potentially large totals.
  local carry = sum//2
  for i,weight in ipairs(weights) do
    if not times[i] then
      local numerator = weight*total+carry
      times[i] = numerator//sum
      carry = numerator%sum
    end
  end
  return times
end

local function schedule(sprite,options)
  local first,last = animation.range(sprite,options)
  local count = last-first+1
  local weights,before = {},0
  for i=first,last do
    local ms = timing.duration(sprite,i)
    weights[#weights+1] = ms
    before = before+ms
  end

  local times,total = {},0
  if options.ms or options.fps then
    for i=1,count do
      local boundary = options.ms and i*options.ms or math.floor(i*1000/options.fps+0.5)
      times[i] = boundary-total
      total = boundary
    end
  else
    total = options.total or math.floor(before/options.speed+0.5)
    assert(total >= count and total <= count*maxMs,
           "Requested duration must allow 1..65535 milliseconds per frame")
    times = proportional(weights,before,total)
  end
  return first,times,before,total
end

local function validate(input)
  assert(type(input) == "table" or
         (type(input) == "userdata" and tostring(input):sub(1,1) == "{"),
         "Expected retiming options")
  local options = {}
  local mode
  for key,value in pairs(input) do
    if key == "speed" or key == "total" or key == "ms" or key == "fps" then
      assert(not mode,"Choose only one of total, speed, ms or fps")
      mode = key
      assert(type(value) == "number" and value > 0 and value < math.huge,
             "Expected a positive finite "..key)
      if key == "ms" or key == "total" then
        assert(math.tointeger(value) == value and (key ~= "ms" or value <= maxMs),
               "Expected whole milliseconds in range")
        value = math.tointeger(value)
      elseif key == "fps" then
        assert(value >= 1000/maxMs and value <= 1000,"Frame rate outside native duration limits")
      end
    else
      assert(key == "tag" or key == "from" or key == "to","Unknown retiming option "..tostring(key))
    end
    options[key] = value
  end
  assert(mode,"Choose total, speed, ms or fps")
  return options
end

function timing.install(stage,plan,timeline,frameIndex)
  function stage.duration(index, ms)
    index = frameIndex(index)
    assert(type(ms) == "number" and math.tointeger(ms) == ms and ms >= 1 and ms <= maxMs,
           "Expected a duration of 1..65535 milliseconds")
    timeline(function(sprite) return timing.set(sprite.frames[index],ms) end)
  end

  function stage.retime(input)
    local options = validate(input)
    local first,times
    timeline(function(sprite)
      -- Resolve tags and durations after any earlier staged edits. Keep
      -- only numbers for subsequent playback, review, export and Apply.
      if not times then
        assert(sprite ~= plan.sprite,"Retiming requires a preview")
        local before,total
        first,times,before,total = schedule(sprite,options)
        plan.retimeCount = (plan.retimeCount or 0)+1
        if plan.retimeCount == 1 then
          plan.retimeSummary = "Retime "..#times..(#times == 1 and " frame" or " frames")..
                               " from "..before.." to "..total.." ms"
        else
          plan.retimeSummary = "Retime "..plan.retimeCount.." ranges"
        end
      end
      local changed = 0
      for i,ms in ipairs(times) do
        if timing.set(sprite.frames[first+i-1],ms) then changed = changed+1 end
      end
      return changed
    end)
    plan.tilemaps = true
  end
end

return timing
