-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath

local fs = app.fs
local folder = fs.joinPath(fs.userConfigPath, "agent-feedback-" .. tostring(Uuid()))
assert(fs.makeAllDirectories(folder))
local handle, close = newSession(folder)
local function request(data, panelOnly)
  local result, id, view = handle(json.encode(data), panelOnly)
  return json.decode(json.encode(result)), id, view
end

local function checkRect(rect, x, y, w, h)
  assert(rect and rect.x == x and rect.y == y and rect.width == w and rect.height == h)
end

local function loadImage(file)
  return Image{fromFile=file}
end

-- Coordinates are in the sprite even when a cel is trimmed and offset.
-- Test the exported pixels against a crop of Aseprite's full composite.
local sprite = Sprite(32,20)
local layer, cel = app.layer, app.cel
cel.image = Image(10,7)
cel.position = Point(11,6)
local rgb = app.pixelColor.rgba
cel.image:drawPixel(1,1,rgb(200,5,10))
cel.image:drawPixel(7,5,rgb(5,180,40))
cel.image:drawPixel(9,6,rgb(9,10,11))
local area = {x=12, y=7, width=7, height=5}
local result = request{op="render", region=area}
assert(result.ok, result.error)
assert(result.width == 7 and result.height == 5)
checkRect(result.region,12,7,7,5)
local live = loadImage(result.image)
local before = Image(32,20)
before:drawSprite(sprite,1)
assert(live:isEqual(Image(before,Rectangle(12,7,7,5))))
assert(live:getPixel(0,0) == rgb(200,5,10) and live:getPixel(6,4) == rgb(5,180,40))

