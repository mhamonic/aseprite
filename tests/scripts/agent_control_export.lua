-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local fs = app.fs
local folder = fs.joinPath(fs.userConfigPath,"exports-"..tostring(Uuid()))
assert(fs.makeDirectory(folder))
local handle,close = newSession(folder)
local function request(req)
  return handle(json.encode(req))
end

local function path(result,key)
  return fs.joinPath(result.directory, result[key])
end

local function metadata(result)
  local f = assert(io.open(path(result,"data"),"rb"))
  local text = assert(f:read("a"))
  f:close()
  return json.decode(text)
end

local function remove(result)
  for _,key in ipairs{"sheet","data","gif"} do
    if result[key] then assert(os.remove(path(result,key))) end
  end
  assert(fs.removeDirectory(result.directory))
end

-- Export a grid without changing the editor. Keep blank frames and
-- duplicate exposures. JSON uses zero-based texture and tag coordinates.
local sprite = Sprite(4,3)
local layer = app.layer
local rgb = app.pixelColor.rgba
local red,blue = rgb(255,0,0),rgb(0,0,255)
app.image:drawPixel(1,0,red)
sprite:newEmptyFrame()
sprite:newEmptyFrame()
sprite:newCel(layer,3).image:drawPixel(2,1,blue)
sprite:newFrame()
for i=1,4 do sprite.frames[i].duration=i*0.05 end
local tag = sprite:newTag(2,4)
tag.name="Dash"
tag.aniDir=AniDir.PING_PONG
tag.repeats=3
sprite.selection:select(1,1,2,1)
app.frame=3
local steps = sprite.undoHistory.undoSteps
local result = request{op="export",name="Walk",columns=2,padding=1}
assert(result.ok,result.error)
assert(result.frames==4 and result.width==9 and result.height==7 and not result.gif)
assert(result.directory==fs.joinPath(folder,"Walk"))
assert(result.sheet=="Walk.png" and result.data=="Walk.json")
local info = metadata(result)
assert(#info.frames==4 and info.meta.image=="Walk.png")
assert(info.meta.size.w==9 and info.meta.size.h==7 and info.meta.format=="RGBA8888")
local exported = info.meta.frameTags[1]
assert(exported.name=="Dash" and exported.from==1 and exported.to==3)
assert(exported.direction=="pingpong" and exported["repeat"]=="3")
local png = Image{fromFile=path(result,"sheet")}
assert(png.width==9 and png.height==7)
for i=1,4 do
  local entry = info.frames[i]
  local r = entry.frame
  assert(entry.duration==i*50 and not entry.trimmed and not entry.rotated)
  assert(r.x==(i-1)%2*5 and r.y==(i-1)//2*4 and r.w==4 and r.h==3)
  local actual = Image(4,3)
  actual:drawSprite(sprite,i)
  assert(actual:isEqual(Image(png,Rectangle(r.x,r.y,4,3))))
end
assert(app.sprite==sprite and app.layer==layer and app.frame.frameNumber==3)
assert(#app.sprites==1 and sprite.undoHistory.undoSteps==steps)
assert(sprite.selection.bounds==Rectangle(1,1,2,1))
assert(not request{op="export",name="Walk"}.ok and metadata(result).meta.size.w==9)
remove(result)

-- Sheets stay in timeline order. A GIF plays one cycle in tag order,
-- without extra copies of the turning frames or the tag repeat count.
local green = rgb(0,255,0)
layer:cel(4).image:drawPixel(1,2,green)
local destination = fs.joinPath(folder,"Game assets")
assert(fs.makeDirectory(destination))
local cycles = {
  {AniDir.PING_PONG, {2,3,4,3}},
  {AniDir.PING_PONG_REVERSE, {4,3,2,3}},
  {AniDir.FORWARD, {2,3,4}},
  {AniDir.REVERSE, {4,3,2}}
}
for i,cycle in ipairs(cycles) do
  tag.aniDir = cycle[1]
  local both = i==1
  local output = request{op="export",name="Dash "..i,tag="Dash",directory=destination,
                         format=both and "both" or "gif",scale=2}
  assert(output.ok,output.error)
  assert(path(output,"gif")==fs.joinPath(destination,"Dash "..i,"Dash "..i..".gif"))
  assert(output.frames==3 and output.gif_frames==#cycle[2])
  if both then
    assert(output.width==16 and output.height==12)
    local rebased = metadata(output).meta.frameTags[1]
    assert(rebased.from==0 and rebased.to==2 and rebased.name=="Dash")
    local sheet = Image{fromFile=path(output,"sheet")}
    assert(sheet:getPixel(12,2)==blue and sheet:getPixel(3,11)==green)
  else
    assert(not output.sheet and not output.data and not output.width)
  end
  assert(app.sprite==sprite and app.frame.frameNumber==3)
  local gif = Sprite{fromFile=path(output,"gif")}
  assert(gif.width==8 and gif.height==6 and #gif.frames==#cycle[2])
  for j,frame in ipairs(cycle[2]) do
    local expected = Image(4,3)
    expected:drawSprite(sprite,frame)
    expected:resize(8,6)
    local actual = Image(8,6)
    actual:drawSprite(gif,j)
    assert(actual:isEqual(expected),"Wrong GIF frame "..j.." for cycle "..i)
    assert(math.floor(gif.frames[j].duration*1000+0.5)==frame*50)
  end
  gif:close()
  app.sprite=sprite
  app.frame=3
  remove(output)
end
assert(fs.removeDirectory(destination))
assert(app.sprite==sprite and app.frame.frameNumber==3)


-- The native GIF encoder checks these preferences even with ui=false.
-- A cancellation must restore both settings and publish no files.
local prefs = app.preferences.gif
local oldAlert,oldLoop = prefs.show_alert,prefs.loop
prefs.show_alert,prefs.loop = true,false
local cancelled,automatic = false,false
local listener = app.events:on("beforecommand", function(ev)
  if ev.name=="SaveFileCopyAs" then
    cancelled = true
    automatic = not prefs.show_alert and prefs.loop and #app.sprite.tags==0
    ev.stopPropagation()
  end
end)
local failure = request{op="export",name="Cancelled",format="both"}
app.events:off(listener)
assert(cancelled and automatic and not failure.ok and #fs.listFiles(folder)==0)
assert(prefs.show_alert and not prefs.loop)
assert(app.sprite==sprite and #app.sprites==1 and app.frame.frameNumber==3)

-- A second encoder failure must also clean up the completed GIF.
listener = app.events:on("beforecommand", function(ev)
  if ev.name=="ExportSpriteSheet" then ev.stopPropagation() end
end)
failure = request{op="export",name="Incomplete",format="both"}
app.events:off(listener)
assert(not failure.ok and #fs.listFiles(folder)==0 and #app.sprites==1)

-- Keep precise timing in the JSON even for GIF-incompatible delays.
sprite.frames[1].duration=0.017
sprite.frames[2].duration=0.037
local timed = request{op="export",name="Timed",format="both",to=2}
assert(timed.ok,timed.error)
assert(prefs.show_alert and not prefs.loop)
prefs.show_alert,prefs.loop = oldAlert,oldLoop
local durations = metadata(timed).frames
assert(durations[1].duration==17 and durations[2].duration==37)
local gif = Sprite{fromFile=path(timed,"gif")}
assert(gif.frames[1].duration==0.02 and gif.frames[2].duration==0.03)
gif:close()
app.sprite=sprite
remove(timed)

-- A cropped timeline omits partial tags and honors the selected columns.
local subset = request{op="export",name="Part",from=1,to=3,columns=1}
assert(subset.ok,subset.error)
assert(subset.frames==3 and subset.width==4 and subset.height==9)
assert(#metadata(subset).meta.frameTags==0)
remove(subset)
local duplicate = sprite:newTag(1,1)
duplicate.name="Dash"
for _,options in ipairs{
  {name=""},{name=".."},{name="a/b"},{name="a\\b"},{name="x."},{name="x "},
  {name="{frame}"},{name=false},{directory="."},{directory=fs.joinPath(folder,"missing")},
  {tag="Dash"},{tag="Missing"},{tag="Dash",from=1},{from=3,to=2},{from=0},{to=5},
  {columns=0},{columns=5},{columns=1.5},{padding=101},{padding=-1},{format="jpg"},
  {format="gif",columns=1},{scale=0},{scale=1.2},{scale=50000},{scale="2"},
  {preview_id="missing"},{previewId="typo"}
} do
  options.op="export"
  if options.name==nil then options.name="Rejected" end
  assert(not request(options).ok,json.encode(options))
end
assert(not request{op="export"}.ok and #fs.listFiles(folder)==0)
sprite:close()
assert(not request{op="export",name="NoSprite"}.ok)


-- Export the same pending changes several ways. A live export ignores
-- the preview. Neither successful nor failed requests consume the ID.
sprite = Sprite(7,3)
layer = app.layer
app.image:drawPixel(1,1,red)
steps = sprite.undoHistory.undoSteps
local staged,id = request{op="run",program=[[
  local first,last=stage.tween(app.cel,{frames=3,dx=4,ms=80})
  stage.newTag("Fly",first,last,{aniDir=AniDir.REVERSE})
  return "Fly"
]]}
assert(staged.ok,staged.error)
local live,still = request{op="export",name="Live"}
assert(live.ok,live.error)
assert(live.frames==1 and not live.preview_id and still==id)
remove(live)
local proposed
proposed,still = request{op="export",preview_id=id,name="Fly",format="both",tag="Fly",columns=3}
assert(proposed.ok,proposed.error)
assert(still==id and proposed.preview_id==id and proposed.frames==3 and proposed.gif_frames==3)
assert(not request{op="export",preview_id=id,name="Fly"}.ok)
assert(sprite.undoHistory.undoSteps==steps and #sprite.frames==1 and #sprite.tags==0)
assert(app.layer==layer and app.image:getPixel(1,1)==red)
local strip = Image{fromFile=path(proposed,"sheet")}
local applied = request{op="apply",preview_id=id}
assert(applied.ok,applied.error)
assert(applied.applied==staged.changes and sprite.undoHistory.undoSteps==steps+1)
assert(not request{op="export",name="Expired",preview_id=id}.ok)
for i=1,3 do
  local frame = Image(7,3)
  frame:drawSprite(sprite,i)
  assert(frame:isEqual(Image(strip,Rectangle((i-1)*7,0,7,3))))
  assert(metadata(proposed).frames[i].duration==80)
end
app.undo()
app.frame=1
assert(#sprite.frames==1 and #sprite.tags==0 and app.image:getPixel(1,1)==red)
remove(proposed)

-- Target edits invalidate a staged export before any files are written.
staged,id = request{op="run",program="stage.draw(app.cel,function(d) d:pixel(0,0,0xffffffff) end)"}
assert(staged.ok,staged.error)
app.image:drawPixel(1,1,blue)
failure,still = request{op="export",name="Stale",preview_id=id}
assert(not failure.ok and still==id and #fs.listFiles(folder)==0)
assert(request{op="discard",preview_id=id}.ok)
sprite:close()

-- Composite indexed pixels with their palette, transparency and hidden
-- layers. Explicit exports outlive the mailbox's transient render files.
sprite = Sprite(3,2,ColorMode.INDEXED)
local palette = sprite.palettes[1]
palette:setColor(1,Color(255,0,0))
app.image:drawPixel(1,1,1)
local hidden = sprite:newLayer()
sprite:newCel(hidden,1).image:drawPixel(0,0,1)
hidden.isVisible=false
result = request{op="export",name="Icon",scale=3}
assert(result.ok,result.error)
assert(request{op="render"}.ok)
close()
assert(#fs.listFiles(folder)==1 and metadata(result).meta.image=="Icon.png")
local icon = Image{fromFile=path(result,"sheet")}
assert(icon.width==9 and icon.height==6 and icon:getPixel(0,0)==0 and icon:getPixel(5,4)==red)
remove(result)
assert(fs.removeDirectory(folder))
sprite:close()
