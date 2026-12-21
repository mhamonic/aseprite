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
  return request{op="run",args=args,program=program or "stage.align(args)"}
end
local function apply(result)
  local reply = request{op="apply",preview_id=result.preview_id}
  assert(reply.ok and reply.applied==result.changes,reply.error)
end
local function composite(sprite,frame)
  local image = Image(sprite.width,sprite.height)
  image:drawSprite(sprite,frame)
  return image
end

-- Use the bottom pixel of the first nonempty composite. Keep each
-- pose together across layers, including the transparent cel padding.
local sprite = Sprite(15,14)
local base = app.layer
local detail = sprite:newLayer()
local hidden = sprite:newLayer()
hidden.isVisible=false
hidden.isEditable=false
local red = app.pixelColor.rgba(255,0,0)
local blue = app.pixelColor.rgba(0,0,255)
local function pose(layer,i,x,y,color)
  local image = Image(4,4)
  image:clear(Rectangle(1,1,2,2),color)
  return sprite:newCel(layer,i,image,Point(x,y))
end
for i=2,6 do
  sprite:newEmptyFrame()
  local y = ({0,4,6,3,4,8})[i]
  pose(base,i,i,y,red)
  pose(detail,i,i+1,y-2,blue)
  pose(hidden,i,6,9,red)
end
local tag = sprite:newTag(1,5)
tag.name="Walk"
sprite.frames[3].duration=0.125
app.layer=detail
app.frame=4
sprite.selection:select(0,0,1,1)
local steps = sprite.undoHistory.undoSteps
local cel = base:cel(3)
local id,bytes = cel.image.id,cel.image.bytes
local before = request{op="inspect",tag="Walk",checks={"alignment"}}
assert(before.report.alignment==2 and before.report.baseline.value==6)
local result,preview,view = request{op="run",program="stage.align(args)",args={tag="Walk"},
                                    frame=3,render=true,play="tag",
                                    inspect={tag="Walk",checks={"empty","alignment"}}}
assert(result.ok,result.error)
assert(result.changes==4 and result.summary:find("2 frames"))
assert(result.report.alignment==0 and result.report.empty==1 and result.report.duration_ms==525)
assert(result.report.baseline.frame==2 and result.report.baseline.value==6)
assert(view.playback().frame==1 and view.preview:getPixel(4,5)==red)
assert(cel.position==Point(3,6) and sprite.undoHistory.undoSteps==steps)
assert(#app.sprites==1 and app.frame.frameNumber==4 and app.layer==detail)
assert(sprite.selection.bounds==Rectangle(0,0,1,1))
local review,_,other = request{op="render",preview_id=preview,frame=4}
assert(review.ok,review.error)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==6)
assert(cel.position==Point(3,4) and cel.image.id==id and cel.image.bytes==bytes)
assert(detail:cel(3).position==Point(4,2) and base:cel(4).position==Point(4,4))
assert(hidden:cel(3).position==Point(6,9) and base:cel(6).position==Point(6,8))
assert(tag.fromFrame.frameNumber==1 and tag.toFrame.frameNumber==5)
assert(sprite.frames[3].duration==0.125 and sprite.selection.bounds==Rectangle(0,0,1,1))
assert(composite(sprite,3):isEqual(view.preview) and composite(sprite,4):isEqual(other.preview))
app.undo()
assert(cel.position==Point(3,6) and detail:cel(4).position==Point(5,1))
assert(sprite.undoHistory.undoSteps==steps)
app.redo()
assert(composite(sprite,3):isEqual(view.preview))
result = run{tag="Walk"}
assert(result.ok and result.changes==0,result.error)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1)
sprite:close()

-- A scoped pass ignores an opaque backdrop and restores it for review.
-- Both axes can use the same reference frame, with a stable center
-- coordinate for odd and even sizes.
sprite = Sprite(16,16)
local background = app.layer
app.image:clear(blue)
sprite:newFrame()
sprite:newFrame()
local group = sprite:newGroup()
local subject = sprite:newLayer()
subject.parent=group
pose(subject,1,1,1,red)
pose(subject,2,4,5,red)
pose(subject,3,2,2,red)
background.isEditable=false
app.layer=group
steps = sprite.undoHistory.undoSteps
result,preview,view = request{op="run",program=[[
  local opts = {layer=app.layer,edge="centerX",reference=2}
  stage.align(opts)
  opts.edge="centerY"
  stage.align(opts)
  opts.reference=3
]],render=true,frame=1}
assert(result.ok,result.error)
assert(result.changes==4 and result.summary=="Align 2 frames")
assert(view.preview:getPixel(0,0)==blue and view.preview:getPixel(5,6)==red)
assert(view.preview:getPixel(2,2)==blue and background.isVisible)
app.layer=background
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and background.isVisible)
assert(composite(sprite,1):isEqual(view.preview))
for i=1,3 do assert(subject:cel(i).position==Point(4,5)) end
app.undo()
assert(subject:cel(1).position==Point(1,1) and subject:cel(3).position==Point(2,2))
app.layer=subject
result = run(nil,"stage.align{layer=app.layer,edge='left',target=0,from=2,to=2}")
assert(result.ok and result.changes==1,result.error)
apply(result)
assert(subject:cel(2).position==Point(-1,5) and subject:cel(1).position==Point(1,1))
app.undo()
group.isEditable=false
assert(not run(nil,"stage.align{layer=app.layer}").ok)
group.isEditable=true
group.isVisible=false
assert(not run(nil,"stage.align{layer=app.layer}").ok)
sprite:close()

