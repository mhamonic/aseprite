-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()

local function run(program, view)
  return handle(json.encode{op="run", program=program, render=view~=nil, view=view})
end
local function apply(id)
  return handle(json.encode{op="apply",preview_id=id})
end

-- Set a selection and paint through it in one call. The original stays
-- live until Apply, and modifying the submitted mask cannot alter the plan.
local sprite = Sprite(8,6)
sprite.selection:select(5,1,3,3)
local steps = sprite.undoHistory.undoSteps
local program = [[
  local mask = Selection(-1,1,4,3)
  mask:subtract(1,2,1,1)
  local n = stage.selection(mask)
  mask:deselect()
  assert(sprite.selection.origin == Point(5,1))
  stage.draw(app.cel,function(d) d:rect(0,0,8,6,0xffffffff,true) end)
  return n.." selected"
]]
local result,id,view = run(program,"image")
assert(result.ok,result.error)
assert(result.changes==2 and result.summary=="8 selected" and result.pixels_changed==8)
assert(view.preview:getPixel(0,1)==0xffffffff and view.preview:getPixel(1,2)==0)
assert(sprite.selection.origin==Point(5,1) and app.image:isEmpty())
assert(sprite.undoHistory.undoSteps==steps)
assert(apply(id).applied==2 and sprite.undoHistory.undoSteps==steps+1)
assert(sprite.selection.bounds==Rectangle(0,1,3,3) and not sprite.selection:contains(1,2))
assert(app.image:isEqual(view.preview))
app.undo()
assert(app.image:isEmpty() and sprite.selection.bounds==Rectangle(5,1,3,3))
app.redo()
assert(app.image:isEqual(view.preview) and not sprite.selection:contains(1,2))
app.undo()

-- An unchanged selection doesn't add to Undo. Reject an empty result
-- so a missed target can never turn a masked edit into a canvas fill.
result,id = run("local m=stage.mask() stage.selection(m)")
assert(result.ok,result.error)
assert(result.changes==0 and apply(id).applied==0 and sprite.undoHistory.undoSteps==steps)
for _,bad in ipairs{
  "stage.selection(Selection())",
  "stage.selection(Selection(12,12,1,1))",
  "stage.selection({})",
  "stage.selection(Selection(1,1,2,2)) stage.deselect()",
  "stage.deselect() stage.deselect()"
} do
  assert(not run(bad).ok,bad)
end
assert(sprite.undoHistory.undoSteps==steps)
result,id = run("stage.selection(Selection(0,1,3,3))")
assert(result.changes==1)
sprite.selection.origin=Point(4,1)
assert(not handle(json.encode{op="render",preview_id=id}).ok and not apply(id).ok)
assert(sprite.selection.origin==Point(4,1))
result,id = run(program)
sprite.selection:subtract(5,2,1,1)
assert(not apply(id).ok and app.image:isEmpty())
result,id = run([[
  stage.deselect()
  assert(stage.mask().isEmpty)
  stage.draw(app.cel,function(d) d:pixel(0,0,0xffffffff) end)
]])
assert(result.ok,result.error)
assert(apply(id).applied==2 and sprite.selection.bounds.isEmpty and app.image:getPixel(0,0)==0xffffffff)
result,id = run("stage.deselect()")
assert(result.changes==0 and apply(id).applied==0)
app.undo()
assert(sprite.selection.bounds==Rectangle(4,1,3,3) and not sprite.selection:contains(5,2))
assert(app.image:isEmpty())
sprite:close()

-- Square expansion/erosion preserves pixel corners. Canvas edges clip
-- expansion and act as unselected neighbors during contraction.
sprite = Sprite(14,11)
result,id = run([[
  local dot = Selection(4,4,1,1)
  local square = stage.expand(dot,3)
  assert(square.bounds==Rectangle(1,1,7,7) and square:contains(1,1))
  assert(dot.bounds==Rectangle(4,4,1,1))
  local core = stage.contract(square,2)
  assert(core.bounds==Rectangle(3,3,3,3))
  assert(stage.contract(dot,1).isEmpty and stage.expand(Selection(),3).isEmpty)
  local ring = stage.invert(core)
  ring:intersect(square)
  return stage.selection(ring).." pixels"
]])
assert(result.ok,result.error)
assert(result.summary=="40 pixels" and apply(id).applied==1)
assert(sprite.selection:contains(1,1) and not sprite.selection:contains(4,4))
app.undo()
result,id = run([[
  local corner = Selection(0,0,1,1)
  assert(stage.expand(corner,1).bounds == Rectangle(0,0,2,2))
  local full = stage.invert(Selection())
  assert(full.bounds == sprite.bounds and stage.invert(full).isEmpty)
  full:subtract(6,5,1,1)
  local shrunk = stage.contract(full,2)
  assert(shrunk.bounds==Rectangle(2,2,10,7) and not shrunk:contains(4,3))
  return stage.selection(shrunk).." pixels"
]])
assert(result.ok,result.error)
assert(result.summary=="45 pixels" and apply(id).applied==1)
assert(not sprite.selection:contains(8,7) and sprite.selection:contains(9,7))
for _,bad in ipairs{
  "stage.contract(stage.mask(),-1)",
  "stage.expand(stage.mask(),1.5)",
  "stage.expand(nil,1)",
  "stage.invert({})"
} do assert(not run(bad).ok,bad) end
sprite:close()

