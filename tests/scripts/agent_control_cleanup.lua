-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

-- Cleanup operates on the proposed sprite and never changes the live
-- document until the matching preview is applied.
local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local fs = app.fs
local folder = fs.joinPath(fs.userConfigPath,"cleanup-"..tostring(Uuid()))
assert(fs.makeDirectory(folder))
local handle,close = newSession(folder)
local function request(input)
  return handle(json.encode(input))
end
local function run(args,program)
  local result = request{op="run",args=args,program=program or "stage.cleanup(args)"}
  assert(result.ok,result.error)
  return result
end
local function apply(result)
  local reply = request{op="apply",preview_id=result.preview_id}
  assert(reply.ok and reply.applied==result.changes,reply.error)
end

-- Removing one stray makes the frames identical and retires a swatch.
local pc = app.pixelColor
local red,blue = pc.rgba(255,0,0),pc.rgba(0,0,255)
local sprite = Sprite(6,4)
local layer = app.layer
local palette = Palette(2)
palette:setColor(0,Color(0,0,255))
palette:setColor(1,Color(255,0,0))
sprite:setPalette(palette)
app.image:drawPixel(0,0,red)
app.image:drawPixel(1,1,red)
sprite:newFrame()
sprite.frames[2].duration=0.15
layer:cel(2).image:drawPixel(5,3,blue)
local steps = sprite.undoHistory.undoSteps
local result = request{op="run",program="stage.cleanup(args)",
                       args={strays=true,duplicates=true,unused=true},render=true,
                       frame=1,inspect={checks={"strays","duplicates","unused"}}}