-- Move a shared position once only if every exposure needs the same
-- correction. An excluded or differently moving link invalidates the run.
sprite = Sprite(10,10)
base = app.layer
app.image:drawPixel(2,2,red)
base.isContinuous=true
sprite:newFrame()
sprite:newFrame()
assert(base:cel(1).image.id==base:cel(3).image.id)
steps = sprite.undoHistory.undoSteps
assert(not run{target=6,to=2}.ok)
assert(base:cel(3).position==Point(0,0))
result = run{target=6}
assert(result.ok,result.error)
assert(result.changes==1 and result.summary=="Align 3 frames")
apply(result)
for i=1,3 do
  assert(base:cel(i).position==Point(0,4) and base:cel(i).image.id==base:cel(1).image.id)
end
app.undo()
assert(sprite.undoHistory.undoSteps==steps and base:cel(2).position==Point(0,0))
detail=sprite:newLayer()
pose(detail,2,2,3,blue)
assert(not run{target=7}.ok)
assert(#app.sprites==1 and base:cel(2).position==Point(0,0))
sprite:close()

-- Tolerance ignores a one-pixel wobble. A maximum shift preserves
-- larger movements, such as a jump, and reports the skipped correction.
sprite = Sprite(16,16)
base = app.layer
app.image:drawPixel(2,5,red)
for i=2,5 do sprite:newEmptyFrame() end
pose(base,2,2,4,red)
pose(base,3,2,6,red)
pose(base,4,2,9,red)
steps = sprite.undoHistory.undoSteps
result,preview = request{op="run",args={maxShift=3,tolerance=1},program="stage.align(args)",
                         inspect={checks={"alignment","empty"},tolerance=1}}
assert(result.ok,result.error)
assert(result.changes==1 and result.summary:find("1 over maxShift"))
assert(result.report.alignment==1 and result.report.empty==1)
assert(result.report.examples.alignment[1].frame==4)
assert(result.report.baseline.value==5)
apply(result)
assert(base:cel(2).position==Point(2,4) and base:cel(3).position==Point(2,3))
assert(base:cel(4).position==Point(2,9) and not base:cel(5))
app.undo()
assert(sprite.undoHistory.undoSteps==steps)
result = run{from=5}
assert(result.ok and result.changes==0,result.error)
apply(result)
assert(sprite.undoHistory.undoSteps==steps)
result = run{edge="centerY",reference=3}
assert(result.ok,result.error)
local proposed = request{op="inspect",preview_id=result.preview_id,checks={"alignment"},edge="centerY"}
assert(proposed.ok and proposed.report.alignment==0 and proposed.report.baseline.value==7)
-- A direct change to the reference image bypasses Undo but invalidates
-- both review and Apply.
base:cel(3).image:drawPixel(0,0,blue)
assert(not request{op="render",preview_id=result.preview_id}.ok)
assert(not request{op="apply",preview_id=result.preview_id}.ok)
assert(sprite.undoHistory.undoSteps==steps and base:cel(2).position==Point(2,4))
result = run{edge="top",reference=1}
assert(result.ok,result.error)
base.isEditable=false
assert(not request{op="apply",preview_id=result.preview_id}.ok)
assert(not run{target=5}.ok)
base.isEditable=true
sprite:close()

-- Newly staged poses are measured on the preview. A layer handle scopes
-- the alignment even if an unrelated layer fills the canvas. Feed the
-- corrected positions directly into cleanup, then Undo all three passes.
sprite = Sprite(5,6)
app.image:clear(blue)
steps = sprite.undoHistory.undoSteps
result,preview,view = request{op="run",program=[[
  local strip = Image(15,6)
  for i,y in ipairs{2,3,1} do
    strip:clear(Rectangle((i-1)*5+1,y,2,2),0xff0000ff)
  end
  local first,last,layer = stage.importSheet{image=strip,tag="Idle"}
  stage.align{layer=layer,edge="bottom",tag="Idle"}
  stage.cleanup{duplicates=true}
]],inspect=true,render=true,frame=2}
assert(result.ok,result.error)
assert(result.summary:find("Align 2 frames") and result.cleanup.duplicates==0)
assert(result.report.frames==3 and result.report.duration_ms==300)
assert(view.preview:getPixel(1,2)==red and view.preview:getPixel(1,4)==0)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==3)
assert(sprite.layers[2]:cel(2).position==Point(0,-1))
assert(sprite.layers[2]:cel(3).position==Point(0,1))
assert(composite(sprite,2):isEqual(view.preview))
app.undo()
assert(sprite.undoHistory.undoSteps==steps and #sprite.frames==1 and #sprite.layers==1)
sprite:close()

-- Nonzero transparent index and cropped off-center cels. Ignore
-- transparent padding when checking whether a move fits the canvas.
sprite = Sprite(8,8,ColorMode.INDEXED)
sprite.transparentColor=6
base = app.layer
app.image:clear(6)
sprite.palettes[1]:setColor(2,Color(15,80,90))
app.image:drawPixel(5,1,2)
sprite:newFrame()
base:cel(2).image:clear(6)
base:cel(2).image:drawPixel(1,6,2)
result,preview,view = request{op="run",program=[[
  stage.align{edge="right"}
  stage.align{edge="top"}
]],inspect={edge="centerX"},render=true,frame=2}
assert(result.ok,result.error)
assert(result.report.alignment==0 and result.report.baseline.value==5)
assert(result.changes==2 and result.summary=="Align 1 frame")
assert(view.preview:getPixel(5,1)==app.pixelColor.rgba(15,80,90))
sprite.palettes[1]:setColor(2,Color(25,30,40))
assert(not request{op="apply",preview_id=preview}.ok)
assert(base:cel(2).position==Point(0,0))
sprite:close()

-- The whole run fails if an early correction fits but another would
-- clip artwork. Existing clipped pixels cannot be pulled onto the canvas.
sprite = Sprite(8,8)
base = app.layer
app.image:drawPixel(3,1,red)
sprite:newEmptyFrame()
pose(base,2,1,3,blue)
steps = sprite.undoHistory.undoSteps
result,preview = run{edge="top",target=7}
assert(not result.ok and not preview and result.error:find("clip"))
assert(#app.sprites==1 and app.sprite==sprite and sprite.undoHistory.undoSteps==steps)
assert(base:cel(1).position==Point(0,0) and base:cel(2).position==Point(1,3))
base:cel(2).position=Point(-2,3)
assert(not run{edge="left",target=3}.ok)
base:cel(2).position=Point(1,3)
sprite:newEmptyFrame()
steps = sprite.undoHistory.undoSteps
for _,program in ipairs{
  "stage.align(false)",
  "stage.align{edge='side'}",
  "stage.align{unknown=1}",
  "stage.align{reference=3}",
  "stage.align{reference=1,from=2}",
  "stage.align{reference=1,target=0}",
  "stage.align{reference=1.5}",
  "stage.align{target=-1}",
  "stage.align{target=8}",
  "stage.align{target=0.2}",
  "stage.align{maxShift=2,tolerance=3}",
  "stage.align{tolerance=-1}",
  "stage.align{tag='missing'}",
  "stage.align{to=4}",
  "stage.align{layer='unknown'}",
  "stage.cleanup{strays=true} stage.align()"
} do
  result,preview = run(nil,program)
  assert(not result.ok and not preview,program)
  assert(#app.sprites==1 and sprite.undoHistory.undoSteps==steps)
end
result = run(nil,"stage.align() return 'Settle poses'")
assert(result.ok and result.summary=="Settle poses",result.error)
assert(request{op="discard",preview_id=result.preview_id}.ok)
assert(sprite.undoHistory.undoSteps==steps and base:cel(2).position==Point(1,3))
sprite:close()

-- The opening pose can be a jump. The median uses one sample per
-- nonempty frame and takes the lower middle coordinate on an even count.
sprite = Sprite(8,16)
base = app.layer
app.image:drawPixel(3,2,red)
for i,y in ipairs{9,10,11,10} do
  sprite:newEmptyFrame()
  pose(base,i+1,2,y-2,blue)
end
sprite:newEmptyFrame()
sprite.frames[1].duration=2
steps = sprite.undoHistory.undoSteps
result = run{reference="median",maxShift=2}
assert(result.ok,result.error)
assert(result.changes==2 and result.summary:find("1 over maxShift"))
apply(result)
assert(base:cel(1).position==Point(0,0))
for i=2,5 do assert(base:cel(i).position==Point(2,8)) end
app.undo()
result = run{reference="median",from=1,to=4}
assert(result.ok,result.error)
apply(result)
assert(base:cel(1).position==Point(0,7) and base:cel(4).position==Point(2,7))
app.undo()
assert(sprite.undoHistory.undoSteps==steps)
assert(not run{reference="average"}.ok)
sprite:close()
