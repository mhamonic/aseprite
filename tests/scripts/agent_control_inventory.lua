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


local sprite=Sprite(5,4,ColorMode.INDEXED)
local layer=app.layer
layer.name="Ink"
layer.isContinuous=true
app.image:drawPixel(0,0,1)
sprite:newFrame()
sprite:newEmptyFrame()
local group=sprite:newGroup()
group.name="Body"
layer.parent=group
local extra=sprite:newLayer()
extra.name="Hat"
extra.isVisible=false
local tag=sprite:newTag(1,2)
tag.name="Standing"
tag.aniDir=AniDir.PING_PONG_REVERSE
tag.repeats=4
local function inventory(options)
  options.op="inspect"
  options.checks={"structure"}
  local result=request(options)
  assert(result.ok,result.error)
  return result.report.structure
end
local steps=sprite.undoHistory.undoSteps
local info=inventory{}
assert(info.mode=="indexed" and info.layers==3 and info.groups==1 and info.cels==2)
assert(info.linked_images==1 and info.linked_cels==2 and info.tags==1 and info.palettes==1)
local rows=info.examples
assert(#rows.layers==2 and rows.layers[1].kind=="group" and rows.layers[1].name=="Body")
assert(rows.layers[2].name=="Ink" and rows.layers[2].parent==1 and rows.layers[2].cels==2)
assert(rows.links[1].layer==2 and rows.links[1].count==2 and rows.links[1].last==2)
assert(rows.tags[1].direction=="pingpong_reverse" and rows.tags[1].repeats==4)
assert(rows.palettes[1].size==#sprite.palettes[1] and rows.palettes[1].frame==1)
info=inventory{offset=2}
assert(#info.examples.layers==1 and info.examples.layers[1].index==3 and
       info.examples.layers[1].visible==false and not info.examples.tags)
info=inventory{limit=0,tag="Standing"}
assert(not info.examples and info.linked_cels==2)
info=inventory{from=2,to=3}
assert(info.cels==1 and info.linked_cels==0 and info.tags==1 and info.palettes==1)
assert(inventory{from=3}.tags==0)
assert(not request{op="inspect",offset=1}.ok)
assert(not request{op="inspect",checks={"structure"},offset=-1}.ok)
local result,id=request{op="run",program=[[
  stage.layer(sprite.layers[1].layers[1],{name="Line"})
  stage.newTag("Finish",3,3)
]],inspect={checks={"structure","loop"}}}
assert(result.ok,result.error)
assert(result.report.loop and result.report.structure.tags==2 and result.report.structure.linked_cels==2)
assert(inventory{preview_id=id}.examples.layers[2].name=="Line")
assert(inventory{}.examples.layers[2].name=="Ink" and sprite.undoHistory.undoSteps==steps)
assert(request{op="apply",preview_id=id}.applied==2)
assert(layer.name=="Line" and #sprite.tags==2)
app.undo()
assert(layer.name=="Ink" and #sprite.tags==1)
sprite:close()

sprite=Sprite(8,6)
app.command.NewLayer{tilemap=true,gridBounds=Rectangle(0,0,2,2)}
info=inventory{}
assert(info.layers==2 and info.tilesets==1 and info.examples.layers[2].kind=="tilemap")
sprite:close()
