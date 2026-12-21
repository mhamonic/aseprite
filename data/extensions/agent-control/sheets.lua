-- Slice once during run. Existing structural helpers freeze each cel and
-- replay it without consulting the source file, image or options again.
local render = require "render"
local fs = app.fs
local sheets = {}
local imageType = getmetatable(Image(1,1))
local maxPixels = 33554432

local function integer(value,default,min,max,key)
  if value == nil then value = default end
  assert(type(value) == "number" and math.tointeger(value) == value and
         value >= min and value <= max,"Invalid sheet "..key)
  return math.tointeger(value)
end

local function png(path,sprite)
  assert(sprite.colorMode == ColorMode.RGB,"Import a PNG into an RGB sprite")
  local file = assert(io.open(path,"rb"))
  local header = file:read(24)
  file:close()
  assert(header and #header == 24 and header:sub(1,8) == "\x89PNG\r\n\x1a\n" and
         header:sub(13,16) == "IHDR","Expected a PNG sheet")
  local w,h = string.unpack(">I4I4",header,17)
  assert(w > 0 and h > 0 and w <= 65535 and h <= 65535 and 1.0*w*h <= maxPixels,
         "Invalid or oversized PNG sheet")
  -- Render through the file's own palette and transparency settings.
  return render.temporary(function()
    return assert(Sprite{fromFile=path,oneFrame=true},"Could not load PNG sheet")
  end,function(source)
    assert(source.width == w and source.height == h,"Sheet size changed while loading")
    return render.composite(source,1)
  end)
end

local directions = {forward=AniDir.FORWARD,reverse=AniDir.REVERSE,
                    pingpong=AniDir.PING_PONG,pingpong_reverse=AniDir.PING_PONG_REVERSE}

