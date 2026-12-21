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
local function run(args,program)
  return request{op="run",args=args,program=program or "stage.retime(args)"}
end
local function apply(result)
  local reply = request{op="apply",preview_id=result.preview_id}
  assert(reply.ok and reply.applied==result.changes,reply.error)
end
local function check(sprite,ms)
  assert(#sprite.frames==#ms)
  for i,value in ipairs(ms) do assert(sprite.frames[i].duration==value/1000,"frame "..i) end
end

-- Scale a tagged hold to an exact total. The span is counted once in
-- timeline order even when its playback reverses and repeats.
local sprite = Sprite(6,6)
local layer = app.layer
app.image:drawPixel(1,1,0xffffffff)
layer.isContinuous=true
for i=2,5 do sprite:newFrame() end
sprite.frames[3].duration=0.2
local tag = sprite:newTag(2,4)
tag.name="Walk"
tag.aniDir=AniDir.PING_PONG_REVERSE
tag.repeats=2
app.frame=3
local steps = sprite.undoHistory.undoSteps
local image = layer:cel(3).image
local result,id,view = request{op="run",program="stage.retime(args)",
                               args={tag="Walk",total=1001},render=true,frame=3,
                               play="tag",inspect={tag="Walk",limit=0}}
assert(result.ok,result.error)
assert(result.changes==3 and result.summary:find("400") and result.summary:find("1001"))
assert(result.report.duration_ms==1001 and result.report.frames==3)
assert(result.duration_ms==501 and result.live_duration_ms==200 and result.pixels_changed==0)
for _,item in ipairs{{4,250},{3,501},{2,250},{3,501},{4,250}} do
  local shown = view.playback()
  assert(shown.frame==item[1] and shown.duration_ms==item[2])
end
assert(not view.playback())
local review = request{op="render",preview_id=id,frame=2}
assert(review.ok and review.duration_ms==250 and review.live_duration_ms==100)
check(sprite,{100,100,200,100,100})
assert(sprite.undoHistory.undoSteps==steps and app.frame.frameNumber==3 and #app.sprites==1)
apply(result)
check(sprite,{100,250,501,250,100})
assert(sprite.undoHistory.undoSteps==steps+1 and layer:cel(3).image.id==image.id)
assert(layer:cel(1).image.id==image.id and image:getPixel(1,1)==0xffffffff)
assert(tag.fromFrame.frameNumber==2 and tag.toFrame.frameNumber==4)
assert(tag.aniDir==AniDir.PING_PONG_REVERSE and tag.repeats==2)
app.undo()
check(sprite,{100,100,200,100,100})
app.redo()
check(sprite,{100,250,501,250,100})
sprite:close()

-- Every cumulative boundary at 24 fps is within half a millisecond.
-- Twelve individually rounded 42 ms frames would run long.
sprite = Sprite(4,4)
for i=2,26 do sprite:newEmptyFrame() end
steps = sprite.undoHistory.undoSteps
result = run{from=2,to=25,fps=24}
assert(result.ok,result.error)
assert(result.changes==24 and result.summary:find("1000 ms"))
local report = request{op="inspect",preview_id=result.preview_id,from=2,to=25,limit=0}
assert(report.ok and report.report.duration_ms==1000)
apply(result)
local elapsed = 0
for i=1,24 do
  elapsed = elapsed+math.floor(sprite.frames[i+1].duration*1000+0.5)
  assert(elapsed==math.floor(1000*i/24+0.5))
end
assert(sprite.frames[1].duration==0.1 and sprite.frames[26].duration==0.1)
assert(sprite.undoHistory.undoSteps==steps+1)
app.undo()
result = run{from=2,to=25,fps=23.976}
assert(result.ok,result.error)
report = request{op="inspect",preview_id=result.preview_id,from=2,to=25}
assert(report.report.duration_ms==1001)
assert(request{op="discard",preview_id=result.preview_id}.discarded)
assert(sprite.undoHistory.undoSteps==steps)
sprite:close()

-- A speed factor above 1 shortens a sequence. Round the span once,
-- preserve longer holds, and never rewrite unchanged durations.
sprite = Sprite(4,4)
for i=2,5 do sprite:newEmptyFrame() end
sprite.frames[2].duration=0.029
sprite.frames[3].duration=0.06
sprite.frames[4].duration=0.012
steps = sprite.undoHistory.undoSteps
result = run({speed=2,from=2,to=4},[[
  local options={speed=args.speed,from=args.from,to=args.to}
  stage.retime(options)
  options.speed,options.to=0.5,5
]])
assert(result.ok,result.error)
assert(result.changes==3 and result.summary:find("101 to 51 ms"))
apply(result)
check(sprite,{100,15,30,6,100})
app.undo()
result = run{speed=0.5,to=4}
assert(result.ok,result.error)
apply(result)
check(sprite,{200,58,120,24,100})
app.undo()
result = run{ms=29}
assert(result.ok and result.changes==4)
apply(result)
check(sprite,{29,29,29,29,29})
app.undo()
for _,args in ipairs{{speed=1},{total=301},{ms=29,from=2,to=2},{fps=10,from=5}} do
  result = run(args)
  assert(result.ok,result.error)
  assert(result.changes==0)
  apply(result)
  assert(sprite.undoHistory.undoSteps==steps)
end
sprite:close()

-- Bind the shortest or longest holds to the native limits, then
-- distribute the remaining budget to the unconstrained frames.
sprite = Sprite(4,4)
for i=2,4 do sprite:newEmptyFrame() end
sprite.frames[1].duration=0.001
sprite.frames[2].duration=0.002
sprite.frames[3].duration=0.2
sprite.frames[4].duration=65.53501
steps = sprite.undoHistory.undoSteps
for _,case in ipairs{
  {4,{1,1,1,1}},
  {10,{1,1,1,7}},
  {65535*3+5,{21847,43693,65535,65535}},
  {65535*4-3,{65532,65535,65535,65535}},
  {65535*4,{65535,65535,65535,65535}}
} do
  result = run{total=case[1]}
  assert(result.ok,result.error)
  assert(request{op="inspect",preview_id=result.preview_id}.report.duration_ms==case[1])
  apply(result)
  check(sprite,case[2])
  assert(sprite.undoHistory.undoSteps==steps+1)
  app.undo()
  check(sprite,{1,2,200,65535})
end
result = run{ms=1}
assert(result.changes==3)
apply(result)
check(sprite,{1,1,1,1})
app.undo()
sprite:close()

-- Retiming sees the proposed timeline, including new tags and earlier
-- timing edits. A later pass can overlap a previously retimed range.
sprite = Sprite(4,4)
app.image:drawPixel(1,1,0xffffffff)
steps = sprite.undoHistory.undoSteps
result,id,view = request{op="run",render=true,frame=3,inspect={tag="Step"},program=[[
  stage.newFrame()
  stage.newFrame()
  stage.newTag("Step",1,3)
  stage.duration(2,200)
  stage.retime{tag="Step",total=800}
  stage.retime{from=2,to=3,speed=2}
]]}
assert(result.ok,result.error)
assert(result.summary=="Retime 2 ranges" and result.report.duration_ms==500)
assert(result.duration_ms==100 and result.preview_frame_count==3)
assert(#sprite.frames==1 and #sprite.tags==0 and sprite.undoHistory.undoSteps==steps)
for i,ms in ipairs{200,200,100} do
  local frame = request{op="render",preview_id=id,frame=i}
  assert(frame.ok and frame.duration_ms==ms)
end
apply(result)
check(sprite,{200,200,100})
assert(#sprite.tags==1 and sprite.undoHistory.undoSteps==steps+1)
app.undo()
assert(#sprite.tags==0 and #sprite.frames==1 and sprite.frames[1].duration==0.1)
app.frame=1
result = run(nil,[[
  stage.tween(app.cel,{frames=3,dy=0})
  stage.retime{total=1001}
  stage.cleanup{duplicates=true}
  return "One timed hold"
]])
assert(result.ok,result.error)
assert(result.summary=="One timed hold" and result.cleanup.duplicates==2)
apply(result)
check(sprite,{1001})
app.undo()
check(sprite,{100})
sprite:close()

-- Errors, changed source durations, renamed tags and native writes
-- must not leave any partially applied edits or reusable IDs.
sprite = Sprite(4,4)
sprite:newFrame()
sprite:newFrame()
tag = sprite:newTag(1,2)
tag.name="Run"
steps = sprite.undoHistory.undoSteps
for _,program in ipairs{
  "stage.retime()",
  "stage.retime{}",
  "stage.retime(true)",
  "stage.retime{unknown=true,ms=40}",
  "stage.retime{speed=2,total=200}",
  "stage.retime{fps=12,ms=50}",
  "stage.retime{total=2}",
  "stage.retime{total=196606}",
  "stage.retime{total=22.5}",
  "stage.retime{speed=0}",
  "stage.retime{speed=math.huge}",
  "stage.retime{speed=0/0}",
  "stage.retime{speed=1000}",
  "stage.retime{speed=0.0001}",
  "stage.retime{speed='2'}",
  "stage.retime{fps=-2}",
  "stage.retime{fps=0.01}",
  "stage.retime{fps=1001}",
  "stage.retime{ms=65536}",
  "stage.retime{ms=0}",
  "stage.retime{ms=29.1}",
  "stage.retime{from=1.5,ms=30}",
  "stage.retime{to=4,speed=2}",
  "stage.retime{tag='Run',from=1,ms=10}",
  "stage.retime{tag='missing',fps=25}",
  "stage.newTag('Run',1,3) stage.retime{tag='Run',total=30}",
  "stage.duration(1,60) stage.retime{ms=80} stage.retime{total=1}",
  "stage.cleanup{strays=true} stage.retime{speed=2}"
} do
  result,id = run(nil,program)
  assert(not result.ok and not id,program)
  assert(sprite.undoHistory.undoSteps==steps and #app.sprites==1 and #sprite.tags==1)
  check(sprite,{100,100,100})
end
result = run{tag="Run",total=500}
assert(result.ok,result.error)
sprite.frames[2].duration=0.3
assert(not request{op="render",preview_id=result.preview_id,frame=1}.ok)
assert(not request{op="apply",preview_id=result.preview_id}.ok)
check(sprite,{100,300,100})
app.undo()
assert(not request{op="apply",preview_id=result.preview_id}.ok)
result = run{tag="Run",speed=2}
tag.name="Walk"
assert(not request{op="apply",preview_id=result.preview_id}.ok)
result = run{speed=2}
app.image:drawPixel(2,2,0xffffffff)
assert(not request{op="apply",preview_id=result.preview_id}.ok)
check(sprite,{100,100,100})
app.layer.isEditable=false
assert(not run{fps=60}.ok)
sprite:close()
