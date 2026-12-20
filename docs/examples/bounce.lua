-- Start with a blank 48x48 RGB sprite. The tag plays the descent in reverse.
assert(sprite.colorMode == ColorMode.RGB and sprite.width >= 48 and sprite.height >= 48,
       "Use an RGB sprite at least 48x48")
local height = args.height or 20
assert(height >= 1 and height <= sprite.height-25, "Jump height exceeds the canvas")

local rgb = app.pixelColor.rgba
local ink, white = rgb(38,22,75), rgb(255,255,236)
local ramp = {rgb(255,236,144), rgb(255,185,85), rgb(251,112,82), rgb(188,62,113)}
local cx, floor = sprite.width//2, sprite.height-6
local group = stage.newGroup("Bounce")
local shadow = stage.newLayer("Shadow", group)
local body = stage.newLayer("Jelly", group)
local first = #sprite.frames+1

for i=0,8 do
  local f = stage.newFrame()
  stage.duration(f, i == 0 and 90 or i == 8 and 110 or 50)
  -- Start compressed, stretch on takeoff, then slow under gravity.
  local t = math.max(0,i-1)/7
  local lift = math.floor(height*t*(2-t)+0.5)
  local rx = i == 0 and 12 or i == 1 and 9 or i <= 4 and 7 or 8
  local ry = math.floor(64/rx+0.5)
  local cy = floor-lift-ry
  stage.newCel(shadow, f, function(d)
    local r = 11-math.floor(5*lift/height)
    d:ellipse(cx-r,floor-1,r*2+1,5,rgb(109,88,167,150),true)
  end)
  stage.newCel(body, f, function(d)
    d:ellipse(cx-rx,cy-ry,2*rx+1,2*ry+1,ramp[1],true)
    d:shade(cx-rx,cy-ry,2*rx+1,2*ry+1,ramp)
    d:outline(ink)
    d:line(cx-4,cy-ry+2,cx-2,cy-ry+2,white)
    d:pixel(cx-5,cy-ry+3,white)
    for _,x in ipairs{cx-3,cx+3} do
      if i == 0 then
        d:line(x-1,cy,x+1,cy,ink)
      else
        d:line(x,cy-1,x,cy+1,ink)
      end
    end
    d:pixel(cx-1,cy+1,ink)
    d:pixel(cx,cy+2,ink)
    d:pixel(cx+1,cy+1,ink)
  end)
end
stage.newTag("Bounce", first, first+8, {aniDir=AniDir.PING_PONG, color=Color(251,112,82)})
return "Bounce on frames " .. first .. " to " .. (first+8)
