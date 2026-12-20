-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()

local function run(program, frame)
  return handle(json.encode{op="run", program=program, render=frame~=nil, frame=frame})
end

local function preview(program, changes, frame)
  local result, id, view = run(program, frame)
  assert(result.ok, result.error)
  assert(result.changes == changes and id == result.preview_id)
  return id, view
end

local function review(id, frame)
  return handle(json.encode{op="render", preview_id=id, frame=frame})
end

local function apply(id)
  return handle(json.encode{op="apply", preview_id=id})
end

local function verifyFrame(sprite, view)
  local image = Image(sprite.width, sprite.height)
  image:drawSprite(sprite, view.frame)
  assert(view.preview:isEqual(image))
end

-- Compose native edits and new handles in one request. Repeated renders
-- must keep the same targets, even when layers have identical names.
local sprite = Sprite(8, 8)
local layer = app.layer
local name = layer.name
local steps = sprite.undoHistory.undoSteps
local id, view = preview([[
  local group = stage.newGroup("Paint")
  local ink = stage.newLayer("Ink", group)
  local frame = stage.newFrame()
  local saved
  stage.newCel(ink, frame, function(d)
    saved = d
    d:rect(2,2,3,3,0xffffffff,true)
  end)
  saved:fill(0,0,0xffffffff)
  stage.moveLayer(app.layer, group, 2)
  stage.layer(app.layer, {name="Ink"})
  stage.draw(app.cel, function(d) d:pixel(1,1,0xffffffff) end)
  assert(#sprite.layers == 1 and #sprite.frames == 1 and app.image:isEmpty())
]], 7, 2)
assert(view.frame_count == 2 and view.live_frame_count == 1 and view.preview_frame_count == 2)
assert(view.live:isEmpty() and view.pixels_changed == 9)
local result, _, first = review(id, 1)
assert(result.ok and result.pixels_changed == 1 and result.preview_frame_count == 2)
assert(not review(id, 3).ok)
assert(#app.sprites == 1 and app.layer == layer and layer.name == name)
assert(sprite.undoHistory.undoSteps == steps and app.image:isEmpty() and #sprite.frames == 1)
assert(apply(id).applied == 7 and sprite.undoHistory.undoSteps == steps+1)
local group = sprite.layers[1]
assert(group.isGroup and group.name == "Paint" and #group.layers == 2)
assert(group.layers[2] == layer and group.layers[1].name == layer.name)
verifyFrame(sprite, first)
verifyFrame(sprite, view)
app.undo()
assert(#sprite.layers == 1 and sprite.layers[1] == layer and layer.name == name)
assert(#sprite.frames == 1 and layer:cel(1).image:isEmpty() and sprite.undoHistory.undoSteps == steps)
app.redo()
verifyFrame(sprite, view)

-- Moving an existing layer out of a group protects it from group deletion.
-- A deleted last frame still has a live side to review.
id, view = preview([[
  local group = sprite.layers[1]
  stage.moveLayer(group.layers[2], sprite, 1)
  stage.deleteLayer(group)
  stage.deleteFrame(2)
]], 3, 2)
assert(view.frame_count == 2 and view.live_frame_count == 2 and view.preview_frame_count == 1)
assert(view.preview:isEmpty() and view.pixels_changed == 9)
assert(apply(id).applied == 3 and #sprite.layers == 1 and sprite.layers[1] == layer)
assert(#sprite.frames == 1 and layer:cel(1).image:getPixel(1,1) == 0xffffffff)
app.undo()
assert(#sprite.frames == 2 and #sprite.layers[1].layers == 2)
verifyFrame(sprite, {frame=2, preview=view.live})
sprite:close()

-- Stacking determines the visible color. A visibility change outside
-- Undo history must invalidate the pending reorder.
sprite = Sprite(2,2)
layer = app.layer
local top = sprite:newLayer()
local red = app.pixelColor.rgba(255,0,0)
local blue = app.pixelColor.rgba(0,0,255)
layer:cel(1).image:drawPixel(0,0,red)
sprite:newCel(top,1).image:drawPixel(0,0,blue)
local reorder = "stage.moveLayer(sprite.layers[1],sprite,2)"
id = preview(reorder, 1)
top.isVisible = false
assert(not apply(id).ok and top.stackIndex == 2)
top.isVisible = true
id, view = preview(reorder, 1, 1)
assert(view.live:getPixel(0,0) == blue and view.preview:getPixel(0,0) == red)
assert(apply(id).applied == 1 and layer.stackIndex == 2)
verifyFrame(sprite, view)
app.undo()
assert(layer.stackIndex == 1)
sprite:close()

-- Rotate both ways. Artwork and frame durations travel together. Tags
-- keep their original timeline positions and all moves share one Undo.
sprite = Sprite(4, 4)
layer = app.layer
for i=1,4 do
  if i > 1 then sprite:newFrame() end
  layer:cel(i).image:drawPixel(0,0,app.pixelColor.rgba(i,0,0))
  sprite.frames[i].duration = i/10
end
local tag = sprite:newTag(2,3)
local function sequence(order)
  assert(#sprite.frames == #order)
  for i,value in ipairs(order) do
    assert(layer:cel(i).image:getPixel(0,0) == app.pixelColor.rgba(value,0,0))
    assert(sprite.frames[i].duration == value/10)
  end
  assert(tag.fromFrame.frameNumber == 2 and tag.toFrame.frameNumber == 3)
end
steps = sprite.undoHistory.undoSteps
app.range.frames = {2,3}
id = preview("stage.moveFrame(1,4) stage.moveFrame(4,2)", 2)
result, _, view = review(id, 1)
assert(result.ok and view.pixels_changed == 1)
sequence{1,2,3,4}
assert(app.range.type == RangeType.FRAMES and app.range.frames[1].frameNumber == 2)
assert(apply(id).applied == 2 and sprite.undoHistory.undoSteps == steps+1)
sequence{2,1,3,4}
verifyFrame(sprite, view)
assert(app.range.type == RangeType.FRAMES and app.range.frames[2].frameNumber == 3)
app.undo()
sequence{1,2,3,4}
sprite:close()

-- Insert an empty frame at the start. Cel indices refer to the result
-- of earlier structural operations, while existing image edits run first.
sprite = Sprite(6, 6)
layer = app.layer
steps = sprite.undoHistory.undoSteps
id, view = preview([[
  local f = stage.newFrame(1)
  stage.moveCel(app.layer, 2, f, {x=2,y=1})
  stage.draw(app.cel, function(d) d:pixel(0,0,0xffffffff) end)
  local im, p = Image(2,2), Point(1,2)
  im:drawPixel(1,1,0xffffffff)
  stage.newCel(app.layer, 2, im, p)
  im:clear()
  p.x = 0
]], 4, 1)
assert(view.pixels_changed == 1 and view.preview:getPixel(2,1) == 0xffffffff)
result, _, first = review(id, 2)
assert(result.ok and first.preview:getPixel(2,3) == 0xffffffff)
assert(apply(id).applied == 4 and sprite.undoHistory.undoSteps == steps+1)
verifyFrame(sprite, view)
verifyFrame(sprite, first)
id, view = preview([[
  stage.moveCel(app.layer,1,1,Point(0,0))
  stage.deleteCel(app.layer,2)
]], 2, 2)
assert(view.pixels_changed == 1 and view.preview:isEmpty())
assert(apply(id).applied == 2 and not layer:cel(2) and layer:cel(1).position == Point(0,0))
app.undo()
verifyFrame(sprite, first)
assert(layer:cel(1).position == Point(2,1))

-- Validate every affected cel even if rendering was omitted. Direct
-- pixel writes can go unnoticed by native Undo history.
steps = sprite.undoHistory.undoSteps
id = preview("stage.newGroup('Pending') stage.deleteFrame(2)", 2)
layer:cel(2).image:drawPixel(0,0,0xffffffff)
assert(sprite.undoHistory.undoSteps == steps)
assert(not review(id, 1).ok and not apply(id).ok and not apply(id).ok)
assert(#sprite.frames == 2 and #sprite.layers == 1)
id = preview("stage.deleteCel(app.layer,1)", 1)
layer.isEditable = false
assert(not apply(id).ok and layer:cel(1))
layer.isEditable = true
id = preview("stage.deleteCel(app.layer,1)", 1)
layer:cel(1).image = layer:cel(1).image:clone()
assert(not apply(id).ok and layer:cel(1))

-- Even summary-only requests preflight the full sequence on a copy.
-- Reject collisions, invalid indices and cyclic or deleted groups.
steps = sprite.undoHistory.undoSteps
for _,program in ipairs{
  "stage.newCel(app.layer,1)",
  "stage.moveCel(app.layer,1,2)",
  "stage.moveCel(app.layer,1,1,{x=0.5,y=0})",
  "stage.newFrame(4)",
  "stage.deleteFrame(1.5)",
  "stage.moveFrame(0,2)",
  "stage.deleteFrame(2) stage.deleteFrame(1)",
  "stage.deleteLayer(app.layer)",
  "stage.newLayer('X',app.layer)",
  "stage.newLayer('X',sprite,3)",
  "local g=stage.newGroup('G') stage.moveLayer(g,g)",
  "local g=stage.newGroup('G') stage.moveLayer(g,stage.newGroup('H',g))",
  "local g=stage.newGroup('G') stage.deleteLayer(g) stage.newLayer('X',g)",
  "local g=stage.newGroup('G') stage.moveLayer(app.layer,g) stage.newLayer('X') " ..
    "stage.deleteLayer(g) stage.newCel(app.layer,1)",
  "local l=stage.newLayer('X') stage.deleteCel(l,1)",
  "local l=stage.newLayer('X') stage.newCel(l,1) stage.newCel(l,1)",
  "local l=stage.newLayer('X') stage.newCel(l,1,Image(1,1,ColorMode.GRAY))",
} do
  result, id = run(program)
  assert(not result.ok and not id, program)
  assert(app.sprite == sprite and app.layer == layer and #app.sprites == 1)
  assert(#sprite.layers == 1 and #sprite.frames == 2 and sprite.undoHistory.undoSteps == steps)
end
id = preview("stage.moveCel(app.layer,1,1) stage.moveLayer(app.layer) stage.moveFrame(2,2)", 0)
assert(apply(id).applied == 0 and sprite.undoHistory.undoSteps == steps)

group = sprite:newGroup()
local child = sprite:newLayer()
child.parent = group
child.isEditable = false
assert(not run("stage.deleteLayer(sprite.layers[2])").ok)
assert(not run("stage.moveLayer(sprite.layers[2],sprite,1)").ok)
assert(not run("stage.newFrame()").ok)
child.isEditable = true
group.isEditable = false
assert(not run("stage.newLayer('X',sprite.layers[2])").ok)
assert(not run("stage.newCel(sprite.layers[2].layers[1],1)").ok)
sprite:close()

-- Linked cels may travel with their frame. Repositioning only one would
-- also change its siblings, so decline that request.
sprite = Sprite(4,4)
layer = app.layer
layer.isContinuous = true
sprite:newFrame()
sprite:newEmptyFrame()
assert(layer:cel(1).image.id == layer:cel(2).image.id)
assert(not run("stage.moveCel(app.layer,1,3,Point(1,1))").ok)
id = preview("stage.moveFrame(2,3)", 1)
assert(apply(id).applied == 1 and not layer:cel(2))
assert(layer:cel(1).image.id == layer:cel(3).image.id)
app.undo()
assert(layer:cel(1).image.id == layer:cel(2).image.id)
sprite:close()

-- Blank cels and paint callbacks honor a nonzero transparent index.
sprite = Sprite(4,4,ColorMode.INDEXED)
sprite.transparentColor = 7
app.image:clear(7)
sprite.selection:select(0,0,1,1)
local program = [[
  local ink = stage.newLayer("Ink", sprite, 1)
  stage.newCel(ink, 1, function(d) d:fill(0,0,0) end)
  stage.newCel(ink, stage.newFrame())
]]
id = preview(program, 4)
sprite.selection.origin = Point(1,1)
assert(not apply(id).ok)
sprite.selection.origin = Point(0,0)
id, view = preview(program, 4, 1)
assert(view.pixels_changed == 1)
assert(apply(id).applied == 4)
layer = sprite.layers[1]
assert(layer.name == "Ink" and layer:cel(1).image:getPixel(0,0) == 0)
assert(layer:cel(1).image:getPixel(0,1) == 7 and layer:cel(2).image:getPixel(0,0) == 7)
verifyFrame(sprite, view)
sprite:close()

-- A native background must stay at the bottom. Its fill color is also
-- an input to new frames.
sprite = Sprite(4,4)
app.command.BackgroundFromLayer()
assert(sprite.backgroundLayer)
assert(not run("stage.newLayer('Below',sprite,1)").ok)
assert(not run("stage.deleteCel(app.layer,1)").ok)
local before = app.bgColor
app.bgColor = Color(1,2,3)
id, view = preview("stage.newFrame()", 1, 2)
app.bgColor = Color(4,5,6)
assert(not apply(id).ok and #sprite.frames == 1)
id, view = preview("stage.newFrame()", 1, 2)
assert(apply(id).applied == 1)
verifyFrame(sprite, view)
app.bgColor = before
sprite:close()
