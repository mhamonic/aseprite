-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()
local function run(program, args, frame)
  return handle(json.encode{op="run",program=program,args=args,frame=frame,render=frame~=nil})
end

local function request(op, id, frame)
  return handle(json.encode{op=op,preview_id=id,frame=frame})
end

local function verify(sprite, view)
  local actual = Image(sprite.width,sprite.height)
  actual:drawSprite(sprite,view.frame)
  assert(view.preview:isEqual(actual))
end

-- A palette patch affects every frame sharing it, including alpha.
-- Freeze mutable input, keep pixel indices intact and use one Undo.
local sprite = Sprite(4,3,ColorMode.INDEXED)
local rgb = app.pixelColor.rgba
local p = sprite.palettes[1]
p:setColor(1,Color(255,0,0))
p:setColor(2,Color(0,255,0))
local layer = app.layer
app.image:drawPixel(1,1,1)
sprite:newFrame()
layer:cel(2).image:drawPixel(2,2,2)
local steps = sprite.undoHistory.undoSteps
local result, id, view = run([[
  local c = Color(14,65,230,128)
  local patch = {[1]=c,[2]=args.yellow}
  local n = stage.palette(sprite.palettes[1],patch)
  c.red = 99
  patch[2] = 0
  return n .. " swatches"
]],{yellow=rgb(247,212,65)},2)
assert(result.ok, result.error)
assert(result.changes == 1 and result.summary == "2 swatches" and result.pixels_changed == 2)
assert(view.preview:getPixel(1,1) == rgb(14,65,230,128))
assert(view.preview:getPixel(2,2) == rgb(247,212,65))
assert(p:getColor(1).rgbaPixel == rgb(255,0,0) and sprite.undoHistory.undoSteps == steps)
local review, _, first = request("render",id,1)
assert(review.ok and review.pixels_changed == 1 and #app.sprites == 1)
assert(request("apply",id).applied == 1 and sprite.undoHistory.undoSteps == steps+1)
assert(layer:cel(2).image:getPixel(1,1) == 1 and layer:cel(2).image:getPixel(2,2) == 2)
verify(sprite,view)
verify(sprite,first)
app.undo()
assert(p:getColor(1).rgbaPixel == rgb(255,0,0) and p:getColor(2).rgbaPixel == rgb(0,255,0))
app.redo()
verify(sprite,view)
sprite:close()

-- Lua cannot create a palette key at a later frame. Append a native
-- 0x2019 palette chunk to frame 2 of a temporary two-frame sprite.
local function twoPalettes()
  local s = Sprite(2,2,ColorMode.INDEXED)
  s.palettes[1]:setColor(1,Color(250,80,40))
  app.image:drawPixel(0,0,1)
  s:newFrame()
  local path = app.fs.joinPath(app.fs.userConfigPath,tostring(Uuid())..".aseprite")
  s:saveAs(path)
  s:close()
  local f = assert(io.open(path,"rb"))
  local data = f:read("a")
  f:close()
  local second = 129 + string.unpack("<I4",data,129)
  local size, magic, chunks, duration = string.unpack("<I4I2I2I2",data,second)
  assert(magic == 0xf1fa and second+size-1 == #data)
  local chunk = string.pack("<I4I2I4I4I4I8I2BBBB",32,0x2019,256,1,1,0,0,10,70,220,255)
  local header = string.pack("<I4I2I2I2I2I4",size+#chunk,magic,chunks+1,duration,0,chunks+1)
  f = assert(io.open(path,"wb"))
  assert(f:write(string.pack("<I4",#data+#chunk),data:sub(5,second-1),header,
                 data:sub(second+16),chunk))
  f:close()
  s = Sprite{fromFile=path}
  assert(os.remove(path))
  assert(#s.palettes == 2 and s.palettes[2].frameNumber == 2)
  return s
end

sprite = twoPalettes()
assert(not run("stage.cleanup{unused=true}").ok)
assert(not run("stage.cleanup{duplicates=true}").ok)
assert(run("stage.cleanup{strays=true}").ok)
local audit = handle(json.encode{op="inspect",checks={"unused"},limit=1})
assert(audit.ok and audit.report.unused==508 and audit.report.examples.unused[1].palette_frame==1)
audit = handle(json.encode{op="inspect",checks={"unused"},from=2})
assert(audit.report.unused==254 and audit.report.examples.unused[1].palette_frame==2)
result, id, view = run("stage.palette(sprite.palettes[2],{[1]=Color(200,110,22)})",nil,2)
assert(result.ok, result.error)
assert(view.live:getPixel(0,0) == rgb(10,70,220) and view.preview:getPixel(0,0) == rgb(200,110,22))
assert(request("render",id,1).pixels_changed == 0)
assert(request("apply",id).applied == 1)
assert(sprite.palettes[1]:getColor(1).rgbaPixel == rgb(250,80,40))
verify(sprite,view)
app.undo()
assert(sprite.palettes[2]:getColor(1).rgbaPixel == rgb(10,70,220))
sprite:close()

-- Palette changes can recolor pixels across frames. A direct write,
-- a changed swatch or a lock makes the proposed recoloring unsafe.
sprite = Sprite(6,4,ColorMode.INDEXED)
p = sprite.palettes[1]
p:setColor(1,Color(60,15,4))
app.image:drawPixel(1,1,1)
sprite:newFrame()
local program = "stage.palette(sprite.palettes[1],{[1]=Color(4,5,6)})"
result, id = run(program)
sprite.layers[1]:cel(1).image:drawPixel(2,2,1)
assert(not request("render",id,2).ok and not request("apply",id).ok)
assert(p:getColor(1) == Color(60,15,4))
result, id = run(program)
p:setColor(1,Color(90,25,19))
assert(not request("apply",id).ok and p:getColor(1) == Color(90,25,19))
-- A staged indexed stroke also depends on the colors its indices resolve to.
result, id = run("stage.draw(app.cel,function(d) d:pixel(0,0,1) end)")
assert(result.ok and result.changes == 1)
p:setColor(1,Color(50,100,120))
assert(not request("apply",id).ok and app.image:getPixel(0,0) == 0)
p:setColor(1,Color(90,25,19))
app.layer.isEditable = false
assert(not run(program).ok)
app.layer.isEditable = true
steps = sprite.undoHistory.undoSteps
result, id = run("stage.palette(sprite.palettes[1],{[1]=Color(90,25,19)})")
assert(result.ok and result.changes == 0 and request("apply",id).applied == 0)
assert(sprite.undoHistory.undoSteps == steps)
for _,invalid in ipairs{
  "stage.palette(Palette(3),{[1]=0})",
  "stage.palette(sprite.palettes[1],{[256]=0})",
  "stage.palette(sprite.palettes[1],{[1.5]=0})",
  "stage.palette(sprite.palettes[1],{[1]=-1})",
  "stage.palette(sprite.palettes[1],{[1]=0x100000000})",
  "stage.palette(sprite.palettes[1],{[1]='red'})",
  program.." "..program
} do
  assert(not run(invalid).ok,invalid)
  assert(sprite.undoHistory.undoSteps == steps)
end
sprite:close()

-- Count only on-canvas, selected pixels with nonzero alpha. Resolve ties
-- by the lowest native value. Replacement compares the entire RGBA pixel.
sprite = Sprite(5,3)
local cel = app.cel
cel.image = Image(7,3)
cel.position = Point(-1,0)
local red, blue = rgb(255,0,0), rgb(0,0,255)
cel.image:clear(red)
cel.image:drawPixel(3,1,blue)
cel.image:drawPixel(4,1,blue)
cel.image:drawPixel(5,1,rgb(255,0,0,0))
cel.image:drawPixel(2,2,rgb(255,0,0,50))
sprite.selection:select(0,1,5,2)
sprite.selection:subtract(0,2,1,1)
sprite.selection:subtract(2,2,3,1)
program = [[
  local counts, dominant, total = stage.histogram(app.cel)
  assert(total == 5 and counts[args.red] == 2 and counts[args.blue] == 2)
  assert(dominant == args.red)
  return stage.replace(app.cel,dominant,args.blue).." replaced"
]]
local args = {red=red,blue=blue}
result, id, view = run(program,args,1)
assert(result.ok, result.error)
assert(result.summary == "2 replaced" and result.pixels_changed == 2)
sprite.selection:deselect()
assert(not request("apply",id).ok and cel.image:getPixel(1,1) == red)
result, id, view = run("return stage.replace(app.cel,args.red,args.blue)..' replaced'",args,1)
assert(result.ok and result.summary == "11 replaced" and result.pixels_changed == 11)
assert(request("apply",id).applied == 1)
assert(cel.image:getPixel(0,1) == red and cel.image:getPixel(6,1) == red)
assert(cel.image:getPixel(1,1) == blue and cel.image:getPixel(2,2) == rgb(255,0,0,50))
verify(sprite,view)
app.undo()
assert(cel.image:getPixel(1,1) == red)
sprite:close()

-- Nonzero transparency, palette alpha and simultaneous swaps. A bulk
-- remap edits each shared image once while counting both frame exposures.
sprite = Sprite(5,1,ColorMode.INDEXED)
sprite.transparentColor = 7
p = sprite.palettes[1]
p:setColor(0,Color(240,50,10))
p:setColor(1,Color(30,80,180))
p:setColor(2,Color(12,34,56,0))
for x,value in ipairs{7,0,1,2,1} do app.image:drawPixel(x-1,0,value) end
layer = app.layer
layer.isContinuous = true
sprite:newFrame()
assert(layer:cel(1).image.id == layer:cel(2).image.id)
steps = sprite.undoHistory.undoSteps
assert(not run("stage.replace(app.cel,1,0)").ok)
program = [[
  local counts,best,n = stage.histogram(sprite)
  assert(counts[7]==nil and counts[2]==nil and counts[0]==2 and best==1 and n==6)
  local changed = stage.remap(sprite,{[0]=1,[1]=0})
  return changed.." pixels"
]]
result,id,view = run(program,nil,2)
assert(result.ok,result.error)
assert(result.changes == 1 and result.summary == "6 pixels" and result.pixels_changed == 3)
assert(request("render",id,1).pixels_changed == 3)
assert(request("apply",id).applied == 1 and sprite.undoHistory.undoSteps == steps+1)
verify(sprite,view)
assert(layer:cel(1).image.id == layer:cel(2).image.id)
for x,value in ipairs{7,1,0,2,0} do assert(layer:cel(1).image:getPixel(x-1,0)==value) end
app.undo()
assert(layer:cel(1).image:getPixel(1,0)==0 and layer:cel(2).image:getPixel(2,0)==1)
result,id = run(program)
sprite:newFrame()
assert(not request("apply",id).ok and layer:cel(1).image:getPixel(1,0)==0)
sprite:close()

-- JSON maps use decimal object keys. Grayscale includes its alpha byte.
sprite = Sprite(4,1,ColorMode.GRAY)
local gray = app.pixelColor.graya
local dim,bright = gray(20,128),gray(200,255)
app.image:drawPixel(0,0,dim)
app.image:drawPixel(1,0,bright)
program = [[
  local counts,best,total = stage.histogram(app.cel)
  assert(best==args.dim and total==2 and counts[best]==1)
  return stage.remap(app.cel,args.map).." pixels"
]]
result,id,view = run(program,{dim=dim,map={[tostring(dim)]=bright,[tostring(bright)]=dim}},1)
assert(result.ok,result.error)
assert(result.summary=="2 pixels" and request("apply",id).applied == 1)
assert(app.image:getPixel(0,0)==bright and app.image:getPixel(1,0)==dim)
verify(sprite,view)
assert(not run("stage.replace(app.cel,1,65536)").ok)
assert(not run("stage.replace(app.cel,1.5,10)").ok)
assert(not run("stage.remap(app.cel,{foo=10})").ok)
assert(not run("stage.remap(sprite,{[1]=2,['1']=3})").ok)
sprite:close()

-- Validate the projected indices after a simultaneous resize and remap.
-- The detached palette is frozen, and the mask index cannot be lost.
sprite = Sprite(3,1,ColorMode.INDEXED)
p = sprite.palettes[1]
p:resize(6)
sprite.transparentColor = 2
app.image:clear(2)
app.image:drawPixel(0,0,5)
steps = sprite.undoHistory.undoSteps
local shrink = [[
  local p = sprite.palettes[1]
  local copy = Palette(p)
  copy:resize(3)
  copy:setColor(1,Color(88,144,200))
  stage.palette(p,copy)
  copy:setColor(1,Color(128,128,128))
]]
assert(not run(shrink).ok)
assert(not run("stage.replace(app.cel,5,6)").ok)
assert(not run("stage.palette(sprite.palettes[1],Palette(2))").ok)
assert(not run("stage.palette(sprite.palettes[1],Palette(257))").ok)
assert(sprite.undoHistory.undoSteps == steps and #p == 6)
result,id,view = run(shrink.."stage.replace(app.cel,5,1)",nil,1)
assert(result.ok,result.error)
assert(#p == 6 and view.preview:getPixel(0,0) == rgb(88,144,200))
local sizes = handle(json.encode{op="render",preview_id=id,view="palette"})
assert(sizes.live_palette_size==6 and sizes.palette_size==3 and sizes.swatches_changed==4)
assert(sizes.palette_columns==6 and not sizes.pixels_changed)
assert(request("apply",id).applied == 2 and sprite.undoHistory.undoSteps == steps+1)
assert(#p == 3 and sprite.transparentColor == 2 and app.image:getPixel(0,0)==1)
verify(sprite,view)
app.undo()
assert(#p == 6 and app.image:getPixel(0,0)==5 and sprite.transparentColor == 2)
result,id,view = run([[
  stage.replace(app.cel,5,6)
  local p = sprite.palettes[1]
  local copy = Palette(p)
  copy:resize(7)
  copy:setColor(6,Color(255,205,0))
  stage.palette(p,copy)
]],nil,1)
assert(result.ok,result.error)
assert(request("apply",id).applied == 2 and #p == 7 and app.image:getPixel(0,0)==6)
verify(sprite,view)
app.undo()
assert(#p == 6 and app.image:getPixel(0,0)==5)
sprite:close()

-- The tilemap image stores tile IDs. Check the pixels in the tileset
-- itself for palette shrink and for direct writes after the preview.
sprite = Sprite(4,4,ColorMode.INDEXED)
sprite.gridBounds = Rectangle(0,0,2,2)
app.command.NewLayer{tilemap=true}
app.useTool{tool="pencil", color=5, layer=app.layer, tilesetMode=TilesetMode.STACK,
            points={Point(0,0)}}
local tile = app.layer.tileset:tile(1).image
assert(tile:getPixel(0,0)==5)
assert(not run(shrink).ok)
result,id = run("stage.palette(sprite.palettes[1],{[5]=Color(1,20,30)})")
assert(result.ok,result.error)
tile:drawPixel(0,0,1)
assert(not request("apply",id).ok)
result,id,view = run(shrink,nil,1)
assert(result.ok,result.error)
assert(request("apply",id).applied==1 and #sprite.palettes[1]==3)
verify(sprite,view)
app.undo()
assert(#sprite.palettes[1]==256)
sprite:close()

-- An RGB palette edit leaves the art unchanged. Inspect real swatches
-- independently of the canvas, including unused colors and new entries.
sprite = Sprite(8,8)
p = sprite.palettes[1]
p:resize(4)
p:setColor(1,Color(40,50,60))
app.image:drawPixel(0,0,rgb(1,2,3))
local folder = app.fs.joinPath(app.fs.userConfigPath,"agent-palette-"..tostring(Uuid()))
assert(app.fs.makeDirectory(folder))
local close
handle, close = newSession(folder)
result,id,view = handle(json.encode{
  op="run",render=true,view="palette",args={patch={["1"]=rgb(22,66,99,128)}},
  program="stage.palette(sprite.palettes[1],args.patch)"
})
assert(result.ok,result.error)
assert(result.palette_size==4 and result.palette_columns==4 and result.swatches_changed==1)
assert(not result.pixels_changed and result.preview_image)
local grid = Image{fromFile=result.preview_image}
assert(grid.width==65 and grid.height==8)
assert(grid:getPixel(8,0)==rgb(40,50,60) and grid:getPixel(41,0)==rgb(22,66,99,128))
assert(view.live:getPixel(9,1)==rgb(40,50,60) and view.preview:getPixel(9,1)==rgb(22,66,99,128))
assert(request("render",id,1).pixels_changed==0)
assert(not handle(json.encode{op="render",preview_id=id,view="palette",region="changes"}).ok)
assert(request("apply",id).applied==1 and p:getColor(1).rgbaPixel==rgb(22,66,99,128))
result = handle(json.encode{op="render",view="palette",max_size=16})
assert(result.ok and result.image and result.width==16 and result.height==4)
assert(not result.swatches_changed and not result.preview_id)
app.undo()
assert(p:getColor(1)==Color(40,50,60))
result,id,view = handle(json.encode{
  op="run",render=true,frame=2,view="palette",program="stage.newFrame()"
})
assert(result.ok,result.error)
assert(result.live_palette_size==0 and result.palette_size==4 and result.swatches_changed==4)
assert(view.live:isEmpty() and view.preview:getPixel(8,0)==rgb(40,50,60))
assert(request("discard",id).ok)
close()
assert(app.fs.removeDirectory(folder))
sprite:close()