local function readTags(list,count)
  local tags = {}
  if list == nil then return tags end
  assert(type(list) == "userdata" and tostring(list):sub(1,1) == "[","Expected a frameTags array")
  for i=1,#list do
    local item = list[i]
    local first = integer(item.from,nil,0,count-1,"tag start")
    local last = integer(item.to,nil,first,count-1,"tag end")
    local options = {aniDir=assert(directions[item.direction],"Unknown sheet tag direction"),
                     data=item.data}
    if item["repeat"] ~= nil then
      options.repeats = integer(tonumber(item["repeat"]),nil,0,65535,"tag repeats")
    end
    if item.color ~= nil then
      local hex = item.color
      assert(type(hex) == "string" and #hex == 9 and hex:match("^#%x+$"),"Invalid sheet tag color")
      options.color = Color(tonumber(hex:sub(2,3),16),tonumber(hex:sub(4,5),16),
                            tonumber(hex:sub(6,7),16),tonumber(hex:sub(8,9),16))
    end
    tags[i] = {name=item.name,first=first+1,last=last+1,options=options}
  end
  return tags
end

-- Aseprite JSON arrays preserve timeline order, including empty and
-- duplicate frames. The texture must be a sibling of the metadata file.
local function atlas(path,sprite)
  local file = assert(io.open(path,"rb"))
  local limit = 16*1024*1024
  local text = file:read(limit+1)
  file:close()
  assert(text and #text <= limit and not text:find("%z"),"Invalid or oversized sheet metadata")
  local info = json.decode(text)
  local meta,list = info.meta,info.frames
  assert(type(list) == "userdata" and #list >= 1 and #list <= 65535 and list[1],
         "Expected an Aseprite JSON array of frames")
  local filename = meta.image
  assert(type(filename) == "string" and not filename:find("[/\\:%z]") and
         fs.fileExtension(filename):lower() == "png","Expected a sibling PNG file name")
  local image = png(fs.joinPath(fs.filePath(path),filename),sprite)
  assert(meta.size.w == image.width and meta.size.h == image.height,"Sheet size differs from JSON")
  local frames,pixels = {},0.0
  for i=1,#list do
    local item = list[i]
    assert(item.rotated == false,"Rotated sheet frames are unsupported")
    local r,offset,size = item.frame,item.spriteSourceSize,item.sourceSize
    local w = integer(r.w,nil,1,image.width,"frame width")
    local h = integer(r.h,nil,1,image.height,"frame height")
    local x = integer(r.x,nil,0,image.width-w,"frame x")
    local y = integer(r.y,nil,0,image.height-h,"frame y")
    local sw = integer(size.w,nil,w,sprite.width,"source width")
    local sh = integer(size.h,nil,h,sprite.height,"source height")
    assert(offset.w == w and offset.h == h,"Invalid sheet crop size")
    local dx = integer(offset.x,nil,0,sw-w,"crop x")
    local dy = integer(offset.y,nil,0,sh-h,"crop y")
    pixels = pixels+w*h
    assert(pixels <= maxPixels,"Sheet import too large")
    frames[i] = {rect=Rectangle(x,y,w,h),position=Point(dx,dy),
                 ms=integer(item.duration,nil,1,65535,"duration")}
  end
  return image,frames,readTags(meta.frameTags,#frames)
end

local gridFields = {width=true,height=true,x=true,y=true,padding=true,columns=true,
                    rows=true,count=true,order=true,tag=true,tags=true}
local function grid(image,sprite,options)
  local w = integer(options.width,sprite.width,1,sprite.width,"width")
  local h = integer(options.height,sprite.height,1,sprite.height,"height")
  local x = integer(options.x,0,0,image.width-w,"x")
  local y = integer(options.y,0,0,image.height-h,"y")
  local gap = integer(options.padding,0,0,65535,"padding")
  local across = 1+(image.width-x-w)//(w+gap)
  local down = 1+(image.height-y-h)//(h+gap)
  local columns = integer(options.columns,across,1,across,"columns")
  local rows = integer(options.rows,down,1,down,"rows")
  local total = 1.0*columns*rows
  local count = integer(options.count,total,1,math.min(65535,total),"count")
  assert(1.0*count*w*h <= maxPixels,"Sheet import too large")
  assert(options.order == nil or options.order == "rows" or options.order == "columns",
         "Expected rows or columns")
  local vertical = options.order == "columns"
  local length = vertical and rows or columns
  local frames,tags = {},{}
  for i=0,count-1 do
    local col,row = i%length,i//length
    if vertical then col,row = row,col end
    frames[i+1] = {rect=Rectangle(x+col*(w+gap),y+row*(h+gap),w,h)}
  end
  if options.tag ~= nil then
    assert(options.tags == nil,"Choose tag or tags")
    tags[1] = {name=options.tag,first=1,last=count}
  elseif options.tags ~= nil then
    local names = options.tags
    assert((type(names) == "table" or type(names) == "userdata") and
           #names == math.ceil(count/length),"Expected one tag name per imported row or column")
    for i=1,#names do
      tags[i] = {name=names[i],first=(i-1)*length+1,last=math.min(i*length,count)}
    end
  end
  return frames,tags
end

local function prepare(sprite,options)
  assert(type(options) == "table" or
         (type(options) == "userdata" and tostring(options):sub(1,1) == "{"),
         "Expected sheet options")
  local path,image = options.file,options.image
  assert((path == nil) ~= (image == nil),"Choose a sheet file or image")
  local metadata = false
  if path ~= nil then
    assert(type(path) == "string" and not path:find("%z"),"Invalid sheet file")
    local extension = fs.fileExtension(path):lower()
    assert(extension == "png" or extension == "json","Expected a PNG or JSON path")
    metadata = extension == "json"
  end
  for key in pairs(options) do
    assert(key == "name" or key == "file" or key == "image" or key == "start" or
           key == "ms" or (not metadata and gridFields[key]),"Unknown sheet option "..tostring(key))
  end
  if metadata then return atlas(path,sprite) end
  if path ~= nil then
    image = png(path,sprite)
  else
    assert(getmetatable(image) == imageType and image.colorMode == sprite.colorMode and
           image.spec.transparentColor == sprite.spec.transparentColor,
           "Sheet image mode and transparent color must match the sprite")
  end
  local frames,tags = grid(image,sprite,options)
  return image,frames,tags
end

function sheets.install(stage,plan,queue,running)
  function stage.importSheet(options)
    assert(running(),"Preview finished")
    local image,frames,tags = prepare(plan.sprite,options)
    local previous = plan.frames or #plan.sprite.frames
    local first = integer(options.start,1,1,previous+1,"start")
    local last = first+#frames-1
    assert(last <= 65535,"Sheet exceeds the .aseprite frame limit")
    if last > previous and plan.sprite.backgroundLayer then
      assert(1.0*(last-previous)*plan.sprite.width*plan.sprite.height <= maxPixels,
             "Sheet import would create too many background pixels")
    end
    local name = options.name
    if name == nil then name = options.file and fs.fileTitle(options.file) or "Imported" end
    local layer = stage.newLayer(name)
    if last > previous then
      for i=previous+1,last do stage.newFrame() end
      -- Aseprite can extend tags ending at the old last frame. Keep the
      -- existing animation ranges intact before creating any imported tags.
      queue(function(sprite)
        for _,tag in ipairs(sprite.tags) do
          if tag.toFrame.frameNumber > previous then tag.toFrame = previous end
        end
        return false
      end)
    end
    for i,item in ipairs(frames) do
      local index = first+i-1
      stage.newCel(layer,index,Image(image,item.rect),item.position)
      local ms = options.ms
      if ms == nil then ms = item.ms end
      if ms == nil and index > previous then ms = 100 end
      if ms ~= nil then stage.duration(index,ms) end
    end
    for _,tag in ipairs(tags) do
      stage.newTag(tag.name,first+tag.first-1,first+tag.last-1,tag.options)
    end
    plan.tilemaps = true
    plan.importFrames = (plan.importFrames or 0)+#frames
    plan.importTags = (plan.importTags or 0)+#tags
    return first,last,layer
  end
end

function sheets.summary(plan)
  return "Import "..plan.importFrames..(plan.importFrames == 1 and " frame, " or " frames, ")..
         plan.importTags..(plan.importTags == 1 and " tag" or " tags")
end

return sheets
