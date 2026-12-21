-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()
local function request(input)
  return handle(json.encode(input))
end

local function loop(options)
  options.op = "inspect"
  options.checks = {"loop"}
  local reply = request(options)
  assert(reply.ok,reply.error)
  return reply.report.loop
end
local sprite = Sprite(12,4)
local layer = app.layer
app.image:drawPixel(0,0,0xffffffff)
local still = loop{}
assert(still.jumps==0 and still.transitions==1 and still.seam.pixels==0)
for i=2,6 do
  sprite:newFrame()
  layer:cel(i).position=Point(i-1,0)
end
local report = loop{}
assert(report.transitions==6 and report.jumps==1 and report.typical_shift==1)
assert(report.seam.from==6 and report.seam.to==1 and report.seam.dx==-5)
assert(report.seam.pixels==2 and report.seam.jump and report.examples[1].from==6)
local tag = sprite:newTag(2,5)
tag.name="Walk"
tag.aniDir=AniDir.REVERSE
report = loop{tag="Walk",limit=0}
assert(report.seam.from==2 and report.seam.to==5 and report.seam.dx==3)
assert(report.seam.jump and not report.examples)
tag.aniDir=AniDir.PING_PONG
report = loop{tag="Walk"}
assert(report.transitions==6 and report.seam.from==3 and report.seam.to==2)
assert(report.jumps==0 and report.seam.dx==-1)
tag.aniDir=AniDir.PING_PONG_REVERSE
report = loop{tag="Walk"}
assert(report.transitions==6 and report.seam.from==4 and report.seam.to==5)
assert(report.jumps==0 and report.seam.dx==1)
local steps = sprite.undoHistory.undoSteps
local result,id = request{op="run",program="stage.align{edge='left'}",inspect={checks={"loop"}}}
assert(result.ok,result.error)
assert(result.report.loop.seam.pixels==0 and result.report.loop.jumps==0)
assert(loop{preview_id=id}.jumps==0 and loop{}.jumps==1)
assert(sprite.undoHistory.undoSteps==steps)
layer:cel(1).image:drawPixel(1,0,0xffffffff)
assert(not request{op="inspect",preview_id=id,checks={"loop"}}.ok)
sprite:close()

-- A flash on an otherwise steady animation produces two pixel jumps.
sprite = Sprite(6,6)
app.image:clear(0xffffffff)
for i=2,7 do sprite:newFrame() end
sprite.layers[1]:cel(4).image:clear(0xff0000ff)
report = loop{limit=1}
assert(report.jumps==2 and #report.examples==1)
assert(report.examples[1].pixels==36 and report.seam.pixels==0)
sprite:close()
