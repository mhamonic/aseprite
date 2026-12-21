local animation = {}

-- Tag edits use the timeline produced by earlier staged commands.
local function tagName(name)
  assert(type(name) == "string" and utf8.len(name) and not name:find("%z"), "Invalid tag name")
  return name
end

local function options(patch, frame)
  assert(type(patch) == "table", "Expected tag options")
  local values = {}
  for key,value in pairs(patch) do
    if key == "aniDir" then
      assert(value == AniDir.FORWARD or value == AniDir.REVERSE or
             value == AniDir.PING_PONG or value == AniDir.PING_PONG_REVERSE,
             "Invalid tag direction")
    elseif key == "repeats" then
      assert(type(value) == "number" and math.tointeger(value) == value and
             value >= 0 and value <= 65535, "Expected tag repeats of 0..65535")
    elseif key == "data" then
      assert(type(value) == "string" and utf8.len(value) and not value:find("%z"),"Invalid tag data")
    elseif key == "color" then
      assert(type(value) == "userdata" and value.rgbaPixel, "Expected a tag color")
      value = Color(value.red, value.green, value.blue, value.alpha)
    elseif frame and key == "name" then
      value = tagName(value)
    elseif frame and (key == "fromFrame" or key == "toFrame") then
      value = frame(value)
    else
      error("Unsupported tag option")
    end
    values[key] = value
  end
  return values
end

local function update(tag, values)
  local changed = false
  if values.fromFrame or values.toFrame then
    local first = values.fromFrame or tag.fromFrame.frameNumber
    local last = values.toFrame or tag.toFrame.frameNumber
    assert(first <= last, "Tag range is reversed")
    -- Aseprite may adjust the other endpoint when the range moves.
    if tag.fromFrame.frameNumber ~= first then tag.fromFrame, changed = first, true end
    if tag.toFrame.frameNumber ~= last then tag.toFrame, changed = last, true end
  end
  for key,value in pairs(values) do
    if key ~= "fromFrame" and key ~= "toFrame" and tag[key] ~= value then
      tag[key], changed = value, true
    end
  end
  return changed
end

local function resolve(sprite, target)
  -- Deleting the last frame of a tag also deletes the native tag.
  for _,tag in ipairs(sprite.tags) do
    if tag == target then return tag end
  end
  error("Tag has already been deleted")
end

function animation.install(stage, source, queue, frame)
  local handles = {}
  local function key(tag)
    if handles[tag] then return tag end
    for i,current in ipairs(source.tags) do
      if current == tag then return i end
    end
    error("Expected a tag of the active sprite")
  end

  function stage.newTag(name, first, last, patch)
    name, first, last = tagName(name), frame(first), frame(last)
    assert(first <= last, "Tag range is reversed")
    local values = options(patch == nil and {} or patch)
    local handle = {}
    handles[handle] = true
    queue(function(sprite, _, tags)
      local tag = sprite:newTag(first, last)
      tags[handle] = tag
      tag.name = name
      update(tag, values)
    end)
    return handle
  end

  function stage.tag(tag, patch)
    local ref, values = key(tag), options(patch, frame)
    queue(function(sprite, _, tags)
      return update(resolve(sprite, tags[ref]), values)
    end)
  end

  function stage.deleteTag(tag)
    local ref = key(tag)
    queue(function(sprite, _, tags)
      sprite:deleteTag(resolve(sprite, tags[ref]))
      tags[ref] = nil
    end)
  end
end

-- Export and inspection use the same inclusive range in timeline order.
function animation.range(sprite, request)
  if request.tag ~= nil then
    assert(request.from == nil and request.to == nil, "Choose a tag or a frame range")
    local match
    for _, tag in ipairs(sprite.tags) do
      if tag.name == request.tag then
        assert(not match, "Ambiguous tag")
        match = tag
      end
    end
    assert(match, "Unknown tag")
    return match.fromFrame.frameNumber, match.toFrame.frameNumber, match.aniDir
  end
  local count = #sprite.frames
  local first,last = request.from,request.to
  if first == nil then first = 1 end
  if last == nil then last = count end
  assert(type(first) == "number" and math.tointeger(first) == first and
         type(last) == "number" and math.tointeger(last) == last and
         first >= 1 and first <= last and last <= count, "Invalid frame range")
  return math.tointeger(first),math.tointeger(last),AniDir.FORWARD
end

-- Match Aseprite's innermost tag selection. Retain only plain values
-- during playback, as the temporary preview document will be closed.
function animation.sequence(sprite, selected)
  local first, last, name = 1, #sprite.frames, nil
  local direction, repeats = AniDir.FORWARD, 0
  if selected ~= nil then
    assert(math.tointeger(selected) == selected and selected >= 1 and selected <= last,
           "Frame number is out of range")
    local inner
    for _,tag in ipairs(sprite.tags) do
      if tag.fromFrame.frameNumber <= selected and selected <= tag.toFrame.frameNumber and
         (not inner or tag.frames < inner.frames) then inner = tag end
    end
    assert(inner, "Choose a frame inside a tag")
    first, last, name = inner.fromFrame.frameNumber, inner.toFrame.frameNumber, inner.name
    direction, repeats = inner.aniDir, inner.repeats
  end
  local reverse = direction == AniDir.REVERSE or direction == AniDir.PING_PONG_REVERSE
  local bounce = direction == AniDir.PING_PONG or direction == AniDir.PING_PONG_REVERSE
  local current, step = reverse and last or first, reverse and -1 or 1
  local function advance()
    if not current then return end
    local frame = current
    current = current + step
    if current < first or current > last then
      if repeats == 1 then
        current = nil
      else
        if repeats > 1 then repeats = repeats - 1 end
        if bounce and first ~= last then
          step = -step
          current = frame + step
        else
          current = reverse and last or first
        end
      end
    end
    return frame
  end
  return first, last, name, advance
end

return animation
