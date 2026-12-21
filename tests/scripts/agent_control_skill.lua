-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath
local handle = newSession()
local function request(input)
  return handle(json.encode(input))
end


-- Exercise the same example loaded on demand in both agent clients.
local folder="../.agents/skills/aseprite-control/"
local file=assert(io.open(folder.."references/artwork.md","r"))
local program=assert(file:read("a"):match("```lua%s+(.-)```"))
file:close()

local sprite=Sprite(32,32)
local before=sprite.undoHistory.undoSteps
local preview,id,view=request{op="run",program=program,render=true,max_size=192}
assert(preview.ok,preview.error)
assert(preview.changes==1 and preview.pixels_changed>0)
assert(app.cel.image:isEmpty() and sprite.undoHistory.undoSteps==before)
local review=request{op="render",view="compare",region="changes",max_size=256,preview_id=id}
assert(review.ok and review.pixels_changed==preview.pixels_changed)
assert(request{op="apply",preview_id=id}.applied==1)
assert(app.cel.image:isEqual(view.preview) and sprite.undoHistory.undoSteps==before+1)
app.undo()
assert(app.cel.image:isEmpty())
sprite:close()