-- Pick opaque or translucent content from a cropped source cel on a
-- locked layer, ignoring the old selection. Paint on a separate layer.
sprite = Sprite(6,4)
local layer = app.layer
local source = app.cel
source.image = Image(8,2)
source.position = Point(-1,1)
local rgb = app.pixelColor.rgba
local red, dim = rgb(225,12,38), rgb(225,12,38,50)
for x,px in ipairs{red,red,dim,0,red,red,red,red} do source.image:drawPixel(x-1,0,px) end
source.image:drawPixel(2,1,rgb(30,50,90,0))
layer.isEditable = false
sprite.selection:select(0,0,1,1)
local paint = sprite:newLayer()
local dst = sprite:newCel(paint,1)
dst.image:clear(red)
program = [[
  local ref = sprite.layers[1]:cel(1)
  local opaque = stage.mask(ref)
  assert(opaque.bounds==Rectangle(0,1,6,1) and opaque:contains(1,1))
  local mask = stage.mask(ref,app.pixelColor.rgba(225,12,38))
  assert(not mask:contains(1,1) and not mask:contains(2,1))
  assert(stage.selection(mask)==4)
  local _,best,n = stage.histogram(sprite.layers[2]:cel(1))
  assert(n==4)
  return stage.replace(sprite.layers[2]:cel(1),best,0).." erased"
]]
result,id,view = run(program,"image")
assert(result.ok,result.error)
assert(result.summary=="4 erased" and result.changes==2)
source.image:drawPixel(2,0,red)
assert(not apply(id).ok and dst.image:getPixel(0,1)==red)
assert(sprite.selection.bounds==Rectangle(0,0,1,1))
source.image:drawPixel(2,0,dim)
result,id = run(program)
source.position = Point(0,1)
assert(not apply(id).ok)
source.position = Point(-1,1)
result,id = run(program)
assert(apply(id).applied==2 and dst.image:getPixel(0,1)==0 and dst.image:getPixel(1,1)==red)
assert(sprite.selection.bounds==Rectangle(0,1,6,1))
app.undo()
assert(sprite.selection.bounds==Rectangle(0,0,1,1) and dst.image:getPixel(0,1)==red)
sprite:close()

-- Indexed content uses the frame palette and transparent index. An
-- exact search can also isolate a transparent color or the mask index.
sprite = Sprite(5,1,ColorMode.INDEXED)
sprite.transparentColor = 3
local palette = sprite.palettes[1]
palette:setColor(0,Color(230,20,120,90))
palette:setColor(1,Color(150,10,10,0))
for i,v in ipairs{3,0,0,1,3} do app.image:drawPixel(i-1,0,v) end
program = [[
  assert(stage.mask(app.cel,3):contains(0,0) and stage.mask(app.cel,1):contains(3,0))
  assert(stage.mask(app.cel,99).isEmpty)
  return stage.selection(stage.mask(app.cel)).." selected"
]]
result,id = run(program)
assert(result.ok,result.error)
assert(result.summary=="2 selected")
palette:setColor(1,Color(150,10,10,255))
assert(not apply(id).ok and sprite.selection.bounds.isEmpty)
result,id = run(program)
assert(result.summary=="3 selected" and apply(id).applied==1)
assert(sprite.selection.bounds==Rectangle(1,0,3,1))
assert(not run("stage.mask(nil)").ok and not run("stage.mask(app.cel,256)").ok)
sprite:close()

-- A temporary mask clips a local edit but keeps the user's selection.
sprite = Sprite(5,3,ColorMode.GRAY)
local gray = app.pixelColor.graya
app.image:drawPixel(0,0,gray(30,0))
app.image:drawPixel(2,1,gray(80,128))
sprite.selection:select(4,2,1,1)
result,id,view = run([[
  local m = stage.mask(app.cel)
  assert(m.bounds==Rectangle(2,1,1,1))
  local n = stage.withMask(stage.expand(m,1),function()
    assert(stage.mask().bounds==Rectangle(1,0,3,3))
    return stage.replace(app.cel,0,app.pixelColor.graya(100,255))
  end)
  assert(stage.mask().bounds==Rectangle(4,2,1,1))
  return n.." filled"
]],"image")
assert(result.ok,result.error)
assert(result.changes==1 and result.summary=="8 filled" and result.pixels_changed==8)
assert(apply(id).applied==1 and sprite.selection.bounds==Rectangle(4,2,1,1))
assert(app.image:getPixel(2,1)==gray(80,128) and app.image:getPixel(1,1)==gray(100,255))
app.undo()
assert(not run("stage.withMask(Selection(),function() end)").ok)
sprite:close()

