-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()

local function request(op, id, frame)
  return handle(json.encode{op=op, preview_id=id, frame=frame})
end

local function run(program, frame)
  return handle(json.encode{op="run", program=program, render=frame~=nil, frame=frame})
end

-- Durations use integer milliseconds, including values that truncate
-- when converted through binary floating point seconds (such as 1001).
local sprite = Sprite(8,8)
local steps = sprite.undoHistory.undoSteps
local result, id = run([[
  stage.duration(1,1001)
  stage.duration(stage.newFrame(),35)
  stage.moveFrame(2,1)
]], 1)
assert(result.ok, result.error)
assert(result.changes == 4 and result.duration_ms == 35 and result.live_duration_ms == 100)
assert(#sprite.frames == 1 and sprite.frames[1].duration == 0.1)
assert(request("render",id,2).duration_ms == 1001)
assert(request("apply",id).applied == 4)
assert(sprite.frames[1].duration == 0.035 and sprite.frames[2].duration == 1.001)
assert(sprite.undoHistory.undoSteps == steps+1)
app.undo()
assert(#sprite.frames == 1 and sprite.frames[1].duration == 0.1)
sprite:close()

-- No-op durations stay out of Undo. Stale timing invalidates the ID.
sprite = Sprite(8,8)
steps = sprite.undoHistory.undoSteps
result, id = run("stage.duration(1,100)")
assert(result.ok and result.changes == 0 and request("apply",id).applied == 0)
assert(sprite.undoHistory.undoSteps == steps)
for _,value in ipairs{"0","-1","65536","2.5","'50'"} do
  assert(not run("stage.duration(1,"..value..")").ok)
end
result, id = run("stage.duration(1,1)")
sprite.frames[1].duration = 0.25
assert(not request("render",id,1).ok and not request("apply",id).ok)
assert(sprite.frames[1].duration == 0.25)
sprite:close()

-- One program can generate a timed cycle and name it, with no need to
-- send the frames back through the client. Options are frozen on staging.
sprite = Sprite(8,8)
steps = sprite.undoHistory.undoSteps
result, id = run([[
  local l = stage.newLayer("Dots")
  for i=1,3 do
    local index = stage.newFrame()
    stage.newCel(l,index,function(d) d:pixel(i,3,0xffffffff) end)
    stage.duration(index,i*50)
  end
  local options = {aniDir=AniDir.PING_PONG_REVERSE, repeats=3}
  stage.newTag("Step",2,4,options)
  options.repeats = 9
  return "3 frames"
]], 4)
assert(result.ok, result.error)
assert(result.summary == "3 frames" and #sprite.tags == 0 and #sprite.frames == 1)
assert(result.duration_ms == 150 and result.pixels_changed == 1)
assert(request("apply",id).applied == result.changes)
local tag = sprite.tags[1]
assert(#sprite.frames == 4 and #sprite.tags == 1 and tag.name == "Step")
assert(tag.fromFrame.frameNumber == 2 and tag.toFrame.frameNumber == 4)
assert(tag.aniDir == AniDir.PING_PONG_REVERSE and tag.repeats == 3)
assert(sprite.undoHistory.undoSteps == steps+1)
app.undo()
assert(#sprite.tags == 0 and #sprite.frames == 1 and #sprite.layers == 1)
app.redo()
assert(sprite.tags[1].repeats == 3 and sprite.frames[4].duration == 0.15)
sprite:close()

-- Aseprite sorts tags when their ranges change. Target the original
-- tag, even if a new handle takes its slot and shares its name.
sprite = Sprite(4,4)
for i=2,5 do sprite:newEmptyFrame() end
local a = sprite:newTag(1,2)
local b = sprite:newTag(3,4)
a.name, b.name = "Same", "Same"
steps = sprite.undoHistory.undoSteps
result, id = run([[
  local old = sprite.tags[1]
  local t = stage.newTag("Same", 1, 5)
  local ink = Color(42,9,222)
  stage.tag(old, {name="End", fromFrame=4, toFrame=5, aniDir=AniDir.REVERSE, repeats=2, color=ink})
  ink.red = 99
  stage.tag(t, {name="Whole"})
  stage.deleteTag(sprite.tags[2])
]])
assert(result.ok, result.error)
assert(result.changes == 4 and #sprite.tags == 2 and a.name == "Same")
assert(request("render",id,4).ok)
assert(request("apply",id).applied == 4 and sprite.undoHistory.undoSteps == steps+1)
assert(#sprite.tags == 2 and sprite.tags[1].name == "Whole" and sprite.tags[2] == a)
assert(a.name == "End" and a.aniDir == AniDir.REVERSE and a.repeats == 2)
assert(a.fromFrame.frameNumber == 4 and a.toFrame.frameNumber == 5)
assert(a.color == Color(42,9,222))
app.undo()
assert(#sprite.tags == 2 and a.fromFrame.frameNumber == 1 and a.toFrame.frameNumber == 2)
assert(a.name == "Same" and b.name == "Same" and sprite.undoHistory.undoSteps == steps)
sprite:close()

-- Ranges are validated in call order. A native frame deletion can
-- remove a tag, so a later patch cannot rely on its former index.
sprite = Sprite(4,4)
sprite:newEmptyFrame()
tag = sprite:newTag(2,2)
steps = sprite.undoHistory.undoSteps
for _,program in ipairs{
  "stage.newTag('X',1,3)",
  "stage.newTag('X',2,1)",
  "stage.newTag('X',1,2,{aniDir=90})",
  "stage.newTag('X',1,2,{repeats=65536})",
  "stage.newTag('X',1,2,{repeats=1.5})",
  "stage.newTag('X',1,2,{color=1})",
  "stage.tag(sprite.tags[1],{fromFrame=0})",
  "stage.tag(sprite.tags[1],{toFrame=1})",
  "stage.tag(sprite.tags[1],{unsupported=true})",
  "stage.deleteTag(sprite.tags[1]) stage.deleteTag(sprite.tags[1])",
  "stage.deleteFrame(2) stage.tag(sprite.tags[1],{name='X'})",
  "local t=stage.newTag('X',1,1) stage.deleteFrame(1) stage.deleteTag(t)",
} do
  result, id = run(program)
  assert(not result.ok and not id, program)
  assert(app.sprite == sprite and #app.sprites == 1 and #sprite.tags == 1 and #sprite.frames == 2)
  assert(sprite.undoHistory.undoSteps == steps)
end
result, id = run("stage.tag(sprite.tags[1],{name='Tag',fromFrame=2,aniDir=AniDir.FORWARD})")
assert(result.ok and result.changes == 0 and request("apply",id).applied == 0)
result, id = run("stage.deleteTag(sprite.tags[1])")
tag.name = "New name"
assert(not request("render",id,1).ok and not request("apply",id).ok)
assert(tag.name == "New name")
result, id = run("stage.newFrame(1) stage.tag(sprite.tags[1],{fromFrame=2})")
assert(result.ok and request("apply",id).applied == 2)
assert(tag.fromFrame.frameNumber == 2 and tag.toFrame.frameNumber == 3)
sprite:close()

-- The documented example plays locally in one request. Every displayed
-- frame must match the native composite and timing after Apply.
sprite = Sprite(48,48)
local file = assert(io.open("../docs/examples/bounce.lua","r"))
local program = file:read("a")
file:close()
local view
result, id, view = handle(json.encode{
  op="run", program=program, args={height=20}, play="tag", frame=2
})
assert(result.ok, result.error)
assert(not result.preview_image and not result.image and #sprite.frames == 1)
local frames = {}
for i=2,10 do
  local shown = view.playback()
  assert(shown.frame == i and not shown.motion:isEmpty())
  frames[i] = shown
end
assert(view.playback().frame == 9)
assert(request("apply",id).ok)
assert(#sprite.frames == 10 and sprite.tags[1].name == "Bounce")
for i=2,10 do
  local actual = Image(48,48)
  actual:drawSprite(sprite,i)
  assert(frames[i].motion:isEqual(actual))
  assert(frames[i].duration_ms/1000 == sprite.frames[i].duration)
end
app.undo()
assert(#sprite.frames == 1 and #sprite.layers == 1 and #sprite.tags == 0)
sprite:close()

-- Choosing a missing tag cannot leave a pending edit or a scratch
-- document. A subsequent run can still request both playback and PNG review.
sprite = Sprite(5,5)
for _,requestArgs in ipairs{
  {play=true}, {play="loop"}, {play="tag"}, {play="tag",frame=1.5}, {play="tag",frame=0}
} do
  requestArgs.op, requestArgs.program = "run", "stage.newFrame() stage.newTag('Last',2,2)"
  result, id = handle(json.encode(requestArgs))
  assert(not result.ok and not id and app.sprite == sprite and #app.sprites == 1)
  assert(#sprite.frames == 1 and #sprite.tags == 0)
end
result, id, view = handle(json.encode{
  op="run", play="tag", render=true, frame=1,
  program="stage.newTag('Hold',1,1,{aniDir=AniDir.PING_PONG,repeats=2})"
})
assert(result.ok and result.pixels_changed == 0 and view.preview:isEmpty())
assert(view.playback().frame == 1 and view.playback().frame == 1 and not view.playback())
assert(request("discard",id).discarded and #sprite.tags == 0)
sprite:close()
