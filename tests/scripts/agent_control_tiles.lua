-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local handle = dofile(dir .. "session.lua")()
package.path = oldPath

local function run(program, args, frame)
  return handle(json.encode{op="run", program=program, args=args,
                            frame=frame, render=frame~=nil})
end
local function request(op, id, frame)
  return handle(json.encode{op=op, preview_id=id, frame=frame})
end
local function verify(sprite, view)
  local image = Image(sprite.width, sprite.height)
  image:drawSprite(sprite, view.frame)
  assert(view.preview:isEqual(image))
end

-- Tile coordinates refer to the visible grid, even for a cropped cel.
-- Preserve existing flips during replacement and freeze the callback.
local pc = app.pixelColor
local red,blue = pc.rgba(255,0,0),pc.rgba(0,0,255)
local sprite = Sprite(8,6)
app.command.NewLayer{tilemap=true,gridBounds=Rectangle(0,0,2,2)}
local map = app.layer
local set = map.tileset
for _,ink in ipairs{red,blue} do
  local image = Image(2,2)
  image:drawPixel(0,0,ink)
  sprite:newTile(set).image = image
end
local image = Image(2,1,ColorMode.TILEMAP)
image:drawPixel(0,0,pc.tile(1,pc.TILE_XFLIP))
image:drawPixel(1,0,1)
local cel = sprite:newCel(map,1,image,Point(2,2))
local steps = sprite.undoHistory.undoSteps
local result,id,view = run([[
  local saved
  local n=stage.tiles(app.cel,function(m)
    saved=m
    assert(m.width==4 and m.height==3)
    local index,flags=m:get(1,1)
    assert(index==1 and flags==app.pixelColor.TILE_XFLIP)
    assert(m:count(1)==2 and m:count(0)==10)
    m:replace(args.old,args.new)
    m:set(0,0,1,app.pixelColor.TILE_YFLIP)
  end)
  saved:set(0,0,0)
  return n.." cells"
]], {old=1,new=2},1)
assert(result.ok,result.error)
assert(result.summary=="3 cells" and result.changes==1)
assert(cel.image:isEqual(image) and cel.position==Point(2,2) and #app.sprites==1)
assert(view.live:getPixel(3,2)==red and view.preview:getPixel(3,2)==blue)
assert(view.preview:getPixel(0,1)==red and view.preview:getPixel(4,2)==blue)
assert(request("apply",id).applied==1)
assert(sprite.undoHistory.undoSteps==steps+1 and cel.bounds==Rectangle(0,0,6,4))
assert(cel.image:getPixel(1,1)==pc.tile(2,pc.TILE_XFLIP))
verify(sprite,view)
app.undo()
assert(cel.image:isEqual(image) and cel.position==Point(2,2))
app.redo()
verify(sprite,view)
app.undo()

-- Direct pixel writes on a referenced tile bypass the undo stack.
-- Never apply a map that no longer means what the preview showed.
local replace = "stage.tiles(app.cel,function(m) m:replace(1,2) end)"
result,id = run(replace)
assert(result.ok,result.error)
set:tile(2).image:drawPixel(0,1,red)
assert(not request("render",id,1).ok)
assert(not request("apply",id).ok and cel.image:isEqual(image))
set:tile(2).image:drawPixel(0,1,0)
result,id = run(replace)
assert(result.ok,result.error)
cel.image:drawPixel(1,0,0)
assert(not request("apply",id).ok)
cel.image:drawPixel(1,0,1)


-- Fill and overlap-safe copies use the current scratch map. Selections
-- restrict destinations without hiding sources outside the selection.
result,id,view = run([[
  local n=stage.tiles(app.cel,function(m)
    m:fill(0,0,3,1,2,app.pixelColor.TILE_YFLIP)
    m:set(1,0,1)
    m:copy(0,0,3,1,1,0)
    m:fill(0,2,4,1,1)
    m:replace(1,0)
  end)
  return tostring(n)
]],nil,1)
assert(result.ok,result.error)
assert(result.summary=="5" and request("apply",id).applied==1)
local flipped = pc.tile(2,pc.TILE_YFLIP)
for x,value in ipairs{flipped,flipped,0,flipped} do
  assert(cel.image:getPixel(x-1,0)==value)
end
assert(cel.image:getPixel(1,1)==0 and cel.image.height==2)
verify(sprite,view)
app.undo()
sprite.selection:select(4,2,2,2)
result,id = run("return tostring(stage.tiles(app.cel,function(m) m:copy(1,1,1,1,2,1) end))")
assert(result.ok and result.summary=="1",result.error)
assert(request("apply",id).applied==1)
assert(cel.image:getPixel(1,0)==pc.tile(1,pc.TILE_XFLIP))
app.undo()
result,id = run(replace)
assert(result.ok,result.error)
sprite.selection:deselect()
assert(not request("apply",id).ok and cel.image:isEqual(image))
result,id = run([[
  return tostring(stage.withMask(Selection(3,3,1,1),function()
    return stage.tiles(app.cel,function(m) m:fill(0,0,m.width,m.height,2) end)
  end))
]])
assert(result.ok and result.summary=="1",result.error)
assert(request("apply",id).applied==1 and sprite.selection.isEmpty)
assert(cel.image:getPixel(0,0)==2 and cel.image:getPixel(1,0)==1)
app.undo()
steps = sprite.undoHistory.undoSteps
result,id = run("stage.tiles(app.cel,function(m) m:set(0,0,1) m:set(0,0,0) end)")
assert(result.changes==0 and request("apply",id).applied==0 and sprite.undoHistory.undoSteps==steps)


-- Replace shared artwork on two layers and append a new tile to the
-- same set. A flipped reference on another frame renders the new art.
sprite:newEmptyFrame()
local later = sprite:newCel(map,2,image,Point(0,0))
app.command.NewLayer{tilemap=true,gridBounds=Rectangle(0,0,2,2)}
local other = app.layer
other.tileset=set
local second = sprite:newCel(other,1,image,Point(4,4))
app.layer=map
app.frame=1
local edit = [[
  local green = app.pixelColor.rgba(0,255,0)
  stage.tile(app.layer,1,function(d) d:pixel(0,0,green) end)
  local source = Image(2,2)
  source:clear(0xffffffff)
  local id = stage.newTile(app.layer,source)
  source:clear()
  stage.tiles(app.cel,function(m) m:set(0,0,id) end)
  return "New tile "..id
]]
steps = sprite.undoHistory.undoSteps
result,id,view = run(edit,nil,1)
assert(result.ok,result.error)
assert(result.changes==3 and result.summary=="New tile 3")
local green = pc.rgba(0,255,0)
assert(#set==3 and set:tile(1).image:getPixel(0,0)==red)
assert(view.preview:getPixel(1,1)==0xffffffff and view.preview:getPixel(5,4)==green)
local review,_,nextView = request("render",id,2)
assert(review.ok and nextView.preview:getPixel(1,0)==green)
assert(request("apply",id).applied==3)
assert(sprite.undoHistory.undoSteps==steps+1 and #set==4 and map.tileset==other.tileset)
verify(sprite,view)
verify(sprite,nextView)
app.undo()
assert(#set==3 and set:tile(1).image:getPixel(0,0)==red and cel.image:isEqual(image))
app.redo()
verify(sprite,view)
app.undo()
other.isEditable=false
assert(not run(edit).ok)
other.isEditable=true
result,id = run(edit)
assert(result.ok,result.error)
second.image:drawPixel(0,0,2)
assert(not request("apply",id).ok and #set==3)
sprite:close()


-- Build a new grouped map and two keyframes from an indexed sprite.
-- The tileset grid is independent of the editor grid and preserves its
-- nonzero transparent index. All created items share one Undo step.
sprite = Sprite(7,5,ColorMode.INDEXED)
sprite.transparentColor=3
sprite.palettes[1]:setColor(1,Color(255,0,0))
sprite.palettes[1]:setColor(2,Color(0,0,255))
sprite.gridBounds=Rectangle(1,1,6,6)
app.image:clear(3)
steps = sprite.undoHistory.undoSteps
local create = [[
  local group = stage.newGroup("World")
  local layer = stage.newTilemap("Ground",2,3,group)
  local a = stage.newTile(layer,function(d) d:pixel(0,0,1) end)
  local b = stage.newTile(layer,function(d) d:rect(0,0,2,3,2,true) end)
  assert(a==1 and b==2)
  local filled = stage.newTileCel(layer,1,function(m)
    assert(m.width==4 and m.height==2)
    m:fill(0,0,m.width,m.height,a)
    m:set(1,1,b)
  end)
  stage.newTileCel(layer,stage.newFrame(),function(m) m:fill(0,0,2,2,b) end)
  return filled.." cells"
]]
result,id,view = run(create,nil,1)
assert(result.ok,result.error)
assert(result.summary=="8 cells" and result.changes==7)
assert(view.preview:getPixel(0,0)==red and view.preview:getPixel(2,3)==blue)
assert(view.preview:getPixel(1,1)==0 and view.preview:getPixel(6,3)==red)
assert(#sprite.layers==1 and #sprite.frames==1 and #sprite.tilesets==0)
assert(sprite.undoHistory.undoSteps==steps and #app.sprites==1)
review,_,nextView = request("render",id,2)
assert(review.ok and nextView.preview:getPixel(0,0)==blue)
local applied = request("apply",id)
assert(applied.ok,applied.error)
assert(applied.applied==7 and sprite.undoHistory.undoSteps==steps+1)
map=sprite.layers[2].layers[1]
assert(map.isTilemap and map.name=="Ground" and #map.tileset==3)
assert(sprite.gridBounds==Rectangle(1,1,6,6))
assert(map.tileset.grid.tileSize==Size(2,3) and map.tileset:tile(1).image:getPixel(1,1)==3)
verify(sprite,view)
verify(sprite,nextView)
app.undo()
assert(#sprite.layers==1 and #sprite.frames==1 and #sprite.tilesets==0)
app.redo()
verify(sprite,view)
verify(sprite,nextView)
sprite:close()


-- A partially off-canvas map retains hidden cells. Grid cell (0,0)
-- straddles the upper left pixel when the cel has an odd offset.
sprite = Sprite(5,5)
app.command.NewLayer{tilemap=true,gridBounds=Rectangle(0,0,2,2)}
map,set = app.layer,app.layer.tileset
sprite:newTile(set).image=Image(2,2)
image = Image(4,3,ColorMode.TILEMAP)
image:drawPixel(0,0,1)
image:drawPixel(1,0,1)
image:drawPixel(2,1,1)
cel = sprite:newCel(map,1,image,Point(-3,-1))
result,id = run([[
  return tostring(stage.tiles(app.cel,function(m)
    assert(m.origin==Point(-1,-1) and m.width==3 and m.height==3)
    assert(m:count(1)==2)
    m:replace(1,0)
    m:set(2,2,1,app.pixelColor.TILE_DFLIP|app.pixelColor.TILE_YFLIP)
  end))
]])
assert(result.ok and result.summary=="3",result.error)
assert(request("apply",id).applied==1)
assert(cel.position==Point(-3,-1) and cel.image:getPixel(0,0)==1)
assert(cel.image:getPixel(1,0)==0 and cel.image:getPixel(2,1)==0)
assert(cel.image:getPixel(3,2)==pc.tile(1,pc.TILE_DFLIP|pc.TILE_YFLIP))
app.undo()

-- Reject malformed indices, flags, regions and content before Apply.
steps = sprite.undoHistory.undoSteps
for _,body in ipairs{
  "m:set(-1,0,1)", "m:set(3,0,1)", "m:set(0,1.5,0)", "m:set(0,0,2)",
  "m:set(0,0,1,1)", "m:set(0,0,1,-1)", "m:replace(0,-1)", "m:fill(0,0,0,1,1)",
  "m:copy(0,0,3,1,1,0)", "m:copy(0,2,1,2,0,0)"
} do
  assert(not run("stage.tiles(app.cel,function(m) "..body.." end)").ok,body)
end
for _,program in ipairs{
  "stage.newTilemap('bad',0,1)", "stage.newTilemap('bad',1.5,1)",
  "stage.newTile(app.layer,Image(3,2))", "stage.newTile(app.layer,Image(2,2,ColorMode.INDEXED))",
  "stage.tile(app.layer,0,Image(2,2))", "stage.tile(app.layer,2,Image(2,2))",
  "stage.newTileCel(app.layer,1,function(m) m:set(0,0,1) end)",
  "stage.tiles(sprite.layers[1]:cel(1),function(m) end)",
  "stage.draw(app.cel,function(d) end)", "stage.image(app.cel,app.image:clone())",
  "stage.newTile(sprite.layers[1],Image(2,2))", "stage.newTileCel(app.layer,2,function() end)",
  "stage.newFrame(1) stage.tiles(app.cel,function(m) m:replace(1,0) end)"
} do
  assert(not run(program).ok,program)
end
assert(cel.image:isEqual(image) and sprite.undoHistory.undoSteps==steps and #app.sprites==1)
local erase = "stage.tiles(app.cel,function(m) m:replace(1,0) end)"
assert(not run(erase.." "..erase).ok)
result,id = run(erase)
assert(result.ok,result.error)
map.isEditable=false
assert(not request("apply",id).ok and not run(erase).ok)
map.isEditable=true
map.isContinuous=true
sprite:newFrame()
app.frame=1
assert(map:cel(2).image.id==cel.image.id)
assert(not run(erase).ok)
sprite:close()

-- The example creates a complete map from a single program. Existing
-- tiles can then be replaced across the scene in one more request.
sprite = Sprite(256,160)
local file = assert(io.open("../docs/examples/creek.lua","rb"))
local program = file:read("a")
file:close()
result,id,view = run(program,nil,1)
assert(result.ok,result.error)
assert(result.summary=="160 cells, 9 tiles" and result.changes==11)
assert(#sprite.layers==1 and #sprite.tilesets==0)
assert(request("apply",id).applied==11)
verify(sprite,view)
map = sprite.layers[2]
assert(map.name=="Creek" and #map.tileset==10 and #map.cels==1)
assert(map:cel(1).image:getPixel(9,2)==pc.tile(8,pc.TILE_XFLIP))
app.layer=map
result,id,view = run([[
  return stage.tiles(app.cel,function(m) m:replace(args.old,args.new) end).." cells"
]],{old=9,new=7},1)
assert(result.ok and result.summary=="4 cells",result.error)
assert(request("apply",id).applied==1)
verify(sprite,view)
app.undo()
app.undo()
assert(#sprite.layers==1 and #sprite.tilesets==0)
sprite:close()
