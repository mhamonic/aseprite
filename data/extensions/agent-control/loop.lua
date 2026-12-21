-- Compare one cycle in playback order. Keep only the previous and first
-- composites. A ping-pong return uses the same deltas in reverse.
local feedback = require "feedback"
local loop = {}

local function transition(a,b)
  local item = {from=a.frame,to=b.frame,pixels=feedback.changedPixels(a.image,b.image)}
  if a.x and b.x then
    item.dx,item.dy = b.x-a.x,b.y-a.y
  end
  return item
end

local function reverse(item)
  return {from=item.to,to=item.from,pixels=item.pixels,
          dx=item.dx and -item.dx,dy=item.dy and -item.dy}
end

local function shift(item)
  if not item.dx then return 0 end
  return math.max(math.abs(item.dx),math.abs(item.dy))
end

local function median(values)
  table.sort(values)
  return values[(#values+1)//2]
end

local function summarize(steps,limit)
  local pixels,shifts = {},{}
  for i,item in ipairs(steps) do
    pixels[i],shifts[i] = item.pixels,shift(item)
  end
  local typical,move = median(pixels),median(shifts)
  local report = {transitions=#steps,seam=steps[#steps],typical_pixels=typical,
                  typical_shift=move,jumps=0}
  for _,item in ipairs(steps) do
    item.jump = item.pixels > 2*typical or shift(item) > 2*move
    if item.jump then
      report.jumps = report.jumps+1
      if report.jumps <= limit then
        report.examples = report.examples or {}
        report.examples[#report.examples+1] = item
      end
    end
  end
  return report
end

function loop.begin(direction,limit)
  local first,previous
  local steps = {}
  local function visit(frame,image,bounds)
    local current = {frame=frame,image=image}
    if not bounds.isEmpty then
      current.x = bounds.x+(bounds.width-1)//2
      current.y = bounds.y+(bounds.height-1)//2
    end
    if previous then steps[#steps+1] = transition(previous,current) end
    first,previous = first or current,current
  end
  local function finish()
    if direction == AniDir.REVERSE or direction == AniDir.PING_PONG_REVERSE then
      local backward = {}
      for i=#steps,1,-1 do backward[#backward+1] = reverse(steps[i]) end
      steps = backward
      first,previous = previous,first
    end
    if #steps > 0 and (direction == AniDir.PING_PONG or direction == AniDir.PING_PONG_REVERSE) then
      for i=#steps,1,-1 do steps[#steps+1] = reverse(steps[i]) end
    else
      steps[#steps+1] = transition(previous,first)
    end
    return summarize(steps,limit)
  end
  return visit,finish
end

return loop
