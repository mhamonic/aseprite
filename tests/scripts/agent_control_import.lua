-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local fs = app.fs
local folder = fs.joinPath(fs.userConfigPath,"import-"..tostring(Uuid()))
assert(fs.makeDirectory(folder))
local handle,close = newSession(folder)
local function request(input)
  return handle(json.encode(input))
end
local function run(args,program)
  return request{op="run",program=program or "stage.importSheet(args)",args=args}
end
local function apply(id,changes)
  local reply = request{op="apply",preview_id=id}
  assert(reply.ok and reply.applied==changes,reply.error)
end
local function composite(sprite,i)
  local image = Image(sprite.width,sprite.height)
  image:drawSprite(sprite,i)
  return image
end

-- A partially filled sheet with margins, gutters and a blank exposure.
local path = fs.joinPath(folder,"Moves.png")
local sheet = Image(13,7)
local rgb = app.pixelColor.rgba
for i=1,6 do
  local x,y = 1+(i-1)%3*4,1+(i-1)//3*3
  if i~=2 then sheet:drawPixel(x+1,y+1,rgb(30*i,60,90)) end
end
sheet:drawPixel(0,0,0xffffffff)
assert(sheet:saveAs(path))
local sprite = Sprite(3,2)
local original = app.layer
local oldTag = sprite:newTag(1,1)
oldTag.name="Previous"
local steps = sprite.undoHistory.undoSteps
local args = {file=path,x=1,y=1,padding=1,count=5,tags={"Walk","Jump"},ms=75}
local result,id,view = request{op="run",program="stage.importSheet(args)",args=args,
                               render=true,frame=5,inspect=true,play="all"}