assert(result.ok,result.error)
assert(result.changes==3 and result.cleanup.strays==1 and result.cleanup.duplicates==1)
assert(result.cleanup.unused==1 and #result.summary>0)
assert(result.preview_frame_count==1 and result.live_frame_count==2)
assert(result.report.frames==1 and result.report.duration_ms==250)
assert(result.report.strays==0 and result.report.duplicates==0 and result.report.unused==0)
assert(sprite.undoHistory.undoSteps==steps and #sprite.frames==2 and #sprite.palettes[1]==2)
assert(layer:cel(2).image:getPixel(5,3)==blue)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==1)
assert(app.frame.frameNumber==1 and app.cel==layer:cel(1))
assert(sprite.frames[1].duration==0.25 and #sprite.palettes[1]==1)
assert(sprite.palettes[1]:getColor(0).rgbaPixel==red)
app.undo()
assert(#sprite.frames==2 and sprite.frames[2].duration==0.15 and #sprite.palettes[1]==2)
assert(layer:cel(2).image:getPixel(5,3)==blue)
sprite:close()

-- A nonzero transparent index moves along with the stored indices.
-- Hidden, linked and off-canvas artwork must survive and stay linked.
sprite = Sprite(5,2,ColorMode.INDEXED)
sprite.transparentColor = 4
layer = app.layer
layer.isContinuous = true
palette = Palette(9)
for i=0,8 do palette:setColor(i,Color(20*i,40,240)) end
sprite:setPalette(palette)
app.image:clear(4)
app.image:drawPixel(0,0,2)
app.image:drawPixel(1,1,8)
sprite:newFrame()
local hidden = sprite:newLayer()
hidden.isVisible=false
sprite:newCel(hidden,1,Image(1,1,ColorMode.INDEXED),Point(-2,-1)).image:clear(6)
local function composite(s,i)
  local image = Image(s.width,s.height)
  image:drawSprite(s,i)
  return image
end
local before = composite(sprite,1)
steps = sprite.undoHistory.undoSteps
result = run{unused=true}
assert(result.changes==5 and result.cleanup.unused==5 and #sprite.palettes[1]==9)
local review,_,view = request{op="render",preview_id=result.preview_id,frame=2}
assert(review.ok and view.preview:isEqual(before),review.error)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.palettes[1]==4)
assert(sprite.transparentColor==1 and hidden:cel(1).image:getPixel(0,0)==2)
assert(layer:cel(1).image:getPixel(1,1)==3 and layer:cel(1).image:getPixel(2,1)==1)
assert(layer:cel(1).image.id==layer:cel(2).image.id)
assert(before:isEqual(composite(sprite,1)))
app.undo()
assert(#sprite.palettes[1]==9 and sprite.transparentColor==4)
assert(hidden:cel(1).image:getPixel(0,0)==6 and layer:cel(2).image:getPixel(1,1)==8)
assert(layer:cel(1).image.id==layer:cel(2).image.id and before:isEqual(composite(sprite,1)))
app.redo()
assert(sprite.transparentColor==1 and before:isEqual(composite(sprite,2)))
result = run{unused=true}
assert(result.changes==0)
steps = sprite.undoHistory.undoSteps
apply(result)
assert(sprite.undoHistory.undoSteps==steps)
sprite:close()

-- Only unambiguous strays inside the selection are removed. Coordinates
-- are on the canvas, including for offset cels. Keep diagonal neighbors.
sprite = Sprite(12,7)
layer = app.layer
local cel = layer:cel(1)
cel.image=Image(13,6)
cel.position=Point(-1,1)
for _,point in ipairs{{0,0},{1,0},{4,0},{7,0},{10,0},{1,5},{5,5}} do
  cel.image:drawPixel(point[1],point[2],red)
end
local overlay = sprite:newLayer()
local extra = sprite:newCel(overlay,1)
extra.image:drawPixel(4,2,blue)
extra.image:drawPixel(6,1,blue)
extra.image:drawPixel(11,6,blue)
overlay.isEditable=false
hidden = sprite:newLayer()
hidden.isVisible=false
sprite:newCel(hidden,1).image:drawPixel(0,1,blue)
sprite.selection:select(0,0,12,7)
sprite.selection:subtract(0,6,1,1)
steps = sprite.undoHistory.undoSteps
result = run{strays=true}
assert(result.cleanup.strays==3 and result.cleanup.skipped_strays==2)
assert(cel.image:getPixel(1,0)==red)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1)
assert(cel.image:getPixel(0,0)==red and cel.image:getPixel(1,0)==0)
assert(cel.image:getPixel(10,0)==0 and cel.image:getPixel(5,5)==0)
assert(cel.image:getPixel(4,0)==red and cel.image:getPixel(7,0)==red)
assert(extra.image:getPixel(11,6)==blue and cel.image:getPixel(1,5)==red)
assert(hidden:cel(1).image:getPixel(0,1)==blue)
app.undo()
result = run{strays=true}
sprite.selection:deselect()
assert(not request{op="apply",preview_id=result.preview_id}.ok)
result = run{strays=true}
extra.image:drawPixel(0,2,blue)
assert(not request{op="apply",preview_id=result.preview_id}.ok)
assert(cel.image:getPixel(1,0)==red)
assert(not request{op="run",program="stage.cleanup{duplicates=true}"}.ok)
sprite:close()

-- Linked cels are protected even if only one frame is in scope.
sprite = Sprite(4,4,ColorMode.GRAY)
layer = app.layer
layer.isContinuous=true
app.image:drawPixel(1,1,pc.graya(66,100))
sprite:newFrame()
result = run{strays=true,from=2}
assert(result.changes==0 and result.cleanup.skipped_strays==1)
apply(result)
assert(layer:cel(1).image.id==layer:cel(2).image.id)
sprite:close()

-- Native tags shrink with deleted frames. Do not cross a boundary or
-- merge a ping-pong endpoint into an interior frame.
sprite = Sprite(3,3)
layer = app.layer
app.image:clear(red)
for i=2,9 do sprite:newFrame() end
local loop = sprite:newTag(2,4)
loop.name="Run"
loop.aniDir=AniDir.REVERSE
local ping = sprite:newTag(5,8)
ping.name="Bounce"
ping.aniDir=AniDir.PING_PONG
sprite.frames[3].duration=0.029
sprite.frames[4].duration=0.15
app.frame=9
steps = sprite.undoHistory.undoSteps
result = request{op="run",program="stage.cleanup{duplicates=true}",render=true,frame=2}
assert(result.ok,result.error)
assert(result.cleanup.duplicates==3 and result.preview_frame_count==6)
assert(result.duration_ms==279 and result.live_duration_ms==100)
assert(#sprite.frames==9 and app.frame.frameNumber==9 and loop.toFrame.frameNumber==4)
local pending = request{op="inspect",preview_id=result.preview_id,tag="Bounce"}
assert(pending.ok and pending.report.frames==3 and pending.report.duration_ms==400,pending.error)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==6)
assert(app.frame.frameNumber==6)
assert(sprite.frames[2].duration==0.279 and sprite.frames[4].duration==0.2)
assert(loop.fromFrame.frameNumber==2 and loop.toFrame.frameNumber==2)
assert(ping.fromFrame.frameNumber==3 and ping.toFrame.frameNumber==5)
app.undo()
assert(#sprite.frames==9 and loop.toFrame.frameNumber==4 and ping.toFrame.frameNumber==8)
assert(sprite.frames[3].duration==0.029)
result = run({duplicates=true,tag="Run"},[[
  local options = {duplicates=true,tag=args.tag}
  stage.cleanup(options)
  options.tag = "Bounce"
  return "Shorten Run"
]])
assert(result.cleanup.duplicates==2 and result.summary=="Shorten Run")
sprite.frames[3].duration=0.1
assert(not request{op="apply",preview_id=result.preview_id}.ok and #sprite.frames==9)
sprite:close()

-- Empty holds, different hidden cels, distinct metadata, nonadjacent
-- repeats and durations too large for a native frame are left alone.
sprite = Sprite(2,2)
layer = app.layer
app.image:clear(red)
for i=2,7 do sprite:newFrame() end
layer:cel(2).image:clear(blue)
layer:cel(4).properties.note="annotation"
hidden = sprite:newLayer()
hidden.isVisible=false
sprite:newCel(hidden,5).image:clear(blue)
sprite.frames[6].duration=65.5
sprite:newEmptyFrame()
sprite:newEmptyFrame()
result = run{duplicates=true}
assert(result.changes==0)
apply(result)
assert(#sprite.frames==9 and layer:cel(4).properties.note=="annotation")
sprite:close()

-- Compaction remaps tile pixels, including unplaced tiles. Map indices
-- and their packed flags are never interpreted as palette entries.
sprite = Sprite(4,4,ColorMode.INDEXED)
sprite.gridBounds = Rectangle(0,0,2,2)
app.command.NewLayer{tilemap=true}
layer = app.layer
app.useTool{tool="pencil", color=5, layer=layer, tilesetMode=TilesetMode.STACK,
            points={Point(0,0)}}
local set = layer.tileset
local tile = sprite:newTile(set)
local contents = Image(2,2,ColorMode.INDEXED)
contents:clear(9)
tile.image = contents
local map = layer:cel(1).image
map:drawPixel(0,0,pc.tile(1,pc.TILE_XFLIP))
local packed = map.bytes
before = composite(sprite,1)
result = run{unused=true,strays=true}
assert(result.cleanup.unused==253 and result.cleanup.strays==0)
assert(result.cleanup.skipped_strays==1)
tile.image:drawPixel(0,0,2)
assert(not request{op="apply",preview_id=result.preview_id}.ok)
tile.image:drawPixel(0,0,9)
steps=sprite.undoHistory.undoSteps
result = run{unused=true}
review,_,view = request{op="render",preview_id=result.preview_id}
assert(review.ok and view.preview:isEqual(before),review.error)
apply(result)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.palettes[1]==3)
assert(set:tile(1).image:getPixel(0,0)==1 and set:tile(2).image:getPixel(1,1)==2)
assert(layer:cel(1).image.bytes==packed and composite(sprite,1):isEqual(before))
app.undo()
assert(#sprite.palettes[1]==256 and set:tile(1).image:getPixel(0,0)==5)
assert(set:tile(2).image:getPixel(1,1)==9 and layer:cel(1).image.bytes==packed)
sprite:close()

-- The cleanup pass sees earlier staged edits, new poses and their
-- durations. The preview is replayable even with a shorter timeline.
sprite = Sprite(6,6)
app.image:drawPixel(1,1,red)
app.image:drawPixel(2,1,red)
steps = sprite.undoHistory.undoSteps
result = request{op="run",program=[[
  stage.tween(app.cel,{frames=5,dy=2})
  stage.cleanup{duplicates=true}
]],inspect=true,render=true,frame=1,play="all"}
assert(result.ok,result.error)
assert(result.changes==6 and result.report.frames==3 and result.report.duplicates==0)
assert(result.report.duration_ms==500 and result.cleanup.duplicates==2)
assert(#sprite.frames==1 and sprite.undoHistory.undoSteps==steps)
review,_,view = request{op="render",preview_id=result.preview_id,frame=3}
assert(review.ok and review.duration_ms==200)
apply(result)
assert(#sprite.frames==3 and sprite.frames[2].duration==0.2)
assert(view.preview:isEqual(composite(sprite,3)))
app.undo()
assert(sprite.undoHistory.undoSteps==steps and #sprite.frames==1)
sprite:newSlice(0,0,3,3)
for _,program in ipairs{
  "stage.cleanup{duplicates=true}",
  "stage.cleanup{}",
  "stage.cleanup{unused=1}",
  "stage.cleanup{unknown=true}",
  "stage.cleanup{strays=false}",
  "stage.cleanup{unused=true,from=1}",
  "stage.cleanup{strays=true,tag='missing'}",
  "stage.cleanup{strays=true,to=0}",
  "stage.cleanup{strays=true} stage.cleanup{unused=true}",
  "stage.cleanup{strays=true} stage.newFrame()"
} do
  local reply = request{op="run",program=program}
  assert(not reply.ok and not reply.preview_id and #app.sprites==1,program)
end
sprite:close()

-- Erase to the transparent index and respect temporary masks.
sprite = Sprite(5,1,ColorMode.INDEXED)
sprite.transparentColor=5
app.image:clear(5)
app.image:drawPixel(0,0,1)
app.image:drawPixel(4,0,1)
result = run(nil,[[
  local mask = Selection(Rectangle(4,0,1,1))
  stage.withMask(mask,function() stage.cleanup{strays=true} end)
  mask:deselect()
]])
assert(result.cleanup.strays==1)
apply(result)
assert(app.image:getPixel(0,0)==1 and app.image:getPixel(4,0)==5)
sprite:close()
close()
assert(#fs.listFiles(folder)==0 and fs.removeDirectory(folder))
