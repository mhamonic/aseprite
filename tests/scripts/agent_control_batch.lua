-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath

local fs=app.fs
local folder=fs.joinPath(fs.userConfigPath,"batch-"..tostring(Uuid()))
assert(fs.makeDirectory(folder))
local session,close=newSession(folder)
local function export(options)
  options.op,options.name="export",options.name or "Game"
  return session(json.encode(options))
end
local function read(result,file)
  local input=assert(io.open(fs.joinPath(result.directory,file),"rb"))
  local text=assert(input:read("a"))
  input:close()
  return json.decode(text)
end
local function assets(result)
  assert(result.ok,result.error)
  assert(result.manifest=="manifest.json" and not result.sheet)
  local items=read(result,result.manifest).assets
  assert(#items==result.assets)
  return items
end
local function remove(result)
  for _,file in ipairs(fs.listFiles(result.directory)) do
    assert(os.remove(fs.joinPath(result.directory,file)))
  end
  assert(fs.removeDirectory(result.directory))
end

local sprite=Sprite(4,3)
local ink=app.layer
ink.name="Ink"
local group=sprite:newGroup()
group.name="Player"
ink.parent=group
local hat=sprite:newLayer()
hat.name="Hat"
local red,blue=0xff0000ff,0xffff0000
ink:cel(1).image:drawPixel(0,0,red)
sprite:newCel(hat,1).image:drawPixel(2,1,blue)
hat.isVisible=false
sprite:newFrame()
sprite:newFrame()
local walk=sprite:newTag(1,2)
walk.name="../Walk"
walk.aniDir=AniDir.REVERSE
local wait=sprite:newTag(3,3)
wait.name="Idle"
app.frame=2
app.layer=ink
local steps=sprite.undoHistory.undoSteps
local result=export{tags=true,layers={"Player","Hat"},variants={"original","flipX"},format="both"}
local items=assets(result)
assert(result.assets==8 and result.frames==12 and #fs.listFiles(result.directory)==25)
local seen={}
for i=1,#items do
  local item=items[i]
  assert(not item.sheet:find("/",1,true) and not seen[item.sheet])
  seen[item.sheet]=true
  assert(fs.isFile(fs.joinPath(result.directory,item.gif)))
  assert(item.frames==(item.tag=="Idle" and 1 or 2))
  local info=read(result,item.data)
  assert(info.meta.image==item.sheet and #info.frames==item.frames)
  if item.tag=="../Walk" then assert(info.meta.frameTags[1].direction=="reverse") end
  local png=Image{fromFile=fs.joinPath(result.directory,item.sheet)}
  local flip=item.variant=="flipX"
  local player=item.layer=="Player"
  assert(png:getPixel(flip and 3 or 0,0)==(player and red or 0))
  assert(png:getPixel(flip and 1 or 2,1)==(player and 0 or blue))
end
assert(not export{tags=true}.ok and #assets(result)==8)
remove(result)
result=export{variants={"original","flipX"},from=1,to=1,scale=2}
items=assets(result)
assert(#items==2 and not items[1].layer and not items[1].tag)
assert(Image{fromFile=fs.joinPath(result.directory,items[2].sheet)}:getPixel(7,0)==red)
remove(result)
assert(app.sprite==sprite and app.frame.frameNumber==2 and app.layer==ink and #app.sprites==1)
assert(sprite.undoHistory.undoSteps==steps and not hat.isVisible and ink.isVisible)

-- The preview can rename a layer, add a tag and change its image.
local reply,id=session(json.encode{op="run",program=[[
  stage.layer(app.layer,{name="Lines"})
  stage.replace(app.cel,0xff0000ff,0xffff0000)
  stage.newTag("Pose",2,2)
]]})
assert(reply.ok,reply.error)
result=export{preview_id=id,tags={"Pose"},layers={"Lines"},variants={"flipXY","flipY"}}
items=assets(result)
assert(#items==2 and result.preview_id==id)
for i=1,2 do
  local item=items[i]
  assert(item.layer=="Lines" and item.layer_index==2 and item.tag=="Pose")
  local png=Image{fromFile=fs.joinPath(result.directory,item.sheet)}
  assert(png:getPixel(i==1 and 3 or 0,2)==blue)
end
remove(result)
assert(ink.name=="Ink" and ink:cel(2).image:getPixel(0,0)==red and #sprite.tags==2)
ink:cel(2).image:clear()
assert(not export{preview_id=id,tags=true}.ok)

-- Cancel a later asset after its predecessor has been written.
local count=0
local listener=app.events:on("beforecommand",function(ev)
  if ev.name=="ExportSpriteSheet" then
    count=count+1
    if count==2 then ev.stopPropagation() end
  end
end)
local failed=export{layers=true,to=1}
app.events:off(listener)
assert(count==2 and not failed.ok and #fs.listFiles(folder)==0)
assert(app.sprite==sprite and not hat.isVisible and #app.sprites==1)
for _,bad in ipairs{
  {tags=true,from=1},{tags=true,tag="Idle"},{tags=false},{tags={"?"}},
  {tags={"Idle","Idle"}},{layers={"Ink",2}},{layers={0}},{layers=false},
  {variants={"other"}},{variants={"flipX","flipX"}},{variants=true}
} do assert(not export(bad).ok) end
hat.name="Ink"
wait.name=walk.name
assert(not export{layers={"Ink"}}.ok and not export{tags={wait.name}}.ok)
result=export{tags={2},layers={3},format="gif"}
items=assets(result)
assert(#items==1 and items[1].gif and items[1].tag_index==2 and not items[1].sheet)
remove(result)
for i=1,31 do sprite:newTag(1,1) end
failed=export{tags=true,layers=true,variants={"original","flipX","flipY","flipXY"}}
assert(not failed.ok and failed.error:find("256"))
assert(#fs.listFiles(folder)==0)
sprite:close()
close()
assert(fs.removeDirectory(folder))