assert(result.ok,result.error)
assert(result.report.frames==5 and result.report.empty==1 and result.report.duration_ms==375)
assert(view.preview:getPixel(1,1)==rgb(150,60,90) and result.preview_frame_count==5)
assert(#app.sprites==1 and app.sprite==sprite and app.layer==original)
assert(#sprite.frames==1 and #sprite.layers==1 and sprite.undoHistory.undoSteps==steps)
assert(result.summary:find("5 frames") and result.summary:find("2 tags"))
-- No source is read again during review or Apply.
assert(os.remove(path))
local jump = request{op="inspect",preview_id=id,tag="Jump"}
assert(jump.ok and jump.report.first==4 and jump.report.last==5,jump.error)
apply(id,result.changes)
assert(#sprite.layers==2 and sprite.layers[1]==original and #sprite.frames==5)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.tags==3)
assert(oldTag.toFrame.frameNumber==1)
local layer = sprite.layers[2]
assert(layer.name=="Moves" and #layer.cels==5 and layer:cel(2).image:isEmpty())
for i=1,5 do
  local pixel = i==2 and 0 or rgb(30*i,60,90)
  assert(layer:cel(i).image:getPixel(1,1)==pixel and sprite.frames[i].duration==0.075)
end
assert(composite(sprite,5):isEqual(view.preview))
app.undo()
assert(#sprite.layers==1 and #sprite.frames==1 and #sprite.tags==1)
assert(sprite.frames[1].duration==0.1 and sprite.undoHistory.undoSteps==steps)
app.redo()
assert(composite(sprite,5):isEqual(view.preview) and oldTag.toFrame.frameNumber==1)
sprite:close()

-- Round trip a real Agent Control export including its blank hold,
-- nonuniform frame timing and a tag with a nonzero starting frame.
sprite = Sprite(4,3)
app.image:drawPixel(1,0,rgb(255,0,0))
sprite:newEmptyFrame()
sprite:newEmptyFrame()
sprite:newCel(sprite.layers[1],3).image:drawPixel(3,1,rgb(40,50,60,127))
sprite:newFrame()
local expected = {}
for i,ms in ipairs{50,29,100,125} do
  sprite.frames[i].duration = (ms+0.01)/1000
  expected[i] = composite(sprite,i)
end
local tag = sprite:newTag(2,4)
tag.name="Dash"
tag.aniDir=AniDir.PING_PONG_REVERSE
tag.repeats=3
tag.color=Color(30,150,210)
tag.data="test hold"
local output = request{op="export",name="Hero",columns=3,padding=2}
assert(output.ok,output.error)
sprite:close()

sprite = Sprite(4,3)
original = app.layer
app.image:clear(0xff0000ff)
steps = sprite.undoHistory.undoSteps
local data = fs.joinPath(output.directory,output.data)
local texture = fs.joinPath(output.directory,output.sheet)
result,id,view = request{op="run",args={file=data,name="Imported",start=2},
                        program="stage.importSheet(args)",render=true,frame=4,
                        inspect={tag="Dash"},play="tag"}
assert(result.ok,result.error)
assert(result.report.first==3 and result.report.last==5 and result.report.duration_ms==254)
assert(result.report.empty==1 and view.playback().frame==5 and view.preview:isEqual(expected[3]))
assert(sprite.undoHistory.undoSteps==steps and #sprite.layers==1 and #sprite.tags==0)
apply(id,result.changes)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==5)
layer = sprite.layers[2]
assert(layer.name=="Imported" and not layer:cel(1) and original:cel(1).image:getPixel(0,0)==0xff0000ff)
for i,ms in ipairs{50,29,100,125} do
  assert(sprite.frames[i+1].duration==ms/1000 and composite(sprite,i+1):isEqual(expected[i]))
end
tag = sprite.tags[1]
assert(tag.name=="Dash" and tag.fromFrame.frameNumber==3 and tag.toFrame.frameNumber==5)
assert(tag.aniDir==AniDir.PING_PONG_REVERSE and tag.repeats==3)
assert(tag.color==Color(30,150,210) and tag.data=="test hold")
app.undo()
assert(sprite.undoHistory.undoSteps==steps and #sprite.frames==1 and #sprite.layers==1)
assert(os.remove(data) and os.remove(texture) and fs.removeDirectory(output.directory))
sprite:close()

-- A native Image can be sliced without file I/O. Column-major order,
-- layer handles and multiple imports share one structural timeline.
sprite = Sprite(5,4)
sprite.frames[1].duration=0.225
steps = sprite.undoHistory.undoSteps
result,id = run(nil,[[
  local image = Image(6,4)
  for i=1,6 do
    image:clear(Rectangle((i-1)%3*2,(i-1)//3*2,2,2),app.pixelColor.rgba(i*30,60,90))
  end
  local options = {image=image,width=2,height=2,columns=2,order="columns",tags={"A","B"}}
  local first,last,layer = stage.importSheet(options)
  assert(first==1 and last==4)
  stage.moveCel(layer,1,1,Point(1,2))
  options.tags[1]="Changed"
  local a,b = stage.importSheet{image=image,x=4,width=2,height=2,rows=1,
                                tag="C",name="Third",start=last+1}
  assert(a==5 and b==5)
  image:clear(0xff0000ff)
  return "Custom summary"
]])
assert(result.ok and result.summary=="Custom summary",result.error)
apply(id,result.changes)
assert(#sprite.frames==5 and sprite.undoHistory.undoSteps==steps+1)
assert(#sprite.tags==3 and sprite.tags[1].name=="A" and sprite.tags[2].toFrame.frameNumber==4)
assert(sprite.layers[2]:cel(1).position==Point(1,2))
assert(sprite.layers[3].name=="Third" and sprite.layers[3]:cel(5).image:getPixel(0,0)==rgb(90,60,90))
assert(sprite.frames[1].duration==0.225 and sprite.frames[2].duration==0.1)
for i,n in ipairs{1,4,2,5} do
  assert(sprite.layers[2]:cel(i).image:getPixel(0,0)==rgb(n*30,60,90))
end
app.undo()
assert(#sprite.frames==1 and #sprite.tags==0 and #sprite.layers==1)
sprite:close()

-- Raw indexed images retain their indices and mask. Changing the
-- palette or even a single live pixel invalidates the proposal.
sprite = Sprite(3,3,ColorMode.INDEXED)
sprite.transparentColor=4
sprite.palettes[1]:setColor(3,Color(80,40,10))
app.image:clear(4)
local indexed = [[
  local spec = sprite.spec
  spec.width = 6
  local image = Image(spec)
  image:clear(4)
  image:drawPixel(5,1,3)
  stage.importSheet{image=image}
]]
result,id = run(nil,indexed)
assert(result.ok,result.error)
sprite.palettes[1]:setColor(3,Color(10,40,80))
assert(not request{op="apply",preview_id=id}.ok)
result,id = run(nil,indexed)
assert(result.ok,result.error)
app.image:drawPixel(0,1,2)
assert(not request{op="render",preview_id=id,frame=2}.ok)
assert(not request{op="apply",preview_id=id}.ok and #sprite.layers==1)
result,id = run(nil,indexed)
assert(result.ok,result.error)
apply(id,result.changes)
layer = sprite.layers[2]
assert(layer:cel(2).image:getPixel(2,1)==3 and layer:cel(1).image:getPixel(0,0)==4)
assert(sprite.transparentColor==4 and #sprite.frames==2)
app.undo()
assert(not run(nil,"stage.importSheet{image=Image(3,3)}").ok)
sprite.palettes[1]:resize(5)
assert(not run(nil,[[
  local image = Image(sprite.spec)
  image:clear(8)
  stage.importSheet{image=image}
]]).ok)
sprite:close()

-- Decode indexed PNGs using their own palette and transparent index.
local indexedSource = Sprite(4,2,ColorMode.INDEXED)
indexedSource.palettes[1]:setColor(2,Color(10,50,90))
app.image:drawPixel(1,1,2)
app.image:drawPixel(3,1,2)
assert(indexedSource:saveAs(path))
indexedSource:close()
sprite = Sprite(2,2)
steps = sprite.undoHistory.undoSteps
result,id,view = request{op="run",program=[[
  stage.importSheet(args)
  -- Remove the starter layer whose empty cel is unique to frame 1.
  stage.deleteLayer(sprite.layers[1])
  stage.cleanup{duplicates=true}
]],args={file=path,tag="Blink"},inspect={tag="Blink"},render=true}
assert(result.ok,result.error)
assert(result.cleanup.duplicates==1)
assert(result.report.frames==1 and result.report.duration_ms==200)
assert(view.preview:getPixel(1,1)==rgb(10,50,90) and view.preview:getPixel(0,0)==0)
assert(result.summary:find("2 frames") and result.summary:find("Remove 1 frame"))
apply(id,result.changes)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==1 and sprite.frames[1].duration==0.2)
app.undo()
assert(#sprite.layers==1 and #sprite.tags==0 and sprite.frames[1].duration==0.1)
sprite:close()

-- JSON frame rectangles can be tightly packed. Preserve the cel offset
-- and reject malformed metadata without modifying the target.
sprite = Sprite(5,5)
steps = sprite.undoHistory.undoSteps
data = fs.joinPath(folder,"Packed.json")
local function write(text)
  local file = assert(io.open(data,"wb"))
  assert(file:write(text))
  file:close()
end
local function packed()
  return {
    meta={image="Moves.png",size={w=4,h=2}},
    frames={{frame={x=1,y=1,w=1,h=1},sourceSize={w=5,h=5},rotated=false,trimmed=true,
             spriteSourceSize={x=2,y=3,w=1,h=1},duration=65}}
  }
end
write(json.encode(packed()))
result,id = run{file=data,ms=123}
assert(result.ok,result.error)
apply(id,result.changes)
local cel = sprite.layers[2]:cel(1)
assert(cel.bounds==Rectangle(2,3,1,1) and sprite.frames[1].duration==0.123)
assert(composite(sprite,1):getPixel(2,3)==rgb(10,50,90))
app.undo()
for _,change in ipairs{
  function(t) t.meta.image="../Moves.png" end,
  function(t) t.meta.size.w=3 end,
  function(t) t.frames[1].frame.x=4 end,
  function(t) t.frames[1].spriteSourceSize.y=5 end,
  function(t) t.frames[1].sourceSize.w=6 end,
  function(t) t.frames[1].rotated=true end,
  function(t) t.frames[1].duration=0 end,
  function(t) t.meta.frameTags={{name="Bad",from=0,to=1,direction="forward"}} end,
  function(t) t.frames={test=t.frames[1]} end
} do
  local input = packed()
  change(input)
  write(json.encode(input))
  result,id = run{file=data}
  assert(not result.ok and not id and #app.sprites==1 and app.sprite==sprite)
  assert(sprite.undoHistory.undoSteps==steps and #sprite.layers==1 and #sprite.frames==1)
end
write("{invalid")
assert(not run{file=data}.ok)
assert(os.remove(data) and os.remove(path))
sprite:close()

-- Reject invalid grids before issuing a preview ID. Never clip a cell,
-- drop part of a frame or silently accept a missing source.
sprite = Sprite(3,2)
steps = sprite.undoHistory.undoSteps
assert(sheet:saveAs(path))
for _,bad in ipairs{
  {x=11},{y=6},{x=-1},{x=1.5},{width=4},{height=0},{padding=-1},{columns=5},{rows=4},
  {count=0},{count=13},{start=3},{ms=0},{ms=65536},{ms=1.2},{name=42},{order="reverse"},
  {tags={"A"}},{tags="A"},{tag="A",tags={"B"}},{tag=false},{missing=true}
} do
  bad.file = path
  result,id = run(bad)
  assert(not result.ok and not id,json.encode(bad))
  assert(app.sprite==sprite and #app.sprites==1 and #sprite.layers==1)
  assert(#sprite.frames==1 and sprite.undoHistory.undoSteps==steps)
end
assert(not run{file=data}.ok)
assert(not run{file="bad.gif"}.ok)
assert(not run(nil,"stage.importSheet{}").ok)
assert(not run({file=path},"stage.importSheet{file=args.file,image=app.image}").ok)
assert(not run(nil,"stage.importSheet{image=app.image,width=3,height=2,count=2}").ok)
app.layer.isEditable=false
assert(not run{file=path}.ok)
app.layer.isEditable=true
result,id = run{file=path,count=2}
assert(result.ok,result.error)
assert(request{op="discard",preview_id=id}.discarded)
assert(#sprite.frames==1 and #sprite.layers==1 and not request{op="apply",preview_id=id}.ok)
assert(os.remove(path))
sprite:close()
close()
assert(#fs.listFiles(folder)==0 and fs.removeDirectory(folder))
