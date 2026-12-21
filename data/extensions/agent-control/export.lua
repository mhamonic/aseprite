-- Export detached composites. The native encoders can switch documents
-- and write files, but never receive the live sprite or the pending plan.
local render = require "render"
local animation = require "animation"
local timing = require "timing"
local batch = require "batch"
local fs = app.fs
local fields = {
  op=true, preview_id=true, name=true, directory=true, format=true,
  tags=true, layers=true, variants=true,
  tag=true, from=true, to=true, columns=true, padding=true, scale=true
}

local function integer(value, default, min, max, key)
  if value == nil then return default end
  assert(type(value) == "number" and math.tointeger(value) == value and
         value >= min and value <= max, "Invalid export " .. key)
  return math.tointeger(value)
end

local function capture(sprite, request, sheet, tag, variant)
  local first, last, direction
  if tag and tag.index then
    first,last,direction = tag.first,tag.last,tag.direction
  else
    first,last,direction = animation.range(sprite, request)
  end
  local count = last-first+1
  local scale = integer(request.scale, 1, 1, 65535, "scale")
  local w, h = sprite.width*scale, sprite.height*scale
  local clip = {frames={}, tags={}, direction=direction, w=w, h=h}
  local pixels = 1.0*w*h*count
  if sheet then
    local columns = integer(request.columns, math.ceil(math.sqrt(count)), 1, count, "columns")
    local rows = math.ceil(count/columns)
    local padding = integer(request.padding, 0, 0, 100, "padding")
    clip.columns, clip.padding = columns, padding
    clip.width = columns*w + (columns-1)*padding
    clip.height = rows*h + (rows-1)*padding
    pixels = 1.0*clip.width*clip.height
    for _, tag in ipairs(sprite.tags) do
      local a, b = tag.fromFrame.frameNumber, tag.toFrame.frameNumber
      if a >= first and b <= last then
        table.insert(clip.tags, {first=a-first+1, last=b-first+1, name=tag.name,
                                 direction=tag.aniDir, repeats=tag.repeats,
                                 color=tag.color, data=tag.data})
      end
    end
  end
  -- Check the scaled dimensions before allocating even the first image.
  assert(w <= 65535 and h <= 65535 and pixels <= 33554432,
         "Export too large. Reduce scale, padding or frame range")
  for i=first,last do
    local image = render.composite(sprite, i)
    if variant == "flipX" or variant == "flipXY" then image:flip(FlipType.HORIZONTAL) end
    if variant == "flipY" or variant == "flipXY" then image:flip(FlipType.VERTICAL) end
    if scale > 1 then image:resize(w, h) end
    table.insert(clip.frames, {image=image, ms=render.duration(sprite, i)})
  end
  return clip
end

-- The GIF encoder consults these options even with ui=false. Limit the
-- override to this command and restore it before checking the result.
local function saveGif(path, direction)
  local prefs = app.preferences.gif
  local alert, loop = prefs.show_alert, prefs.loop
  local ok, saved = pcall(function()
    prefs.show_alert, prefs.loop = false, true
    return app.command.SaveFileCopyAs{ui=false, recent=false, filename=path, aniDir=direction}
  end)
  prefs.show_alert, prefs.loop = alert, loop
  if not ok then error(saved, 0) end
  assert(saved, "GIF export cancelled")
end

