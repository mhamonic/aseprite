-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local handle = dofile(dir .. "session.lua")()
package.path = oldPath

local function run(program, args, frame)
  return handle(json.encode{op="run",program=program,args=args,render=true,frame=frame})
end
local function apply(id)
  return handle(json.encode{op="apply",preview_id=id})
end
local function verify(sprite, view)
  local image = Image(sprite.width,sprite.height)
  image:drawSprite(sprite,view.frame)
  assert(view.preview:isEqual(image))
end

-- Move through an irregular mask. Source and destination overlap,
-- and transparent source pixels must not erase destination artwork.
local sprite = Sprite(8,4)
local rgb = app.pixelColor.rgba
local a,b,c,d = rgb(240,0,0),rgb(0,160,0,128),rgb(0,0,200),rgb(90,45,60)
for i,v in ipairs{a,b,c,0,d} do app.image:drawPixel(i,1,v) end
sprite.selection:select(1,1,4,1)
sprite.selection:subtract(3,1,1,1)
local before, steps = app.image.bytes,sprite.undoHistory.undoSteps
local program = "return stage.transform(app.cel,args)..' placed'"
local result,id,view = run(program,{dx=1})
assert(result.ok,result.error)
assert(result.changes==1 and result.summary=="2 placed")
assert(app.image.bytes==before and sprite.undoHistory.undoSteps==steps)
assert(apply(id).applied==1 and sprite.undoHistory.undoSteps==steps+1)
for i,v in ipairs{0,a,b,0,d} do assert(app.image:getPixel(i,1)==v) end
assert(sprite.selection.bounds==Rectangle(1,1,4,1) and not sprite.selection:contains(3,1))
verify(sprite,view)
app.undo()
assert(app.image.bytes==before)
app.redo()
verify(sprite,view)
app.undo()

