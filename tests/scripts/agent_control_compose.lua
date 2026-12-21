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

local sprite = Sprite(10,8)
local cel = app.cel
local pc = app.pixelColor
local red,blue=pc.rgba(255,0,0),pc.rgba(0,0,255)
cel.image=Image(2,2)
cel.position=Point(4,3)
cel.image:drawPixel(0,0,red)
local steps = sprite.undoHistory.undoSteps
local program = [[
  local c=app.cel
  stage.draw(c,function(d) d:pixel(3,3,args.red) end)
  assert(c.position==Point(4,3) and c.image.width==2)
  assert(stage.transform(c,{dx=-2,dy=-1})==2)
  assert(stage.replace(c,args.red,args.blue)==2)
  assert(stage.mask(c).bounds==Rectangle(1,2,2,1))
  local counts,best,n = stage.histogram(c)
  assert(n==2 and counts[args.blue]==2 and best==args.blue)
  local image,pos=stage.copy(c)
  assert(pos==Point(1,2) and image:getPixel(0,0)==args.blue)
  image:drawPixel(2,0,math.tointeger(args.blue))
  stage.image(c,image)
  image:clear()
  pos.x=0
  local retained
  stage.draw(c,function(d)
    assert(d:get(3,2)==args.blue)
    d:pixel(9,7,args.red)
    retained=d
  end)
  retained:pixel(1,2,0)
  stage.cleanup{strays=true}
]]
local result,id,view = request{op="run",program=program,args={red=red,blue=blue},
                               render=true,inspect={checks={"strays"}}}
assert(result.ok,result.error)
assert(result.changes==2 and result.cleanup.strays==1 and result.report.strays==0)
assert(view.preview:getPixel(1,2)==blue and view.preview:getPixel(3,2)==blue)
assert(view.preview:getPixel(4,3)==0 and view.preview:getPixel(9,7)==0)
assert(cel.position==Point(4,3) and sprite.undoHistory.undoSteps==steps)
assert(request{op="apply",preview_id=id}.applied==2)
assert(cel.position==Point(1,2) and sprite.undoHistory.undoSteps==steps+1)
local actual = Image(10,8)
actual:drawSprite(sprite,1)
assert(actual:isEqual(view.preview))
app.undo()
assert(cel.position==Point(4,3) and cel.image:getPixel(0,0)==red and cel.image.width==2)
result,id=request{op="run",program=program,args={red=red,blue=blue}}
assert(result.ok,result.error)
cel.image:drawPixel(1,1,red)
assert(not request{op="apply",preview_id=id}.ok)
sprite:close()

-- Net-zero edits disappear. Linked images can compose whole-sprite
-- remaps, but a later remap cannot widen a single-cel edit's scope.
sprite = Sprite(2,2,ColorMode.INDEXED)
app.image:drawPixel(0,0,1)
result,id = request{op="run",program=[[
  stage.replace(app.cel,1,2)
  stage.replace(app.cel,2,1)
]]}
assert(result.ok and result.changes==0)
assert(request{op="apply",preview_id=id}.applied==0)
local layer=app.layer
layer.isContinuous=true
sprite:newFrame()
assert(not request{op="run",program=[[
  stage.replace(app.cel,1,2)
  stage.replace(sprite,2,3)
]]}.ok)
result,id = request{op="run",program=[[
  assert(stage.replace(sprite,1,2)==2)
  assert(stage.replace(sprite,2,3)==2)
]]}
assert(result.ok,result.error)
assert(request{op="apply",preview_id=id}.applied==1)
assert(layer:cel(1).image.id==layer:cel(2).image.id and layer:cel(1).image:getPixel(0,0)==3)
app.undo()
assert(layer:cel(2).image:getPixel(0,0)==1)
sprite:close()

-- Cancelling a raster edit must leave later structural edits protected
-- against direct image writes that do not increment native Undo.
sprite=Sprite(3,1,ColorMode.INDEXED)
app.image:drawPixel(0,0,1)
result,id=request{op="run",program=[[
  stage.replace(app.cel,1,2)
  stage.replace(app.cel,2,1)
  stage.newFrame(2)
]]}
assert(result.ok,result.error)
app.image:drawPixel(1,0,1)
assert(not request{op="apply",preview_id=id}.ok and #sprite.frames==1)
sprite:close()

-- Indexed visibility follows a staged swatch. A temporary index can
-- disappear before the final palette is shrunk.
sprite=Sprite(3,1,ColorMode.INDEXED)
local p=sprite.palettes[1]
p:resize(5)
p:setColor(1,Color(255,0,0))
p:setColor(2,Color(0,255,0))
app.image:drawPixel(0,0,1)
result,id=request{op="run",program=[[
  assert(stage.mask(app.cel).bounds.width==1)
  stage.palette(sprite.palettes[1],{[1]=Color(0,0,0,0)})
  assert(stage.mask(app.cel).isEmpty)
  local _,_,count=stage.histogram(app.cel)
  assert(count==0)
]]}
assert(result.ok,result.error)
assert(request{op="discard",preview_id=id}.ok)
result,id=request{op="run",program=[[
  stage.replace(app.cel,1,4)
  stage.replace(app.cel,4,2)
  local copy=Palette(sprite.palettes[1])
  copy:resize(3)
  stage.palette(sprite.palettes[1],copy)
]]}
assert(result.ok,result.error)
assert(request{op="apply",preview_id=id}.applied==2)
assert(#p==3 and app.image:getPixel(0,0)==2)
app.undo()
assert(#p==5 and app.image:getPixel(0,0)==1)
sprite:close()
