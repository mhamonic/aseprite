# Agent Control

Run a short Lua program against the active sprite in an open Aseprite
window. Aseprite keeps the objects, loops and proposed edits in memory.
The client receives a summary, a change count and a preview ID.

**Only run trusted code.** Anyone who can write to the session directory
can run Lua in the editor and request Apply. Direct writes through the
native API can change the document during preview and bypass Undo.
Programs run synchronously on the UI thread. A long loop can block the
editor, and the client timeout cannot interrupt a running program.

## Start a session

1. Use a scripting-enabled GUI [build](../INSTALL.md) of this branch.
   CMake includes the extension when you configure the build. To use an
   existing compatible installation, zip the contents of
   [agent-control](../data/extensions/agent-control) with `package.json`
   at the archive root, name it `agent-control.aseprite-extension` and
   add it under **Edit → Preferences → Extensions**.
2. Open a sprite, choose **File → Agent Control…** and click **Start**.
   Aseprite may ask for file access to exchange requests and responses.
   The extension creates a fresh directory under your Aseprite user
   configuration folder. It opens no network port.
3. Click **Copy session path** or select the path in the Session field.
   In a terminal at the repository root, set the variable below to that path.
   The client uses Python 3.8+ and its standard library.

```sh
export ASEPRITE_AGENT_DIR='/paste/the/session/path/here'
python3 misc/agent-control.py '{"op":"run","program":"return tostring(#sprite.cels) .. \" cels\""}'
```

Each call accepts one JSON object as an argument or on standard input.
Use one client at a time. Close the panel to stop accepting requests and
release the pending preview. Starting again creates a different directory.

## Preview and apply

Try this on a sprite with two unlocked top-level layers. The program
reads each layer locally and proposes a prefix only where it is missing.

```sh
python3 misc/agent-control.py <<'JSON'
{
  "op": "run",
  "args": {"prefix": "Walk "},
  "program": "local n=0 for _,l in ipairs(sprite.layers) do if l.isEditable and l.name:sub(1,#args.prefix) ~= args.prefix then stage.layer(l,{name=args.prefix .. l.name}) n=n+1 end end return n .. ' layers to rename'"
}
JSON
```

An example reply looks like this.

```json
{"ok":true,"changes":2,"summary":"2 layers to rename","preview_id":"74551a40-d6de-48da-bd34-74c4c824635c"}
```

Review the count and summary. Click **Apply** or **Discard** in the
panel, or send one of these requests using the ID from your reply.

```sh
python3 misc/agent-control.py '{"op":"apply","preview_id":"74551a40-d6de-48da-bd34-74c4c824635c"}'
python3 misc/agent-control.py '{"op":"discard","preview_id":"74551a40-d6de-48da-bd34-74c4c824635c"}'
```

A new `run` replaces the previous preview, even if the program fails.
Apply and Discard consume the matching ID once. If validation fails,
run a fresh preview. Apply checks the active sprite and all targets
before writing anything. Aseprite groups the stored changes into
**Apply agent preview** in Undo History. Read-only and unchanged
previews create no Undo entry. The client prints errors as JSON with
`ok: false` and exits with status 1 for rejected requests.

## Write a program

The program has the native [Aseprite Lua API](https://aseprite.org/api/),
`sprite` for the active sprite, `args` for the optional JSON object
and two staging functions. Return a UTF-8 summary of up to 512 bytes or
omit the return. The request limit is 64 KiB, including up to 16 KiB
of program text.

* `stage.layer(layer, {name="Ink", opacity=190, isVisible=true})` accepts
  any subset of those fields. Set a field at most once. Opacity is an
  integer from 0 to 255 on layers that support it. Each changed field
  counts as one change. Apply checks the original values of those fields.
* `stage.image(cel, copy)` stages a replacement for one unlinked raster
  cel. Use a detached copy with the same dimensions, color mode and
  transparent color. Each changed image counts once. Apply checks the
  cel, layer, frame, position, image identity, specification, pixels and
  links. Background, reference and tilemap cels are unsupported.

Both functions require editable layers and ancestors. Programs can read
other data, such as a palette or selection. Only staged targets are
checked on Apply. Run a fresh preview if other inputs change.

For example, this program replaces a color in the active cel. Pass
`from` and `to` as native pixel integers in `args`.

```lua
local cel = assert(app.cel, "Select a cel")
local copy = cel.image:clone()
local changed = 0
for pixel in copy:pixels() do
  if pixel() == args.from then
    pixel(args.to)
    changed = changed + 1
  end
end
stage.image(cel, copy)
return changed .. " matching pixels"
```

## Connect another client

An MCP tool can forward the same JSON requests to
[`misc/agent-control.py`](../misc/agent-control.py) on stdin. The size
of the response depends on the summary. For a comparison with named
operations, measure the requests and replies needed to perform the same
edit on identical sprites, including preview and Apply.

The client publishes a file named `<id>.request` by atomic rename, where
`<id>` is 32 hexadecimal digits unique to that call. Aseprite claims it
and publishes `<id>.response` in the same folder. The client reads and
removes the response. This file ID is independent of the preview ID.
After 30 seconds (configurable with `--timeout`), the client cancels a
queued request. If Aseprite already claimed it, check the editor before
retrying.

## Test

With `ASEPRITE` set to the absolute path of a scripting-enabled executable,
run `cd tests && bash run-tests.sh agent_control`. The test exercises
the live Lua API, preview validation, the file exchange and Undo/Redo.