local program = [[
  stage.draw(app.cel, function(d)
    d:pixel(12,7,0)
    d:pixel(13,9,app.pixelColor.rgba(11,22,33))
    d:pixel(18,11,app.pixelColor.rgba(5,180,40,150))
    d:pixel(20,12,0)
  end)
  return "Edit four pixels"
]]
local steps = sprite.undoHistory.undoSteps
local id, view
result, id, view = request{op="run", render=true, region=area, program=program}
assert(result.ok, result.error)
assert(result.pixels_changed == 3 and result.changes == 1 and result.summary == "Edit four pixels")
assert(view.live:isEqual(live) and sprite.undoHistory.undoSteps == steps)
local expected = loadImage(result.preview_image)
assert(view.preview:isEqual(expected))
assert(request{op="render",preview_id=id}.pixels_changed == 4)
assert(request{op="apply",preview_id=id}.applied == 1)
assert(loadImage(request{op="render",region=area}.image):isEqual(expected))
assert(sprite.undoHistory.undoSteps == steps+1)
app.undo()
assert(sprite.undoHistory.undoSteps == steps)
-- Counts and bounds are in sprite coordinates before any scaling.
-- A stats-only request must not write or replace any PNGs.
local last = request{op="render", region=area}
local files = #fs.listFiles(folder)
result, id = request{op="run", program=program, render=true, view="stats"}
assert(result.ok, result.error)
assert(not result.preview_image and not result.image and not result.width)
assert(result.pixels_changed == 4 and result.added == 1 and result.removed == 2 and result.modified == 1)
checkRect(result.changed_bounds,12,7,9,6)
local stats = request{op="render", preview_id=id, region=area, view="stats"}
checkRect(stats.changed_bounds,12,7,7,5)
assert(stats.pixels_changed == 3 and stats.removed == 1)
assert(#fs.listFiles(folder) == files and fs.isFile(last.image))

-- Auto-crop to the visible edits, padding only inside the canvas.
result, _, view = request{op="render", preview_id=id, region="changes", padding=2, max_size=7}
assert(result.ok, result.error)
checkRect(result.region,10,5,13,10)
assert(result.width == 7 and result.height == 5 and result.pixels_changed == 4)
assert(view.live:isEqual(Image(before, Rectangle(10,5,13,10))))
assert(view.preview.width == 13 and view.preview.height == 10)
assert(loadImage(result.preview_image).width == 7)
local path = result.preview_image
assert(request{op="render", preview_id=id, view="stats"}.pixels_changed == 4)
assert(fs.isFile(path))
-- One comparison PNG places both exact composites around a divider.
-- Scaling respects the complete output width, keeping both sides equal.
result = request{op="render",preview_id=id,region=area,view="compare"}
assert(result.ok, result.error)
local pair = loadImage(result.preview_image)
assert(result.width == 15 and result.height == 5 and pair.width == 15)
assert(Image(pair,Rectangle(0,0,7,5)):isEqual(live))
assert(Image(pair,Rectangle(8,0,7,5)):isEqual(expected))
assert(pair:getPixel(7,4) == rgb(100,116,139))
local small = request{op="render",preview_id=id,region="changes",view="compare",max_size=10}
assert(small.ok and small.width == 9 and small.height == 3)
checkRect(small.region,12,7,9,6)
assert(small.pixels_changed == 4 and not fs.isFile(result.preview_image))

-- Mark additions, removals and color/alpha changes separately.
-- A downscaled image must still identify isolated edits and mixed bins.
result, _, view = request{op="render",preview_id=id,region=area,view="diff"}
assert(result.ok, result.error)
local diff = loadImage(result.preview_image)
assert(diff:isEqual(view.highlight) and result.pixels_changed == 3)
assert(diff:getPixel(0,0) == rgb(255,95,132))
assert(diff:getPixel(1,2) == rgb(51,229,179))
assert(diff:getPixel(6,4) == rgb(255,197,77))
assert(diff:getPixel(3,3) == rgb(15,20,32))
assert(view.preview:isEqual(expected) and view.live:isEqual(live))
result = request{op="render",preview_id=id,view="diff",region=area,max_size=3}
assert(result.width == 3 and result.height == 2 and result.pixels_changed == 3)
diff = loadImage(result.preview_image)
assert(diff:getPixel(0,0) == rgb(255,95,132))
assert(diff:getPixel(0,1) == rgb(51,229,179))
assert(diff:getPixel(2,1) == rgb(255,197,77))
result = request{op="render",preview_id=id,view="diff",max_size=1}
assert(loadImage(result.preview_image):getPixel(0,0) == rgb(255,255,255))
assert(result.pixels_changed == 4)

-- Invalid options must not consume the ID or replace a usable PNG.
path = result.preview_image
for _,region in ipairs{
  {x=-1,y=0,width=1,height=1}, {x=1.25,y=0,width=1,height=1},
  {x=32,y=1,width=1,height=1}, {x=0,y=19,width=1,height=2},
  {x=0,y=0,width=0,height=1}, {x=1,y=1,width=1}, {1,1,2,2}, "selection", false
} do
  assert(not request{op="render",preview_id=id,region=region}.ok)
end
for _,mode in ipairs{"stats","compare","diff","unknown",false} do
  assert(not request{op="render",view=mode}.ok)
end
assert(not request{op="render",region="changes"}.ok)
assert(not request{op="render",preview_id=id,region="changes",padding=-1}.ok)
assert(not request{op="render",preview_id=id,region=area,padding=2}.ok)
assert(not request{op="render",preview_id=id,view="compare",max_size=2}.ok)
assert(fs.isFile(path) and app.sprite == sprite and #app.sprites == 1)

assert(request{op="discard", preview_id=id}.discarded)
-- Metadata-only changes have no visual bounds. Keep the previous export
-- and leave Apply available, even when there is no rectangle to show.
result, id = request{op="run",render=true,region="changes",view="compare",
  program="stage.layer(app.layer,{name='Renamed'})"}
assert(result.ok and result.pixels_changed == 0 and result.changes == 1)
assert(not result.preview_image and not result.region and not result.width and fs.isFile(path))
stats = request{op="render",preview_id=id,view="stats"}
assert(stats.added == 0 and stats.removed == 0 and stats.modified == 0 and not stats.changed_bounds)
assert(request{op="apply",preview_id=id}.applied == 1 and layer.name == "Renamed")
sprite:close()

-- Edge padding clamps to the canvas. The missing frame on either side
-- is transparent, including in indexed sprites with a nonzero mask.
sprite = Sprite(9,6,ColorMode.INDEXED)
sprite.transparentColor = 7
app.image:clear(7)
sprite.palettes[1]:setColor(1,Color(53,93,174))
result, id = request{op="run",render=true,frame=2,region="changes",padding=2,program=[[
  stage.newCel(app.layer,stage.newFrame(),function(d) d:pixel(8,0,1) end)
]]}
assert(result.ok and result.pixels_changed == 1 and result.live_frame_count == 1)
checkRect(result.region,6,0,3,3)
assert(loadImage(result.preview_image):getPixel(2,0) == rgb(53,93,174))
assert(request{op="apply",preview_id=id}.applied == 2)
result, id = request{op="run",render=true,frame=2,region="changes",view="diff",
                     program="stage.deleteFrame(2)"}
assert(result.ok and result.preview_frame_count == 1 and result.pixels_changed == 1)
checkRect(result.region,8,0,1,1)
assert(loadImage(result.preview_image):getPixel(0,0) == rgb(255,95,132))
path = result.preview_image
sprite.layers[1]:cel(2).image:drawPixel(0,0,1)
assert(not request{op="render",frame=2,preview_id=id,view="stats"}.ok)
assert(not request{op="render",frame=2,preview_id=id,region="changes",view="compare"}.ok)
assert(fs.isFile(path) and not request{op="apply",preview_id=id}.ok and #sprite.frames == 2)
sprite:close()
close()
assert(fs.removeDirectory(folder))
