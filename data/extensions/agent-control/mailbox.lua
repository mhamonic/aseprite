-- Both sides publish complete files with a rename. Claim the request before
-- running it so a failed reply can never cause a second execution.
return function(directory, handle)
  for _, filename in ipairs(app.fs.listFiles(directory)) do
    local id = filename:match("^(%x+)%.request$")
    if id and #id == 32 then
      local path = app.fs.joinPath(directory, id)
      local claimed = path .. ".running"
      if not os.rename(path .. ".request", claimed) then
        -- The client can cancel a request while it is still queued.
        assert(not app.fs.isFile(path .. ".request"), "Could not claim request")
        return
      end
      local file = assert(io.open(claimed, "rb"))
      local input = file:read(65537) or ""
      file:close()
      assert(os.remove(claimed))
      local output = assert(io.open(path .. ".tmp", "wb"))
      local result, pending, view = handle(input)
      assert(output:write(json.encode(result)))
      assert(output:close())
      assert(os.rename(path .. ".tmp", path .. ".response"))
      return result, pending, view
    end
  end
end