local function encode(sprite, clip, paths)
  local layer = sprite.layers[1]
  for i, frame in ipairs(clip.frames) do
    if i == 1 then
      layer:cel(1).image = frame.image
    else
      sprite:newEmptyFrame()
      sprite:newCel(layer, i, frame.image)
    end
    -- Use GIF-compatible delays on the scratch document to avoid
    -- Aseprite's format warning. Keep the original timings for JSON.
    local ms = paths.gif and math.max(20, frame.ms//10*10) or frame.ms
    timing.set(sprite.frames[i],ms)
  end
  if paths.gif then saveGif(paths.gif, clip.direction) end
  if paths.sheet then
    if paths.gif then
      for i, frame in ipairs(clip.frames) do
        timing.set(sprite.frames[i],frame.ms)
      end
    end
    for _, item in ipairs(clip.tags) do
      local tag = sprite:newTag(item.first, item.last)
      tag.name, tag.aniDir, tag.repeats = item.name, item.direction, item.repeats
      tag.color, tag.data = item.color, item.data
    end
    assert(app.command.ExportSpriteSheet{
      ui=false, recent=false, askOverwrite=false, openGenerated=false,
      type=SpriteSheetType.ROWS, columns=clip.columns, shapePadding=clip.padding,
      textureFilename=paths.sheet, dataFilename=paths.data,
      dataFormat=SpriteSheetDataFormat.JSON_ARRAY, filenameFormat="{frame1}",
      listTags=true, listLayers=false, listSlices=false,
      ignoreEmpty=false, mergeDuplicates=false
    }, "Sprite sheet export cancelled")
  end
end

local function available(target)
  assert(not fs.isFile(target) and not fs.isDirectory(target), "Export destination already exists")
end

-- Native commands may return even if the encoder failed during a write.
-- Check both ends of each file without loading the images back into RAM.
local function checkImage(path, header, trailer)
  local file = assert(io.open(path, "rb"))
  local complete = file:read(#header) == header and file:seek("end", -#trailer) and
                   file:read(#trailer) == trailer
  file:close()
  assert(complete, "Incomplete export file " .. fs.fileName(path))
end

local function verify(paths, clip)
  local reply = {frames=#clip.frames}
  for key, path in pairs(paths) do
    reply[key] = fs.fileName(path)
  end
  if paths.sheet then
    checkImage(paths.sheet, "\x89PNG\r\n\x1a\n", "IEND\xae\x42\x60\x82")
    local file = assert(io.open(paths.data, "rb"))
    local text = file:read("a")
    file:close()
    local info = json.decode(text)
    assert(#info.frames == reply.frames and info.meta.image == reply.sheet and
           info.meta.size.w == clip.width and info.meta.size.h == clip.height,
           "Unexpected sprite sheet layout")
    reply.width, reply.height = clip.width, clip.height
  end
  if paths.gif then
    checkImage(paths.gif, "GIF8", "\x3b")
    local bounce = clip.direction == AniDir.PING_PONG or clip.direction == AniDir.PING_PONG_REVERSE
    reply.gif_frames = reply.frames + (bounce and math.max(0, reply.frames-2) or 0)
  end
  return reply
end

return function(request, directory, sprite, plan)
  for key in pairs(request) do assert(fields[key], "Unknown export option " .. key) end
  local name, format = request.name, request.format
  assert(type(name) == "string" and name ~= "" and utf8.len(name) and
         not name:find('[%c/\\:*?"<>|{}]') and not name:find("[. ]$"), "Invalid export name")
  assert(format == nil or format == "sheet" or format == "gif" or format == "both",
         "Expected export format sheet, gif or both")
  local sheet, gif = format ~= "gif", format == "gif" or format == "both"
  assert(sheet or (request.columns == nil and request.padding == nil),
         "Columns and padding require a sheet")
  if request.directory ~= nil then
    directory = request.directory
    assert(type(directory) == "string" and not directory:find("%z") and
           (directory:match("^/") or directory:match("^%a:[/\\]") or directory:match("^\\\\")),
           "Expected an absolute export directory")
  end
  assert(directory and fs.isDirectory(directory), "Export directory does not exist")
  local target = fs.joinPath(directory, name)
  available(target)
  local multiple = request.tags ~= nil or request.layers ~= nil or request.variants ~= nil

  -- Record paths before invoking native encoders, including the current
  -- asset in case a later file fails. Publish the whole folder at once.
  local temp = fs.joinPath(directory, "agent-export-" .. tostring(Uuid()))
  local files = {}
  local function output(filename)
    local path = fs.joinPath(temp,filename)
    files[#files+1] = path
    return path
  end
  local function save(clip,stem)
    local paths = {}
    if sheet then
      paths.sheet = output(stem .. ".png")
      paths.data = output(stem .. ".json")
    end
    if gif then paths.gif = output(stem .. ".gif") end
    render.temporary(function() return Sprite(clip.w, clip.h, ColorMode.RGB) end,
                     function(copy) encode(copy, clip, paths) end)
    return verify(paths,clip)
  end
  local function encodeBatch(source)
    local assets,frames = batch.encode(source,request,function(stem,tag,variant)
      return save(capture(source,request,sheet,tag,variant),stem)
    end)
    local manifest = "manifest.json"
    local content = json.encode{assets=assets}
    local file = assert(io.open(output(manifest),"wb"))
    local written = file:write(content)
    assert(file:close() and written,"Could not write export manifest")
    return {assets=#assets,frames=frames,manifest=manifest}
  end
  assert(fs.makeDirectory(temp), "Could not create export folder")
  local ok, result = pcall(function()
    local reply
    if not multiple then
      local clip = render.inspect(sprite,plan,function(source) return capture(source,request,sheet) end)
      reply = save(clip,name)
    elseif request.layers ~= nil and not plan then
      reply = render.temporary(function() return Sprite(sprite) end,encodeBatch)
    else
      reply = render.inspect(sprite,plan,encodeBatch)
    end
    reply.ok,reply.directory,reply.preview_id = true,target,request.preview_id
    available(target)
    assert(os.rename(temp, target))
    return reply
  end)
  if not ok then
    for _, path in ipairs(files) do
      if fs.isFile(path) then pcall(function() os.remove(path) end) end
    end
    pcall(function() fs.removeDirectory(temp) end)
    error(result, 0)
  end
  return result
end
