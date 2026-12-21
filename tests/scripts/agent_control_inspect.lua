-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local fs = app.fs
local folder = fs.joinPath(fs.userConfigPath,"inspect-"..tostring(Uuid()))
assert(fs.makeDirectory(folder))
local handle,close = newSession(folder)
local function request(input)
  return handle(json.encode(input))
end
local function inspect(options)
  local reply = request(options)
  assert(reply.ok,reply.error)
  assert(not reply.image and not reply.preview_image)
  return reply.report
end

-- Eight-connected neighbors include diagonals, even across layers.
-- A hidden layer does not connect visible dots or create new ones.
local sprite = Sprite(7,5)
local layer = app.layer
local pc = app.pixelColor
local red,blue = pc.rgba(255,0,0),pc.rgba(0,0,255)
app.image:drawPixel(0,0,red)
app.image:drawPixel(6,0,red)
app.image:drawPixel(2,2,red)
app.image:drawPixel(0,4,pc.rgba(255,0,0,1))
local overlay = sprite:newLayer()
sprite:newCel(overlay,1).image:drawPixel(3,3,blue)
local hidden = sprite:newLayer()
local invisible = sprite:newCel(hidden,1)
invisible.image:drawPixel(1,0,blue)
invisible.image:drawPixel(6,4,blue)
hidden.isVisible=false
sprite.selection:select(2,2,2,2)
app.layer=layer
local steps = sprite.undoHistory.undoSteps
local report = inspect{op="inspect",checks={"strays"},limit=2}
assert(report.width==7 and report.height==5 and report.frames==1 and report.duration_ms==100)
assert(report.strays==3 and not report.unused and not report.duplicates)
local dots = report.examples.strays
assert(#dots==2 and dots[1].frame==1 and dots[1].x==0 and dots[1].y==0)
assert(dots[2].x==6 and dots[2].y==0)
report = inspect{op="inspect",checks={"strays"},limit=0}
assert(report.strays==3 and not report.examples)
assert(#fs.listFiles(folder)==0 and #app.sprites==1 and app.sprite==sprite)
assert(app.layer==layer and sprite.selection.bounds==Rectangle(2,2,2,2))
assert(sprite.undoHistory.undoSteps==steps)
sprite:close()

-- Compare across nonconsecutive frames and different durations. Skip
-- empty frames for alignment and duplicates. Match the first occurrence.
sprite = Sprite(10,8)
layer = app.layer
for i=2,7 do sprite:newEmptyFrame() end
for _,item in ipairs{{2,1,1,red},{3,1,1,blue},{4,3,3,red},{5,1,1,red},{7,1,1,red}} do
  local cel = sprite:newCel(layer,item[1],Image(2,2),Point(item[2],item[3]))
  cel.image:clear(item[4])
end
sprite.frames[5].duration=0.15
local tag = sprite:newTag(3,6)
tag.name="Loop"
tag.aniDir=AniDir.REVERSE
app.frame=5
report = inspect{op="inspect"}
assert(report.first==1 and report.last==7 and report.frames==7 and report.duration_ms==750)
assert(report.empty==2 and report.examples.empty[1]==1 and report.examples.empty[2]==6)
assert(report.strays==0 and not report.examples.strays)
assert(report.duplicates==2 and report.examples.duplicates[1].frame==5)
assert(report.examples.duplicates[1].match==2 and report.examples.duplicates[2].match==2)
assert(report.baseline.frame==2 and report.baseline.edge=="bottom" and report.baseline.value==2)
assert(report.alignment==1 and report.examples.alignment[1].frame==4)
assert(report.examples.alignment[1].delta==2 and app.frame.frameNumber==5)
report = inspect{op="inspect",tag="Loop",checks={"alignment","duplicates"},edge="left",tolerance=2}
assert(report.first==3 and report.last==6 and report.duration_ms==450)
assert(report.duplicates==0 and report.alignment==0 and report.baseline.value==1)
assert(not report.examples and not report.empty and not report.strays)
report = inspect{op="inspect",from=4,to=6,checks={"alignment"},edge="right",tolerance=1}
assert(report.alignment==1 and report.baseline.frame==4 and report.baseline.value==4)
assert(report.examples.alignment[1].delta==-2)
report = inspect{op="inspect",from=6,to=6,checks={"alignment","empty","duplicates"}}
assert(report.empty==1 and report.duplicates==0 and report.alignment==0 and not report.baseline)
sprite:close()

-- Indexed swatches are distinct even if their colors match. Count
-- references from hidden, off-canvas and unplaced tile artwork too.
sprite = Sprite(4,4,ColorMode.INDEXED)
sprite.transparentColor=3
local p = sprite.palettes[1]
p:resize(7)
p:setColor(1,Color(255,0,0))
p:setColor(2,Color(255,0,0))
app.image:clear(3)
app.image:drawPixel(1,1,1)
hidden = sprite:newLayer()
hidden.isVisible=false
local off = Image(1,1,ColorMode.INDEXED)
off:clear(4)
sprite:newCel(hidden,1,off,Point(10,10))
app.command.NewLayer{tilemap=true,gridBounds=Rectangle(0,0,2,2)}
local set = app.layer.tileset
local tile = sprite:newTile(set)
tile.image:clear(5)
local map = Image(2,2,ColorMode.TILEMAP)
map:clear(1)
sprite:newCel(app.layer,1,map)
local spare = sprite:newTile(set)
spare.image:clear(6)
report = inspect{op="inspect",checks={"unused"}}
assert(report.unused==2 and not report.strays)
local swatches = report.examples.unused
assert(#swatches==2 and swatches[1].palette_frame==1)
assert(swatches[1].index==0 and swatches[2].index==2)
sprite:close()

-- Compare raw color values including alpha in truecolor images.
for _,mode in ipairs{ColorMode.RGB,ColorMode.GRAY} do
  sprite=Sprite(4,2,mode)
  p=sprite.palettes[1]
  p:resize(3)
  p:setColor(0,Color(60,60,60,128))
  p:setColor(1,Color(60,60,60,255))
  p:setColor(2,Color(170,170,170))
  app.image:drawPixel(0,0,mode==ColorMode.GRAY and pc.graya(60,128) or pc.rgba(60,60,60,128))
  sprite:newEmptyFrame()
  sprite:newCel(sprite.layers[1],2).image:clear(mode==ColorMode.GRAY and pc.graya(170) or pc.rgba(170,170,170))
  report=inspect{op="inspect",checks={"unused"}}
  assert(report.unused==1 and report.examples.unused[1].index==1)
  report=inspect{op="inspect",from=2,checks={"unused"},limit=1}
  assert(report.unused==2 and #report.examples.unused==1 and report.examples.unused[1].index==0)
  sprite:close()
end

-- Inspect a frozen preview in the run call, then check the staged tag
-- again without re-executing the program or consuming the preview ID.
sprite = Sprite(7,4)
layer = app.layer
app.image:drawPixel(1,1,red)
app.image:drawPixel(1,2,red)
app.image:drawPixel(6,3,blue)
steps = sprite.undoHistory.undoSteps
local staged,id = request{op="run",inspect={tag="Walk",checks={"strays","duplicates"}},
  program=[[
    stage.draw(app.cel,function(d) d:pixel(6,3,0) end)
    local frame=stage.newFrame()
    stage.newCel(app.layer,frame,function(d) d:line(1,1,1,2,app.pixelColor.rgba(255,0,0)) end)
    stage.newTag("Walk",1,frame)
    return "Clean up and hold"
  ]]}
assert(staged.ok,staged.error)
assert(staged.report and staged.report.frames==2 and staged.report.strays==0)
assert(staged.report.duplicates==1 and staged.changes==4 and not staged.report.unused)
local live,still = request{op="inspect"}
assert(live.ok and live.report.strays==1 and live.report.frames==1 and not live.preview_id)
assert(still==id and #sprite.frames==1 and #sprite.tags==0 and app.image:getPixel(6,3)==blue)
local again
again,still=request{op="inspect",preview_id=id,tag="Walk",limit=0}
assert(again.ok and again.preview_id==id and still==id and not again.report.examples)
assert(again.report.duplicates==1 and again.report.strays==0)
assert(not request{op="inspect",preview_id="unknown"}.ok)
assert(sprite.undoHistory.undoSteps==steps and #app.sprites==1 and #fs.listFiles(folder)==0)
assert(request{op="apply",preview_id=id}.applied==4)
assert(sprite.undoHistory.undoSteps==steps+1 and #sprite.frames==2)
report=inspect{op="inspect",tag="Walk",limit=0}
assert(json.encode(again.report)==json.encode(report))
assert(not request{op="inspect",preview_id=id}.ok)
app.undo()
app.frame=1
assert(#sprite.frames==1 and app.image:getPixel(6,3)==blue)
staged,id=request{op="run",inspect=true,program=[[
  stage.draw(app.cel,function(d) d:pixel(6,3,0) end)
]]}
assert(staged.ok and staged.report and staged.report.strays==0)
app.image:drawPixel(0,0,blue)
local failed
failed,still=request{op="inspect",preview_id=id}
assert(not failed.ok and still==id and app.image:getPixel(6,3)==blue)
assert(request{op="discard",preview_id=id}.discarded)


-- Strict options prevent an accidental inspection of the wrong source.
for _,bad in ipairs{
  {limit=-1},{limit=17},{limit=1.5},{checks={"bogus"}},{checks={"empty","empty"}},
  {checks="alignment"},{checks={}},{tolerance=-1},{edge="side"},
  {edge="top",checks={"unused"}},{tag="Missing"},{tag="Missing",from=1},
  {from=0},{to=3},{from=1.5},{previewId="unknown"},{check="empty"}
} do
  bad.op="inspect"
  assert(not request(bad).ok,json.encode(bad))
end
for _,bad in ipairs{"bad",{op="inspect"},{preview_id="live"},{checks={"bad"}}} do
  assert(not request{op="run",inspect=bad,program="return 'ignored'"}.ok)
end
-- Resolve staged ranges before publishing a requested image.
assert(not request{op="run",inspect={tag="Missing"},render=true,program="return 'ignored'"}.ok)
assert(#app.sprites==1 and #fs.listFiles(folder)==0)
sprite:close()
assert(not request{op="inspect"}.ok)

-- Different pixels at the same bounds are never enough to mark a
-- duplicate, even for very similar colors. A repeat of either is valid.
sprite=Sprite(2,1)
layer=app.layer
for i,colors in ipairs{{1,32},{2,1},{2,1},{1,32}} do
  if i>1 then
    sprite:newEmptyFrame()
    sprite:newCel(layer,i)
  end
  local img=layer:cel(i).image
  img:drawPixel(0,0,pc.rgba(colors[1],0,0))
  img:drawPixel(1,0,pc.rgba(colors[2],0,0))
end
report=inspect{op="inspect",checks={"duplicates"}}
assert(report.duplicates==2 and report.examples.duplicates[1].match==2)
assert(report.examples.duplicates[2].match==1)
local full,remaining,view=request{op="run",program="return 'Checked'",render=true,
                                inspect={checks={"duplicates"},limit=0}}
assert(full.ok and full.report.duplicates==2 and full.preview_image and view)
assert(request{op="discard",preview_id=remaining}.ok)
sprite:close()
close()
assert(#fs.listFiles(folder)==0 and fs.removeDirectory(folder))
