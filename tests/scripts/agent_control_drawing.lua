-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()

local function run(program, args)
  return handle(json.encode{op="run", program=program, args=args, render=true})
end

local function draw(body, args)
  local result, id, view = run("stage.draw(app.cel, function(d) " .. body .. " end)", args)
  assert(result.ok, result.error)
  return id, view, result.changes
end

local function apply(id)
  return handle(json.encode{op="apply", preview_id=id})
end

-- Compare each staged indexed image, including all transparent pixels.
local function pattern(body, rows, args)
  local sprite = Sprite(#rows[1], #rows, ColorMode.INDEXED)
  local steps = sprite.undoHistory.undoSteps
  local id, view = draw(body, args)
  assert(view.live:isEmpty() and app.image:isEmpty() and sprite.undoHistory.undoSteps == steps)
  assert(apply(id).applied == 1 and sprite.undoHistory.undoSteps == steps+1)
  for y,row in ipairs(rows) do
    assert(#row == sprite.width)
    for x=1,#row do
      local c = row:sub(x,x)
      assert(app.image:getPixel(x-1,y-1) == (c == "." and 0 or tonumber(c)),
             body .. " at " .. x-1 .. "," .. y-1)
    end
  end
  local rendered = Image(sprite.width, sprite.height)
  rendered:drawSprite(sprite, 1)
  assert(view.preview:isEqual(rendered))
  app.undo()
  assert(app.image:isEmpty() and sprite.undoHistory.undoSteps == steps)
  sprite:close()
end

pattern([[
  d:line(-5,-5,12,12,1)
  d:line(4,0,0,4,2)
  d:pixel(2,2,3)
  assert(d:get(2,2)==3 and d:get(-1,0)==nil)
]], {"1...2", ".1.2.", "..3..", ".2.1.", "2...1"})

pattern("d:curve(0,4,2,0,4,4,1)", {".....", ".....", "..1..", ".1.1.", "1...1"})
pattern("d:rect(0,0,5,4,1) d:fill(1,1,2) d:fill(2,1,2)", {
  "11111.", "12221.", "12221.", "11111."})
pattern("d:rect(-1,0,3,2,1,true) d:fill(2,0,2)", {"112", "112", "222"})
pattern("d:circle(2,2,2,1) d:fill(2,2,2)", {
  ".111.", "12221", "12221", "12221", ".111."})
pattern("d:ellipse(0,0,6,4,1,true)", {".1111.", "111111", "111111", ".1111."})
-- A half-pixel intersection must round the same way on both axes.
pattern("d:ellipse(0,0,6,6,1,true)", {
  ".1111.", "111111", "111111", "111111", "111111", ".1111."})
pattern("d:ellipse(0,0,1,3,2) d:ellipse(1,1,2,1,1) d:circle(2,2,0,3)", {
  "2..", "211", "2.3"})
pattern("d:pixel(2,2,1) d:outline(2)", {".....", "..2..", ".212.", "..2..", "....."})
pattern("d:pixel(1,1,1) d:outline(2,true)", {"222", "212", "222"})
pattern([[
  d:gradient(0,0,5,1,args.ramp,"x")
  d:rect(1,1,3,3,4,true)
  d:shade(0,1,5,3,{1,2,3})
]], {"12233", ".111.", ".222.", ".333."}, {ramp={1,2,3}})

-- A trimmed cel expands in canvas coordinates. Pixels outside the canvas
-- survive, and the position and image are restored together by one Undo.
local sprite = Sprite(8, 6)
local cel = app.cel
local red = app.pixelColor.rgba(255, 0, 0)
local blue = app.pixelColor.rgba(0, 0, 255)
cel.image = Image(3, 2)
cel.position = Point(-1, 3)
cel.image:drawPixel(0, 1, red)
local steps = sprite.undoHistory.undoSteps
local id, view = draw("d:line(-10,1,5,1,args.color)", {color=blue})
assert(view.pixels_changed == 6 and view.preview:getPixel(5,1) == blue)
assert(cel.bounds == Rectangle(-1,3,3,2) and sprite.undoHistory.undoSteps == steps)
assert(apply(id).applied == 1)
assert(cel.bounds == Rectangle(-1,1,7,4) and cel.image:getPixel(0,3) == red)
assert(cel.image:getPixel(0,0) == 0 and cel.image:getPixel(6,0) == blue)
app.undo()
assert(cel.bounds == Rectangle(-1,3,3,2) and cel.image:getPixel(0,1) == red)
assert(sprite.undoHistory.undoSteps == steps)
app.redo()
assert(cel.bounds == Rectangle(-1,1,7,4) and cel.image:getPixel(6,0) == blue)
app.undo()

-- A selection with a gap divides an otherwise continuous area. Moving
-- the mask without changing its shape must still invalidate the preview.
local selection = sprite.selection
selection:select(0,0,6,5)
selection:subtract(2,0,1,5)
id, view = draw("d:fill(0,0,args.color)", {color=red})
assert(view.pixels_changed == 10 and view.preview:getPixel(3,0) == 0)
selection.origin = Point(1,0)
assert(not apply(id).ok and cel.bounds == Rectangle(-1,3,3,2))
id, view = draw("d:rect(0,0,8,6,args.color,true)", {color=red})
assert(view.pixels_changed == 25 and view.preview:getPixel(3,2) == 0)
selection:subtract(2,2,1,1)
assert(not handle(json.encode{op="render", preview_id=id}).ok)
assert(not apply(id).ok)
selection:deselect()
local changes
id, view, changes = draw("d:pixel(-1,0,1) d:fill(8,0,1)")
assert(changes == 0 and view.pixels_changed == 0)
assert(apply(id).applied == 0 and cel.bounds == Rectangle(-1,3,3,2))

-- Reject invalid geometry, colors, failed callbacks and stale image dimensions.
for _,body in ipairs{"d:pixel(1.5,0,1)", "d:circle(2,2,-1,1)", "d:rect(0,0,1,0,1)",
                     "d:line(0,0,1,1,-1)", "d:gradient(1,1,2,2,{1})",
                     "d:pixel(1,1,1) error('abort')"} do
  assert(not run("stage.draw(app.cel,function(d) " .. body .. " end)").ok)
end
assert(not run([[
  stage.draw(app.cel,function(d) d:pixel(1,1,0xffffffff) end)
  stage.image(app.cel, app.cel.image:clone())
]]).ok)
assert(cel.bounds == Rectangle(-1,3,3,2))
sprite:close()

-- Two frames and a layer edit share one transaction. A direct mutation
-- to either image before Apply cancels the entire plan.
sprite = Sprite(4, 4, ColorMode.GRAY)
sprite:newFrame()
local program = [[
  for i,cel in ipairs(sprite.cels) do
    stage.draw(cel,function(d)
      d:pixel(2,1,app.pixelColor.graya(128))
      d:outline(app.pixelColor.graya(i))
    end)
  end
  stage.layer(app.layer,{name="Ink"})
]]
local name = app.layer.name
local result = run(program)
assert(result.ok and result.changes == 3)
sprite.cels[2].image:drawPixel(0,0,app.pixelColor.graya(64))
assert(not apply(result.preview_id).ok and app.layer.name == name and sprite.cels[1].image:isEmpty())
steps = sprite.undoHistory.undoSteps
result = run(program)
assert(apply(result.preview_id).applied == 3 and app.layer.name == "Ink")
assert(sprite.undoHistory.undoSteps == steps+1)
assert(sprite.cels[1].image:getPixel(2,0) == app.pixelColor.graya(1))
assert(sprite.cels[2].image:getPixel(2,0) == app.pixelColor.graya(2))
app.undo()
assert(app.layer.name == name and sprite.cels[1].image:isEmpty())
assert(sprite.cels[2].image:getPixel(0,0) == app.pixelColor.graya(64))
sprite:close()

-- Indexed zero can be opaque, and a saved drawer cannot change frozen paint.
sprite = Sprite(5, 5, ColorMode.INDEXED)
sprite.transparentColor = 7
app.image:clear(7)
result, id, view = run([[
  local saved
  stage.draw(app.cel,function(d)
    saved = d
    d:pixel(2,2,0)
    d:outline(3)
  end)
  saved:fill(0,0,1)
]])
assert(result.ok and view.pixels_changed == 5)
assert(apply(id).applied == 1 and app.image:getPixel(2,2) == 0)
assert(app.image:getPixel(2,1) == 3 and app.image:getPixel(0,0) == 7)
assert(not run("stage.draw(app.cel,function(d) d:fill(1,1,256) end)").ok)
app.layer.isEditable = false
assert(not run("stage.draw(app.cel,function(d) d:pixel(0,0,1) end)").ok)
app.layer.isEditable = true
app.layer.isContinuous = true
sprite:newFrame()
assert(not run("stage.draw(app.cel,function(d) d:pixel(0,0,1) end)").ok)
sprite:close()
