-- Expand export axes locally. Only metadata survives each encoding.
local inventory = require "inventory"
local render = require "render"
local batch = {}
local variants = {original=true,flipX=true,flipY=true,flipXY=true}

local function array(value,key)
  assert(type(value) == "userdata" and tostring(value):sub(1,1) == "[" and #value > 0,
         "Expected a nonempty array of "..key)
  return value
end

local function selectItems(items,selection,key)
  local selected,seen = {},{}
  if selection == true then
    for _,item in ipairs(items) do
      if not item.isGroup then selected[#selected+1] = item end
    end
    assert(#selected > 0,"No matching "..key)
    return selected
  end
  local list = array(selection,key)
  for i=1,#list do
    local ref,match = list[i]
    for _,item in ipairs(items) do
      if item.name == ref or item.index == ref then
        assert(not match,"Ambiguous export name in "..key)
        match = item
      end
    end
    assert(match and not seen[match],"Unknown or repeated export item in "..key)
    seen[match] = true
    selected[#selected+1] = match
  end
  return selected
end

local function tags(sprite,request)
  if request.tags == nil then return {{name=request.tag}} end
  assert(request.from == nil and request.to == nil and request.tag == nil,
         "Choose tags, a single tag or a frame range")
  local items = {}
  for i,tag in ipairs(sprite.tags) do
    items[i] = {index=i,name=tag.name,first=tag.fromFrame.frameNumber,
                last=tag.toFrame.frameNumber,direction=tag.aniDir}
  end
  return selectItems(items,request.tags,"tags")
end

local function layers(sprite,selection)
  if selection == nil then return {{}} end
  local items = {}
  inventory.layers(sprite,function(layer,index)
    items[index] = {layer=layer,index=index,name=layer.name,isGroup=layer.isGroup}
  end)
  return selectItems(items,selection,"layers")
end

local function directions(selection)
  if selection == nil then return {"original"} end
  local list = array(selection,"variants")
  local result,seen = {},{}
  for i=1,#list do
    local variant = list[i]
    assert(variants[variant] and not seen[variant],"Unknown or repeated export variant")
    seen[variant],result[i] = true,variant
  end
  return result
end

-- Names may contain path separators, reserved characters or duplicates.
-- Preserve the original labels in the manifest and number every file.
local function stem(index,layer,tag,variant)
  local parts = {string.format("%03d",index)}
  local function label(name)
    if not name then return end
    local safe = name:gsub("[^a-zA-Z0-9_-]+","_"):sub(1,48)
    if safe ~= "" then parts[#parts+1] = safe end
  end
  label(layer.name)
  label(tag.name)
  label(variant)
  return table.concat(parts,"-")
end

function batch.encode(sprite,request,write)
  local clips = tags(sprite,request)
  local targets = layers(sprite,request.layers)
  local forms = directions(request.variants)
  assert(#clips*#targets*#forms <= 256,"Export exceeds 256 assets")
  local assets,frames = {},0
  for _,target in ipairs(targets) do
    local restore = render.isolate(sprite,target.layer,true)
    for _,clip in ipairs(clips) do
      for _,variant in ipairs(forms) do
        local name = stem(#assets+1,target,clip,variant)
        local item = write(name,clip,variant)
        item.layer,item.layer_index = target.name,target.index
        item.tag,item.tag_index,item.variant = clip.name,clip.index,variant
        assets[#assets+1] = item
        frames = frames+item.frames
      end
    end
    restore()
  end
  return assets,frames
end

return batch
