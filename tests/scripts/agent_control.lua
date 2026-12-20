-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local newSession = dofile(dir .. "session.lua")
local poll = dofile(dir .. "mailbox.lua")
local handle = newSession()

local function run(program, args)
  return handle(json.encode{ op="run", program=program, args=args })
end

local function apply(id)
  return handle(json.encode{ op="apply", preview_id=id })
end

assert(not run("return 'no active sprite'").ok)
local sprite = Sprite(8, 8)
local first, cel = app.layer, app.cel
local second = sprite:newLayer()
local original = first.name
local steps = sprite.undoHistory.undoSteps

-- Multiple live objects, one frozen preview. The program runs only once.
local result = run([[
  for i, layer in ipairs(sprite.layers) do
    stage.layer(layer, { name=args.names[i], opacity=args.style.opacity })
  end
  stage.layer(sprite.layers[2], { isVisible=false })
  local cel = sprite.cels[1]
  local image = cel.image:clone()
  image:drawPixel(2, 3, app.pixelColor.rgba(1, 2, 3, 255))
  stage.image(cel, image)
  image:clear()
  return #sprite.layers .. " layers"
]], { names={"Sky", "Clouds"}, style={opacity=120} })
assert(result.ok, result.error)
assert(result.changes == 6 and result.summary == "2 layers" and #result.preview_id == 36)
assert(first.name == original and second.isVisible and cel.image:isEmpty())
assert(sprite.undoHistory.undoSteps == steps)
assert(not apply("wrong id").ok)
assert(apply(result.preview_id).applied == 6)
assert(first.name == "Sky" and second.name == "Clouds" and not second.isVisible)
assert(first.opacity == 120 and second.opacity == 120)
assert(cel.image:getPixel(2, 3) == app.pixelColor.rgba(1, 2, 3, 255))
assert(sprite.undoHistory.undoSteps == steps + 1)
assert(not apply(result.preview_id).ok)
app.undo()
assert(first.name == original and first.opacity == 255 and second.isVisible)
assert(cel.image:isEmpty() and sprite.undoHistory.undoSteps == steps)
app.redo()
assert(first.name == "Sky" and not second.isVisible and not cel.image:isEmpty())

-- A conflict on the second layer must prevent all writes.
result = run([[
  for _, layer in ipairs(sprite.layers) do stage.layer(layer, { opacity=64 }) end
]])
assert(result.ok, result.error)
second.opacity = 31
steps = sprite.undoHistory.undoSteps
assert(not apply(result.preview_id).ok)
assert(first.opacity == 120 and second.opacity == 31 and sprite.undoHistory.undoSteps == steps)
assert(not apply(result.preview_id).ok)

-- Changing a read-only input leaves the original computed name frozen.
local rename = "stage.layer(sprite.layers[1], {name='New name'})"
result = run([[
  local layer = sprite.layers[1]
  stage.layer(layer, {name=layer.opacity == 120 and "New name" or "Recomputed"})
]])
assert(result.ok, result.error)
first.opacity = 44
assert(apply(result.preview_id).ok and first.name == "New name" and first.opacity == 44)
assert(run(rename).changes == 0)
steps = sprite.undoHistory.undoSteps
local read = run("return tostring(#sprite.cels)")
assert(read.summary == "1" and read.changes == 0)
assert(apply(read.preview_id).applied == 0 and sprite.undoHistory.undoSteps == steps)

-- Direct pixel writes can bypass Undo and still invalidate a pending image.
local paint = [[
  local cel = sprite.cels[1]
  local copy = cel.image:clone()
  copy:drawPixel(0, 0, app.pixelColor.rgba(0, 255, 0, 255))
  stage.image(cel, copy)
  stage.layer(cel.layer, {name="Painted"})
]]
result = run(paint)
assert(result.ok, result.error)
cel.image:drawPixel(3, 3, app.pixelColor.rgba(255, 0, 0, 255))
assert(not apply(result.preview_id).ok and first.name == "New name")
assert(cel.image:getPixel(0, 0) == 0)

result = run(paint)
assert(result.ok, result.error)
first.isContinuous = true
sprite:newFrame()
assert(first:cel(1).image.id == first:cel(2).image.id)
assert(not apply(result.preview_id).ok)
assert(not run(paint).ok)

local hide = "stage.layer(sprite.layers[1], {isVisible=false})"
local old = run(hide)
result = run(hide)
assert(old.ok and result.ok and result.preview_id ~= old.preview_id)
assert(not apply(old.preview_id).ok)
assert(handle(json.encode{ op="discard", preview_id=result.preview_id }).discarded)
assert(not apply(result.preview_id).ok and first.isVisible)
result = run(hide)
assert(result.ok, result.error)
first.isEditable = false
assert(not apply(result.preview_id).ok and first.isVisible)
first.isEditable = true
result = run(hide)
assert(result.ok, result.error)
local other = Sprite(4, 4)
assert(not apply(result.preview_id).ok and first.isVisible)
other:close()
app.sprite = sprite
result = run(hide)
assert(result.ok, result.error)
sprite:deleteLayer(first)
assert(not apply(result.preview_id).ok)

assert(not handle("{bad json").ok)
assert(not handle('{"op":"apply"}').ok)
assert(not run("not valid Lua").ok)
assert(not run(string.rep(" ", 16385)).ok)
assert(not handle(string.rep(" ", 65537)).ok)
assert(not run("return 'x'", 42).ok)
assert(not run("return string.rep('x', 513)").ok)
assert(not run("stage.layer(app.layer, {opacity=300})").ok)
assert(not run("stage.layer(app.layer, {parent=sprite})").ok)
assert(not run("stage.layer(app.layer, {name='A'}) stage.layer(app.layer, {name='B'})").ok)
local before = second.name
assert(not run("stage.layer(app.layer, {name='oops'}) error('failed')").ok)
assert(second.name == before)

-- Exercise the same file handoff as the Python client.
local folder = app.fs.joinPath(app.fs.userConfigPath, tostring(Uuid()))
assert(app.fs.makeAllDirectories(folder))
local path = app.fs.joinPath(folder, string.rep("a", 32))
local function exchange(request)
  local file = assert(io.open(path .. ".request", "wb"))
  file:write(json.encode(request))
  file:close()
  poll(folder, handle)
  assert(not poll(folder, handle))
  file = assert(io.open(path .. ".response", "rb"))
  local response = json.decode(file:read("a"))
  file:close()
  assert(os.remove(path .. ".response"))
  assert(response.ok, response.error)
  return response
end
result = exchange{ op="run", program=rename }
assert(result.changes == 1 and second.name == before)
assert(exchange{ op="apply", preview_id=result.preview_id }.applied == 1)
assert(second.name == "New name")
assert(app.fs.removeDirectory(folder))

result = run("stage.layer(sprite.layers[1], {name='Closed'})")
assert(result.ok and result.changes == 1)
sprite:close()
assert(not apply(result.preview_id).ok)
