-- This file is released under the terms of the MIT license.
-- Read LICENSE.txt for more information.

-- Benchmark-only named operations. Each preview uses the real session so
-- validation, preview IDs, Apply and Undo are identical in all three cases.
local dir = "../data/extensions/agent-control/"
local oldPath = package.path
package.path = dir .. "?.lua;" .. oldPath
local newSession = dofile(dir .. "session.lua")
package.path = oldPath

local layers = {
  name="layers", summary="Renamed ", operation="prefix_layers", args={prefix="Walk "},
  program=[[local n=0
for _,layer in ipairs(sprite.layers) do
  if layer.name:sub(1,#args.prefix)~=args.prefix then
    stage.layer(layer,{name=args.prefix..layer.name})
    n=n+1
  end
end
return "Renamed "..n]]
}

function layers.setup(size)
  local sprite = Sprite(8, 8)
  for i=1,size do
    local layer = i == 1 and sprite.layers[1] or sprite:newLayer()
    layer.name = (i % 4 == 0 and "Walk " or "") .. "Part " .. i
  end
  return sprite, size - size // 4
end

function layers.check(sprite, size, applied)
  assert(#sprite.layers == size)
  for i,layer in ipairs(sprite.layers) do
    local prefix = (applied or i % 4 == 0) and "Walk " or ""
    assert(layer.name == prefix .. "Part " .. i)
  end
end

function layers.batch(sprite, record, preview)
  local names = {}
  for i,layer in ipairs(sprite.layers) do names[i] = layer.name end
  local reply = record({op="list_layer_names"}, {ok=true, names=names})
  local updated = {}
  for i,name in ipairs(reply.names) do
    updated[i] = name:sub(1,5) == "Walk " and name or "Walk " .. name
  end
  return preview({op="set_layer_names", args={names=updated}}, [[
    local n=0
    for i,name in ipairs(args.names) do
      local layer=sprite.layers[i]
      if name~=layer.name then
        stage.layer(layer,{name=name})
        n=n+1
      end
    end
    return "Renamed "..n
  ]])
end

-- Replace each cel's most frequent nontransparent palette index. The
-- fixtures have a unique winner, two accent colors and a transparent row.
local frames = {
  name="frames", summary="Recolored ", operation="replace_dominant_index", args={to=32},
  program=[[for _,cel in ipairs(sprite.cels) do
  local copy=cel.image:clone()
  local counts,best,n={},nil,0
  for p in copy:pixels() do
    local i=p()
    if i~=0 then
      counts[i]=(counts[i] or 0)+1
      if counts[i]>n then best,n=i,counts[i] end
    end
  end
  for p in copy:pixels() do
    if p()==best then p(args.to) end
  end
  stage.image(cel,copy)
end
return "Recolored "..#sprite.cels]]
}

local function pixel(frame, y, applied)
  if y < 5 then return applied and 32 or (frame-1)%16+1 end
  if y == 7 then return 0 end
  return y+12
end

if app.params.color_helpers == "true" then
  frames.program = [[for _,cel in ipairs(sprite.cels) do
  local _,best=stage.histogram(cel)
  stage.replace(cel,best,args.to)
end
return "Recolored "..#sprite.cels]]
end

function frames.setup(size)
  local sprite = Sprite(8, 8, ColorMode.INDEXED)
  for i=1,size do
    if i > 1 then sprite:newFrame() end
    for p in sprite.layers[1]:cel(i).image:pixels() do p(pixel(i, p.y, false)) end
  end
  return sprite, size
end

function frames.check(sprite, size, applied)
  assert(#sprite.frames == size and #sprite.cels == size)
  for _,cel in ipairs(sprite.cels) do
    for p in cel.image:pixels() do
      assert(p() == pixel(cel.frameNumber, p.y, applied))
    end
  end
end

function frames.batch(sprite, record, preview)
  -- Return sparse histograms in frame order, never the full pixel arrays.
  local histograms = {}
  for _,cel in ipairs(sprite.cels) do
    local counts = {}
    for p in cel.image:pixels() do
      local key = tostring(p())
      if key ~= "0" then counts[key] = (counts[key] or 0) + 1 end
    end
    histograms[cel.frameNumber] = counts
  end
  local reply = record({op="frame_histograms"}, {ok=true, counts=histograms})
  local sources = {}
  for i,counts in ipairs(reply.counts) do
    local best = 0
    for index,n in pairs(counts) do
      if n > best then sources[i], best = tonumber(index), n end
    end
  end
  return preview({op="replace_indices", args={from=sources, to=frames.args.to}}, [[
    for _,cel in ipairs(sprite.cels) do
      local copy=cel.image:clone()
      local from=args.from[cel.frameNumber]
      for p in copy:pixels() do
        if p()==from then p(args.to) end
      end
      stage.image(cel,copy)
    end
    return "Recolored "..#sprite.cels
  ]])
end

local function benchmark(task, size)
  local sprite, changes = task.setup(size)
  local steps = sprite.undoHistory.undoSteps
  local traces = {}
  for _,method in ipairs{"lua", "batch", "dedicated"} do
    local handle, close = newSession()
    local calls = {}
    traces[method] = calls
    local function record(request, reply)
      assert(reply.ok, reply.error)
      calls[#calls+1] = {request=request, reply=reply}
      -- Use only the information available to a client after serialization.
      return json.decode(json.encode(reply))
    end
    local function preview(request, implementation)
      -- A named tool's implementation is installed host-side. Only the
      -- Lua method transmits the program as part of the request.
      local run = {op="run", program=implementation or request.program, args=request.args}
      return record(request, handle(json.encode(run)))
    end

    local result
    if method == "lua" then
      result = preview{op="run", program=task.program, args=task.args}
    elseif method == "batch" then
      result = task.batch(sprite, record, preview)
    else
      result = preview({op=task.operation, args=task.args}, task.program)
    end
    assert(result.changes == changes and result.summary == task.summary .. changes)
    assert(sprite.undoHistory.undoSteps == steps)
    task.check(sprite, size, false)
    local apply = {op="apply", preview_id=assert(result.preview_id)}
    local applied = record(apply, handle(json.encode(apply)))
    assert(applied.applied == changes and sprite.undoHistory.undoSteps == steps+1)
    task.check(sprite, size, true)
    app.undo()
    assert(sprite.undoHistory.undoSteps == steps)
    task.check(sprite, size, false)
    close()
  end
  sprite:close()
  if app.params.sizes then
    print(json.encode{task=task.name, size=size, changes=changes, traces=traces})
  end
end

for size in (app.params.sizes or "1,8"):gmatch("%d+") do
  benchmark(layers, tonumber(size))
  benchmark(frames, tonumber(size))
end
