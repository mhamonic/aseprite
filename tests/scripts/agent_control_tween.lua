-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local handle = dofile(dir .. "session.lua")()
package.path = oldPath

local function run(program,args,frame,play)
  return handle(json.encode{op="run",program=program,args=args,frame=frame,
                            render=frame~=nil,play=play})
end
local function request(op,id,frame)
  return handle(json.encode{op=op,preview_id=id,frame=frame})
end
local function verify(sprite,view)
  local image = Image(sprite.width,sprite.height)
  image:drawSprite(sprite,view.frame)
  assert(view.preview:isEqual(image))
end

-- Insert poses after the source in the middle of the timeline. Other
-- layers hold their artwork, and the later keyframe moves intact.
local sprite = Sprite(20,10)
local layer = app.layer
local rgb = app.pixelColor.rgba
local red, blue = rgb(255,0,0),rgb(0,0,255)
sprite:newFrame()
local start = layer:cel(2)
start.image:drawPixel(2,2,red)
sprite.frames[2].duration = 0.125
sprite:newFrame()
local last = layer:cel(3)
last.image:drawPixel(7,8,blue)
local other = sprite:newLayer()
sprite:newCel(other,2).image:drawPixel(0,0,blue)
local steps = sprite.undoHistory.undoSteps
local program = [[
  local first,last = stage.tween(sprite.layers[1]:cel(2),args)
  return first.." to "..last
]]
local options = {frames=5,dx=12,dy=4}
local result,id,view = run(program,options,4)
assert(result.ok,result.error)
assert(result.summary=="2 to 6" and result.changes==4)
assert(result.live_frame_count==3 and result.preview_frame_count==7)
assert(result.duration_ms==125 and view.preview:getPixel(8,4)==red)
assert(view.preview:getPixel(0,0)==blue)
assert(#sprite.frames==3 and sprite.undoHistory.undoSteps==steps)
local review,_,ending = request("render",id,6)
assert(review.ok and ending.preview:getPixel(14,6)==red)
assert(request("apply",id).applied==4 and sprite.undoHistory.undoSteps==steps+1)
assert(#sprite.frames==7 and layer:cel(7)==last and last.image:getPixel(7,8)==blue)
for i=0,4 do
  local cel = layer:cel(i+2)
  assert(cel.image:getPixel(2+3*i,2+i)==red)
  assert(other:cel(i+2).image:getPixel(0,0)==blue)
  assert(sprite.frames[i+2].duration==0.125)
end
verify(sprite,view)
verify(sprite,ending)
app.undo()
assert(#sprite.frames==3 and layer:cel(3)==last and layer:cel(2)==start)
assert(start.image:getPixel(2,2)==red and other:cel(2).image:getPixel(0,0)==blue)
app.redo()
verify(sprite,view)
app.undo()

-- Ease in, ease out, and symmetric acceleration. Duration applies to
-- the entire span, and a tag can use the returned range immediately.
for name,positions in pairs{
  linear={2,6,10,14,18}, ["in"]={2,3,6,11,18},
  out={2,9,14,17,18}, inOut={2,4,10,16,18}
} do
  result,id,view = run([[
    local first,last = stage.tween(sprite.layers[1]:cel(2),args)
    stage.newTag("Dash",first,last,{aniDir=AniDir.PING_PONG,repeats=2})
  ]], {frames=5,dx=16,ease=name,ms=35},2,"tag")
  assert(result.ok,result.error)
  assert(result.changes==6 and result.duration_ms==35 and result.live_duration_ms==125)
  assert(#sprite.frames==3 and #sprite.tags==0 and sprite.frames[2].duration==0.125)
  local clip = view.playback
  for _,number in ipairs{2,3,4,5,6,5,4,3,2} do
    local frame = clip()
    assert(frame.frame==number and frame.duration_ms==35)
    assert(frame.motion:getPixel(positions[number-1],2)==red)
  end
  assert(not clip())
  assert(request("apply",id).applied==6 and sprite.undoHistory.undoSteps==steps+1)
  for i,x in ipairs(positions) do
    assert(layer:cel(i+1).image:getPixel(x,2)==red)
  end
  assert(sprite.tags[1].name=="Dash" and sprite.frames[7].duration==0.125)
  app.undo()
  assert(#sprite.frames==3 and #sprite.tags==0 and sprite.frames[2].duration==0.125)
end
sprite:close()

-- Rotate from the original, including a full turn. Keep the selected
-- region's center and other pixels fixed. Continuous layers must not
-- link the new poses to each other or change the existing link.
sprite = Sprite(16,12,ColorMode.INDEXED)
sprite.transparentColor = 7
layer = app.layer
layer.isContinuous = true
start = app.cel
start.image:clear(7)
start.image:drawPixel(6,4,1)
start.image:drawPixel(7,4,2)
start.image:drawPixel(0,0,3)
start.opacity = 176
start.zIndex = 2
start.data = "key"
start.properties.kind = "orb"
sprite:newFrame()
last = layer:cel(2)
assert(last.image.id==start.image.id)
sprite.selection:select(5,3,3,3)
result,id,view = run([[
  local o = {frames=5,rotate=360}
  stage.tween(sprite.layers[1]:cel(1),o)
  o.frames,o.rotate = 2,0
]],nil,2)
assert(result.ok,result.error)
assert(result.changes==4 and request("apply",id).applied==4)
assert(layer.isContinuous and layer:cel(6)==last and last.image.id==start.image.id)
local ids = {}
for i,p in ipairs{{7,4},{6,5},{5,4},{6,3},{7,4}} do
  local cel = layer:cel(i)
  assert(cel.opacity==176 and cel.zIndex==2 and cel.data=="key" and cel.properties.kind=="orb")
  assert(cel.image:getPixel(p[1],p[2])==2 and cel.image:getPixel(6,4)==1)
  assert(cel.image:getPixel(0,0)==3)
  assert(not ids[cel.image.id])
  ids[cel.image.id]=true
end
verify(sprite,view)
app.undo()
assert(#sprite.frames==2 and start.image.id==last.image.id and layer.isContinuous)
assert(start.image:getPixel(7,4)==2 and start.image:getPixel(6,5)==7)
app.redo()
verify(sprite,view)
sprite:close()

-- Scale and move from the same source on every frame. A temporary
-- mask confines the operation and never replaces the user's selection.
sprite = Sprite(21,13,ColorMode.GRAY)
local gray = app.pixelColor.graya
local dim, bright = gray(90,120),gray(240,255)
layer = app.layer
app.image:drawPixel(4,5,dim)
app.image:drawPixel(18,0,bright)
sprite.selection:select(0,0,1,1)
result,id,view = run([[
  stage.withMask(Selection(4,5,1,1),function()
    stage.tween(app.cel,args)
  end)
]],{frames=3,dx=10,dy=2,scale=5,ms=1001},2)
assert(result.ok,result.error)
assert(result.duration_ms==1001 and result.changes==3)
assert(request("apply",id).applied==3)
for i=1,3 do
  local cel = layer:cel(i)
  local x,y,r = 4+5*(i-1),5+(i-1),i-1
  for pixel in cel.image:pixels() do
    local inside = math.abs(pixel.x-x)<=r and math.abs(pixel.y-y)<=r
    assert(pixel()==(inside and dim or pixel.x==18 and pixel.y==0 and bright or 0))
  end
end
verify(sprite,view)
assert(sprite.selection.bounds==Rectangle(0,0,1,1))
app.undo()
sprite.selection:deselect()
app.frame = 1
assert(not run("stage.tween(app.cel,{frames=4,dx=5})").ok)
result,id = run("stage.tween(app.cel,{frames=4,dx=5,clip=true})")
assert(result.ok,result.error)
assert(request("apply",id).applied==3)
assert(layer:cel(4).image:getPixel(9,5)==dim and layer:cel(4).image:getPixel(18,0)==0)
app.undo()
app.frame = 1
assert(not run("stage.tween(app.cel,{frames=2,dx=21,clip=true})").ok)
sprite:close()

-- Reject typos, nonfinite values and steps that cannot be replayed
-- against the source. No partial sequence or extra tab can survive.
sprite = Sprite(16,8)
layer = app.layer
app.image:drawPixel(2,3,red)
sprite:newFrame()
start = layer:cel(1)
steps = sprite.undoHistory.undoSteps
for _,opts in ipairs{
  "nil", "{frames=1}", "{frames=2.5}", "{frames=65535}", "{frames=2,ease='fast'}",
  "{frames=2,ease=false}", "{frames=2,speed=25}", "{frames=2,dx=1.1}",
  "{frames=2,dy='3'}", "{frames=2,rotate=0/0}", "{frames=2,anchor='unknown'}",
  "{frames=2,clip=0}", "{frames=2,scale=0}", "{frames=2,ms=0}", "{frames=2,ms=150.5}"
} do
  assert(not run("stage.tween(sprite.layers[1]:cel(1),"..opts..")").ok,opts)
end
local make = "stage.tween(sprite.layers[1]:cel(2),{frames=3,dx=4})"
assert(not run("stage.newFrame(1) "..make).ok)
assert(not run("stage.moveFrame(1,2) "..make).ok)
assert(not run("stage.moveCel(sprite.layers[1],2,2,Point(1,1)) "..make).ok)
assert(not run(make.." stage.transform(sprite.layers[1]:cel(2),{dx=1})").ok)
assert(#sprite.frames==2 and #app.sprites==1 and sprite.undoHistory.undoSteps==steps)
result,id = run(make)
assert(result.ok,result.error)
start.image:drawPixel(4,4,blue)
assert(not request("render",id,2).ok and not request("apply",id).ok)
assert(#sprite.frames==2 and start.image:getPixel(4,4)==blue)
result,id = run(make)
layer:cel(2).image:drawPixel(1,1,red)
assert(not request("apply",id).ok and #sprite.frames==2)
result,id = run(make)
sprite.selection:select(1,1,4,4)
assert(not request("apply",id).ok)
result,id = run(make)
layer.isEditable = false
assert(not request("apply",id).ok and not run(make).ok)
assert(#sprite.frames==2 and #app.sprites==1)
sprite:close()

-- Repeated poses round to the same position but stay independently
-- editable. Negative offsets round symmetrically at half-pixel steps.
sprite = Sprite(18,8)
layer = app.layer
layer.isContinuous = true
app.image:drawPixel(12,3,red)
result,id = run("stage.tween(app.cel,{frames=9,dx=-4})")
assert(result.ok,result.error)
assert(request("apply",id).applied==8)
local seen = {}
for i,x in ipairs{12,11,11,10,10,9,9,8,8} do
  local image = layer:cel(i).image
  assert(image:getPixel(x,3)==red and not seen[image.id])
  seen[image.id]=true
end
layer:cel(3).image:drawPixel(11,3,blue)
assert(layer:cel(2).image:getPixel(11,3)==red and layer.isContinuous)
app.undo()
assert(#sprite.frames==1 and layer:cel(1).image:getPixel(12,3)==red and layer.isContinuous)
sprite:close()

-- Other queued edits can delete unrelated layers before or after a tween.
sprite = Sprite(12,10)
layer = app.layer
app.image:drawPixel(1,3,blue)
sprite:newLayer()
sprite:newLayer()
result,id,view = run([[
  stage.deleteLayer(sprite.layers[3])
  stage.tween(sprite.layers[1]:cel(1),{frames=3,dx=6})
  stage.deleteLayer(sprite.layers[2])
]],nil,3)
assert(result.ok,result.error)
assert(result.changes==4 and request("apply",id).applied==4)
assert(#sprite.layers==1 and #sprite.frames==3)
verify(sprite,view)
app.undo()
assert(#sprite.layers==3 and #sprite.frames==1)
sprite:close()

-- The example composes a new backdrop, a tween and a playback tag in
-- one run. Compare every local playback image to the applied composite.
local function example(name)
  local file = assert(io.open("../docs/examples/"..name..".lua","r"))
  local program = file:read("a")
  file:close()
  return program
end
sprite = Sprite(96,64)
result,id = run(example("mint-potion"))
assert(result.ok and request("apply",id).applied==1)
steps = sprite.undoHistory.undoSteps
local before = app.image.bytes
result,id,view = handle(json.encode{
  op="run",program=example("potion-flight"),play="tag",frame=1
})
assert(result.ok,result.error)
assert(result.changes==20 and not result.preview_image and #sprite.frames==1)
local poses = {}
for i=1,17 do
  local shown = view.playback()
  assert(shown.frame==i and shown.duration_ms==60)
  poses[i]=shown.motion
end
assert(view.playback().frame==16)
assert(request("apply",id).applied==20 and sprite.undoHistory.undoSteps==steps+1)
assert(#sprite.frames==17 and sprite.tags[1].name=="Flight")
for i=1,17 do
  verify(sprite,{preview=poses[i],frame=i})
  assert(sprite.frames[i].duration==0.06)
end
app.undo()
assert(#sprite.layers==1 and #sprite.tags==0 and #sprite.frames==1)
assert(sprite.layers[1]:cel(1).image.bytes==before)
sprite:close()