-- A copy reads original values, preserves the source, and can select
-- just the pixels placed (without the selection's transparent gap).
result,id,view = run(program,{dy=1,copy=true,select=true})
assert(result.ok,result.error)
assert(result.changes==2 and result.summary=="2 placed")
assert(apply(id).applied==2 and sprite.undoHistory.undoSteps==steps+1)
assert(app.image:getPixel(1,1)==a and app.image:getPixel(2,1)==b)
assert(app.image:getPixel(1,2)==a and app.image:getPixel(2,2)==b)
assert(app.image:getPixel(3,2)==0 and sprite.selection.bounds==Rectangle(1,2,2,1))
verify(sprite,view)
app.undo()
assert(sprite.selection.bounds==Rectangle(1,1,4,1) and not sprite.selection:contains(3,1))
assert(app.image.bytes==before)
result,id = run(program,{dx=1,copy=true})
assert(apply(id).applied==1)
assert(app.image:getPixel(1,1)==a and app.image:getPixel(2,1)==a and app.image:getPixel(3,1)==b)
app.undo()
assert(not run(program,{dx=-2}).ok)
assert(not run(program,{dx=8,clip=true}).ok)
result,id = run(program,{dx=-2,clip=true})
assert(result.ok,result.error)
assert(result.summary=="1 placed" and apply(id).applied==1)
assert(app.image:getPixel(0,1)==b and app.image:getPixel(1,1)==0 and app.image:getPixel(2,1)==0)
app.undo()
assert(app.image.bytes==before)
sprite:close()

-- Flip in source space, then rotate clockwise around the center of the
-- working rectangle. Anchor its output at the original top left by default.
sprite = Sprite(10,9,ColorMode.INDEXED)
sprite.transparentColor = 7
local cel = app.cel
cel.image = Image(3,2,ColorMode.INDEXED)
cel.position = Point(2,3)
for i,v in ipairs{1,2,3,4,7,6} do cel.image:drawPixel((i-1)%3,(i-1)//3,v) end
before = cel.image.bytes
local function check(options, expected)
  local result,id,view = run(program,options)
  assert(result.ok,result.error)
  assert(apply(id).applied==1)
  local pos = cel.position
  for y=0,8 do
    for x=0,9 do
      local row = expected[y-3+1] or {}
      local want = row[x-2+1] or 7
      local got = cel.bounds:contains(Point(x,y)) and cel.image:getPixel(x-pos.x,y-pos.y) or 7
      assert(got==want, x..","..y.." expected "..want.." got "..got)
    end
  end
  verify(sprite,view)
  app.undo()
  assert(cel.position==Point(2,3) and cel.image.bytes==before)
end
check({flip="x"},{{3,2,1},{6,7,4}})
check({flip="y"},{{4,7,6},{1,2,3}})
check({rotate=90},{{4,1},{7,2},{6,3}})
check({rotate=-90},{{3,6},{2,7},{1,4}})
check({rotate=180},{{6,7,4},{3,2,1}})
check({flip="x",rotate=90},{{6,3},{7,2},{4,1}})
check({scale=2},{{1,1,2,2,3,3},{1,1,2,2,3,3},{4,4,7,7,6,6},{4,4,7,7,6,6}})
check({width=2,height=1},{{4,6}})
check({scale=0.5},{{4,6}})
check({width=3,height=4,rotate=90},{{4,4,1,1},{7,7,2,2},{6,6,3,3}})
check({scale=2,anchor="center",dx=2,dy=1},
      {{1,1,2,2,3,3},{1,1,2,2,3,3},{4,4,7,7,6,6},{4,4,7,7,6,6}})
sprite:close()

-- A clockwise 45-degree turn sends a horizontal line to a diagonal.
-- Palette indices and the holes between selected dots stay exact.
sprite = Sprite(7,7,ColorMode.INDEXED)
for x=1,3 do app.image:drawPixel(x+1,3,x) end
result,id,view = run(program,{rotate=45,anchor="center",select=true})
assert(result.ok,result.error)
assert(result.summary=="3 placed" and apply(id).applied==2)
for y=0,6 do
  for x=0,6 do
    local on = x==y and x>=2 and x<=4
    assert(app.image:getPixel(x,y)==(on and x-1 or 0))
    assert(sprite.selection:contains(x,y)==on)
  end
end
verify(sprite,view)
app.undo()
assert(sprite.selection.isEmpty and app.image:getPixel(2,3)==1)
sprite:close()

-- The selected rectangle defines the pivot even when it contains empty
-- space. A temporary mask can place a copy outside the old cel bounds.
sprite = Sprite(9,6,ColorMode.GRAY)
cel = app.cel
cel.image = Image(4,2,ColorMode.GRAY)
cel.position = Point(-1,1)
local gray = app.pixelColor.graya
local bright,dim = gray(230,190),gray(60,255)
cel.image:drawPixel(0,0,dim)
cel.image:drawPixel(1,0,bright)
cel.image:drawPixel(2,0,dim)
cel.image:drawPixel(3,0,gray(123,0))
before = cel.image.bytes
sprite.selection:select(7,5,1,1)
result,id,view = run([[
  local options = {flip="x",dx=1,dy=2,copy=true}
  local n = stage.withMask(Selection(0,1,5,2),function()
    return stage.transform(app.cel,options)
  end)
  options.dx = 99
  return n.." placed"
]])
assert(result.ok,result.error)
assert(result.summary=="2 placed" and apply(id).applied==1)
assert(cel.position==Point(-1,1) and cel.image:getPixel(0,0)==dim)
assert(cel.image:getPixel(1,0)==bright and cel.image:getPixel(3,0)==gray(123,0))
assert(cel.image:getPixel(6,2)==bright and cel.image:getPixel(5,2)==dim)
assert(sprite.selection.bounds==Rectangle(7,5,1,1))
verify(sprite,view)
app.undo()
assert(cel.image.bytes==before)
sprite.selection:deselect()
steps = sprite.undoHistory.undoSteps
result,id = run(program,{rotate=360})
assert(result.ok and result.changes==0 and apply(id).applied==0)
assert(sprite.undoHistory.undoSteps==steps)
for _,bad in ipairs{
  "{dx=1.5}", "{dy='2'}", "{flip='horizontal'}", "{rotate=false}",
  "{scale=0}", "{scale=-1}", "{scale=math.huge}", "{scale=2,width=2}",
  "{height=1.5}", "{width=0}", "{copy=1}", "{clip='no'}", "{select=0}",
  "{anchor='bottom'}", "{rotte=90}", "{rotate=0/0}", "{width=1e30}",
  "nil", "123"
} do
  assert(not run("stage.transform(app.cel,"..bad..")").ok,bad)
end
assert(sprite.undoHistory.undoSteps==steps and cel.image.bytes==before)
sprite:close()

-- Batch operations stay inside the host and use a single Undo entry.
-- A changed frame, lock, selection or new link invalidates the whole batch.
sprite = Sprite(16,8)
local layer = app.layer
app.image:drawPixel(2,1,a)
sprite:newFrame()
sprite:newFrame()
layer:cel(3).image:clear(0)
local batch = [[
  local n=0
  for _,cel in ipairs(sprite.cels) do
    n=n+stage.transform(cel,{dx=cel.frameNumber,dy=2})
  end
  return n.." placed"
]]
result,id,view = run(batch,nil,2)
assert(result.ok,result.error)
assert(result.changes==2 and result.summary=="2 placed" and view.preview:getPixel(4,3)==a)
layer:cel(2).image:drawPixel(5,5,d)
assert(not handle(json.encode{op="render",preview_id=id}).ok)
assert(not apply(id).ok and layer:cel(1).image:getPixel(2,1)==a)
layer:cel(2).image:drawPixel(5,5,0)
result,id = run(batch)
layer.isEditable = false
assert(not apply(id).ok and not run(batch).ok)
layer.isEditable = true
result,id = run(batch)
sprite.selection:select(0,0,5,5)
assert(not apply(id).ok)
sprite.selection:deselect()
steps = sprite.undoHistory.undoSteps
result,id,view = run(batch,nil,2)
assert(apply(id).applied==2 and sprite.undoHistory.undoSteps==steps+1)
verify(sprite,view)
assert(layer:cel(1).image:getPixel(3,3)==a and layer:cel(3).image:isEmpty())
app.undo()
assert(layer:cel(1).image:getPixel(2,1)==a and layer:cel(2).image:getPixel(2,1)==a)
result,id,view = run([[
  local cel = sprite.layers[1]:cel(1)
  stage.transform(cel,{dx=1})
  stage.transform(cel,{dy=1})
]],nil,1)
assert(result.ok and result.changes==1 and view.preview:getPixel(3,2)==a)
assert(handle(json.encode{op="discard",preview_id=id}).ok)
layer.isContinuous = true
result,id = run(batch)
sprite:newFrame(2)
assert(not apply(id).ok and not run(batch).ok)
sprite:close()

-- An identity transform must not enlarge a cropped cel to the selection.
sprite = Sprite(16,16)
cel = app.cel
cel.image = Image(3,3)
cel.position = Point(5,6)
cel.image:drawPixel(1,1,a)
sprite.selection:selectAll()
result,id = run(program,{dx=0})
assert(result.ok and result.changes==0 and apply(id).applied==0)
assert(cel.bounds==Rectangle(5,6,3,3))
sprite:close()

-- An isolated pixel stays on its center through an arbitrary turn.
-- Index zero is valid artwork when a different index is transparent.
sprite = Sprite(10,10,ColorMode.INDEXED)
sprite.transparentColor=7
sprite.palettes[1]:setColor(0,Color(180,220,130))
cel=app.cel
cel.image=Image(1,1,ColorMode.INDEXED)
cel.position=Point(5,5)
cel.image:drawPixel(0,0,0)
result,id,view=run(program,{rotate=30,anchor="center",dx=-3,dy=-4,select=true})
assert(result.ok,result.error)
assert(result.summary=="1 placed" and apply(id).applied==2)
assert(cel.position==Point(2,1) and cel.image:getPixel(0,0)==0 and cel.image:getPixel(3,4)==7)
assert(sprite.selection.bounds==Rectangle(2,1,1,1))
verify(sprite,view)
app.undo()
assert(cel.position==Point(5,5) and cel.image:getPixel(0,0)==0)
sprite:close()