-- A selection-only edit can be compared even when the composite is
-- unchanged. The counters stay at canvas resolution for small exports.
local folder = app.fs.joinPath(app.fs.userConfigPath,"mask-"..tostring(Uuid()))
assert(app.fs.makeDirectory(folder))
local close
handle,close = newSession(folder)
sprite = Sprite(10,8)
sprite.selection:select(1,1,3,3)
result,id,view = run([[
  local m = Selection(2,1,3,3)
  m:subtract(3,2,1,1)
  m:add(9,7,1,1)
  stage.selection(m)
]],"mask")
assert(result.ok,result.error)
assert(result.live_selected_pixels==9 and result.selected_pixels==9)
assert(result.selection_pixels_changed==8 and result.selection_bounds.x==2)
assert(result.selection_bounds.width==8 and result.selection_bounds.height==7)
assert(result.preview_image and not result.pixels_changed)
local image = Image{fromFile=result.preview_image}
assert(image.width==21 and image.height==8)
local off = image:getPixel(0,0)
assert(image:getPixel(1,1)~=off and image:getPixel(12,1)==off)
assert(image:getPixel(14,2)==off and image:getPixel(20,7)~=off)
local stats = handle(json.encode{op="render",view="stats",preview_id=id})
assert(stats.ok and stats.pixels_changed==0 and stats.selection_pixels_changed==8)
assert(stats.selected_pixels==9 and not stats.preview_image)
local small = handle(json.encode{op="render",view="mask",preview_id=id,max_size=7})
assert(small.ok and small.width==7 and small.selected_pixels==9)
local thumb = Image{fromFile=small.preview_image}
assert(thumb:getPixel(6,thumb.height-1)~=off)
assert(not handle(json.encode{op="render",view="mask",preview_id=id,max_size=2}).ok)
assert(not handle(json.encode{op="render",view="mask",region="changes",preview_id=id}).ok)
local live = handle(json.encode{op="render",view="mask"})
assert(live.ok and live.image and live.selected_pixels==9 and not live.selection_pixels_changed)
assert(apply(id).applied==1 and sprite.selection:contains(9,7))
result,id = run("stage.deselect()","mask")
assert(result.selected_pixels==0 and result.selection_pixels_changed==9 and not result.selection_bounds)
assert(handle(json.encode{op="discard",preview_id=id}).ok and sprite.selection:contains(9,7))
close()
assert(app.fs.removeDirectory(folder))
sprite:close()

-- The native square brush is the reference for larger radii. Cover
-- irregular masks, separated areas and a hole away from the edges.
handle = newSession()
sprite = Sprite(41,35)
for _,op in ipairs{"expand","contract"} do
  for _,r in ipairs{1,4,6} do
    local start = Selection(4,2,32,30)
    start:subtract(14,11,3,5)
    start:subtract(4,2,5,13)
    start:add(39,1,1,1)
    sprite.selection = start
    result,id = run("stage.selection(stage."..op.."(stage.mask(),"..r.."))")
    assert(result.ok,result.error)
    assert(apply(id).applied==1)
    local actual = Selection()
    actual:select(sprite.selection)
    app.undo()
    assert(app.command.ModifySelection{modifier=op,quantity=r,brush="square",ui=false})
    assert(sprite.selection.bounds==actual.bounds and sprite.selection==actual,op.." "..r)
  end
end
sprite:close()

-- The editor can reselect its previous mask after inspecting a deselected
-- document. Reading an invisible native mask directly can erase it.
sprite = Sprite(8,6)
sprite.selection:select(1,2,3,4)
sprite.selection:deselect()
result,id = run("assert(stage.mask().isEmpty)","mask")
assert(result.ok and result.selected_pixels==0)
assert(handle(json.encode{op="discard",preview_id=id}).ok)
assert(app.command.ReselectMask())
assert(sprite.selection.bounds==Rectangle(1,2,3,4))
sprite:close()

-- Restore the previous working mask after nested callbacks and errors.
-- Draw on a new layer without changing the live cel used for the mask.
sprite = Sprite(8,8)
app.image:drawPixel(3,4,0xffffffff)
result,id,view = run([[
  stage.selection(Selection(0,1,2,2))
  stage.withMask(stage.mask(app.cel),function()
    local ok = pcall(stage.withMask,Selection(5,5,1,1),function() error("stop") end)
    assert(not ok and stage.mask().bounds==Rectangle(3,4,1,1))
    assert(not pcall(stage.deselect))
    local layer = stage.newLayer("paint")
    stage.newCel(layer,1,function(d) d:rect(0,0,8,8,0xff00ffff,true) end)
  end)
  assert(stage.mask().bounds==Rectangle(0,1,2,2))
]],"image")
assert(result.ok,result.error)
assert(result.changes==3 and result.pixels_changed==1)
assert(apply(id).applied==3)
assert(sprite.selection.bounds==Rectangle(0,1,2,2))
assert(sprite.layers[2]:cel(1).image:getPixel(3,4)==0xff00ffff)
app.undo()
assert(#sprite.layers==1 and sprite.selection.bounds.isEmpty and app.image:getPixel(3,4)==0xffffffff)
sprite:close()
