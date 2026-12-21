-- Use the same one-based layer numbers for inspection and batch export.
-- Visit groups before their children, in native stack order.
local inventory = {}
local directions = {
  [AniDir.FORWARD]="forward", [AniDir.REVERSE]="reverse",
  [AniDir.PING_PONG]="pingpong", [AniDir.PING_PONG_REVERSE]="pingpong_reverse"
}
local modes = {[ColorMode.RGB]="rgb",[ColorMode.GRAY]="gray",[ColorMode.INDEXED]="indexed"}

function inventory.layers(sprite,visit)
  local index = 0
  local function walk(parent,parentIndex)
    for _,layer in ipairs(parent.layers) do
      index = index+1
      visit(layer,index,parentIndex)
      if layer.isGroup then walk(layer,index) end
    end
  end
  walk(sprite)
end

function inventory.scan(sprite,first,last,limit,offset)
  local result = {mode=modes[sprite.colorMode], layers=0, groups=0, cels=0,
                  tags=0, palettes=0, linked_images=0, linked_cels=0, tilesets=#sprite.tilesets}
  local function sample(key,n,entry)
    if n <= offset or n > offset+limit then return end
    result.examples = result.examples or {}
    local rows = result.examples[key] or {}
    rows[#rows+1] = entry
    result.examples[key] = rows
  end

  inventory.layers(sprite,function(layer,index,parent)
    result.layers = index
    local count = 0
    if layer.isGroup then
      result.groups = result.groups+1
    else
      local images,ordered = {},{}
      for _,cel in ipairs(layer.cels) do
        local frame = cel.frameNumber
        if frame >= first and frame <= last then
          count = count+1
          local id = cel.image.id
          local item = images[id]
          if not item then
            item = {layer=index,first=frame,count=0}
            images[id] = item
            ordered[#ordered+1] = item
          end
          item.last,item.count = frame,item.count+1
        end
      end
      for _,item in ipairs(ordered) do
        if item.count > 1 then
          result.linked_images = result.linked_images+1
          result.linked_cels = result.linked_cels+item.count
          sample("links",result.linked_images,item)
        end
      end
    end
    result.cels = result.cels+count
    local kind = layer.isGroup and "group" or layer.isTilemap and "tilemap" or
                 layer.isReference and "reference" or layer.isBackground and "background" or "image"
    sample("layers",index,{index=index,parent=parent,name=layer.name,kind=kind,cels=count,
                           visible=layer.isVisible,editable=layer.isEditable})
  end)

  for i,tag in ipairs(sprite.tags) do
    local start,stop = tag.fromFrame.frameNumber,tag.toFrame.frameNumber
    if start <= last and stop >= first then
      result.tags = result.tags+1
      sample("tags",result.tags,{index=i,name=tag.name,from=start,to=stop,
                                 direction=directions[tag.aniDir],repeats=tag.repeats})
    end
  end
  local palettes = sprite.palettes
  for i=1,#palettes do
    local palette = palettes[i]
    if palette.frameNumber <= last and (i==#palettes or palettes[i+1].frameNumber > first) then
      result.palettes = result.palettes+1
      sample("palettes",result.palettes,{frame=palette.frameNumber,size=#palette})
    end
  end
  return result
end

return inventory
