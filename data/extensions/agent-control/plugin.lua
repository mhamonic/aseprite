local newSession = require "session"
local poll = require "mailbox"
local dialog

local function start()
  if dialog then return end
  local choice = app.alert{
    title="Start Agent Control?",
    text={
      "Anyone who can write to this session folder can run Lua in Aseprite.",
      "Direct API writes can bypass preview and Undo. Use trusted code only."
    },
    buttons={ "Start", "Cancel" }
  }
  if choice ~= 1 then return end

  local directory = app.fs.joinPath(app.fs.userConfigPath, "agent-" .. tostring(Uuid()))
  assert(app.fs.makeDirectory(directory), "Cannot create the session folder")
  local handle = newSession()
  local pending, timer

  local function count(n)
    return n .. (n == 1 and " change" or " changes")
  end

  local function show(result, id)
    if not result or not dialog then return end
    pending = id
    local text
    if not result.ok then
      text = result.error
    elseif result.preview_id then
      text = count(result.changes) .. "  " .. result.summary
    elseif result.discarded then
      text = "Preview discarded"
    else
      text = "Applied " .. count(result.applied)
    end
    dialog:modify{ id="status", text=text:gsub("%c", " ") }
    dialog:modify{ id="apply", enabled=id ~= nil }
    dialog:modify{ id="discard", enabled=id ~= nil }
  end

  local function finish(op)
    if pending then
      show(handle(json.encode{ op=op, preview_id=pending }))
    end
  end

  local function tick()
    -- Aseprite's permission prompts can run a nested UI event loop.
    timer:stop()
    local ok, result, id = pcall(poll, directory, handle)
    if not dialog then return end
    if ok then
      show(result, id)
      timer:start()
    else
      dialog:close()
      app.alert("Agent Control stopped. " .. tostring(result))
    end
  end

  timer = Timer{ interval=0.2, ontick=tick }
  dialog = Dialog{
    title="Agent Control",
    onclose=function()
      timer:stop()
      dialog = nil
      if #app.fs.listFiles(directory) == 0 then
        app.fs.removeDirectory(directory)
      end
    end
  }
  dialog:label{ text="Trusted Lua enabled. Close to stop the session." }
        :newrow()
        :entry{ label="Session", text=directory }
        :button{ text="Copy session path", onclick=function() app.clipboard.text = directory end }
        :newrow()
        :entry{ id="status", label="Last request", text="Waiting for a request" }
        :newrow()
        :button{ id="apply", text="Apply", enabled=false, onclick=function() finish("apply") end }
        :button{ id="discard", text="Discard", enabled=false, onclick=function() finish("discard") end }
        :button{ text="Stop", onclick=function() dialog:close() end }
        :show{ wait=false }
  timer:start()
end

function init(plugin)
  if app.isUIAvailable then
    plugin:newCommand{
      id="AgentControl", title="Agent Control...", group="file_scripts",
      onclick=start, onenabled=function() return dialog == nil end
    }
  end
end

function exit(plugin)
  if dialog then dialog:close() end
end
