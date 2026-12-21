# Agent Control

Run a short Lua program against the active sprite in an open Aseprite
window. Aseprite keeps the objects, loops and proposed edits in memory.
By default the client receives a summary, a change count and a preview
ID. You can [reuse a saved program](#reuse-a-saved-program),
[compose edits on one cel](#compose-edits-on-one-cel),
[inspect loops and sprite structure](#inspect-loops-and-sprite-structure),
[import sprite sheets](#import-sprite-sheets),
[check sprite quality](#inspect-sprite-quality),
[align animation frames](#align-animation-frames),
[retime an animation](#retime-an-animation),
[clean up artwork](#clean-up-artwork),
[inspect selections](#select-and-mask-pixels),
[compare palettes](#analyze-and-edit-colors), [edit tilemaps](#edit-tilemaps-and-tilesets),
play staged animations and [batch export assets](#batch-export-assets).
For visual feedback, request a [change summary or cropped PNG](#inspect-a-region-or-compare-edits).

**Only run trusted code.** Anyone who can write to the session directory
can run Lua in the editor and request Apply. Direct writes through the
native API can change the document during preview and bypass Undo.
Programs run synchronously on the UI thread. A long loop can block the
editor, and the client timeout cannot interrupt a running program.

## Use Codex or Claude Code

Open this checkout in a trusted project with an Agent Control enabled
[build](#start-a-session). Start a new conversation and try one of these
prompts. The two clients share [one skill](../.agents/skills/aseprite-control/SKILL.md).

| Client | Example prompt |
| --- | --- |
| Codex | `$aseprite-control Open tests/sprites/point2frames.aseprite and check the loop. Report the seam without editing.` |
| Claude Code | `/aseprite-control Start a new 32x32 canvas. Draw a red button and show a preview. Leave it unapplied.` |

Use the skill directly for routine work. It can launch Aseprite or use
an [open session](#connect-to-an-open-editor). A new file launch cannot
see unsaved changes in another window. The skill uses `ASEPRITE` when
set, then this checkout's `build/agent-gui/bin` executable, then PATH.
There is no additional server or model dependency.

For a self-contained assignment, explicitly ask to delegate to
`aseprite-operator`. Include the input file or private session path,
desired result and whether to preview, apply or export. For example,
“Use aseprite-operator to preview a 600 ms Walk cycle in hero.aseprite.
Report the timing and any jumps. Leave it pending.” Give one agent
exclusive use of a session. Two concurrent runs would replace each
other's previews. The [Codex role](../.codex/agents/aseprite-operator.toml)
and [Claude Code agent](../.claude/agents/aseprite-operator.md) use the
same skill and leave model selection to the client.

The skill loads only the requested part of this guide. To see the same
instructions offline, try `python3 .agents/skills/aseprite-control/scripts/ase.py --guide tween`.
For repeated edits use [saved programs](#reuse-a-saved-program).

### Use the skill from a game project

The project entries work in this checkout. To make them available across
projects on macOS or Linux, link them once from the repository root.
Skip any entries you already have. Keep the checkout in place and only
use a trusted branch because these links follow changes to its code.

```sh
codex_home="${CODEX_HOME:-$HOME/.codex}"
for home in "$codex_home" "$HOME/.claude"; do
  mkdir -p "$home/skills" "$home/agents"
  ln -s "$PWD/.agents/skills/aseprite-control" "$home/skills/"
done
ln -s "$PWD/.codex/agents/aseprite-operator.toml" "$codex_home/agents/"
ln -s "$PWD/.claude/agents/aseprite-operator.md" "$HOME/.claude/agents/"
```

Start a fresh session in the game project. To remove the personal
install, unlink just those four links. The repository's Claude Code skill
is itself a relative symlink. On systems where Git checks out symlinks
as text, link the canonical `.agents/skills/aseprite-control` directory
into the Claude Code skills folder using the platform's directory links.

## Start a session

Use a scripting-enabled GUI [build](../INSTALL.md) of this branch.
CMake includes the extension when you configure the build. To use an
existing compatible installation, zip the contents of
[agent-control](../data/extensions/agent-control) with `package.json`
at the archive root, name it `agent-control.aseprite-extension` and
add it under **Edit → Preferences → Extensions**.

The client uses Python 3.8+ and its standard library. Examples use paths
relative to the repository root. Both startup methods open a visible panel and use a
fresh local directory with no network port. Aseprite may ask for file
access to exchange requests and responses.

### Launch from an agent or terminal

With extension 0.3.0 or later, `--launch` explicitly enables trusted Lua
for a new GUI instance. It skips the **Start** prompt for this launch
only. Set `ASEPRITE` to the executable if `aseprite` is outside your PATH.

```sh
export ASEPRITE="$PWD/build/agent-gui/bin/aseprite"  # Adjust for your build.
ASEPRITE_AGENT_DIR=$(python3 misc/agent-control.py --launch tests/sprites/point2frames.aseprite) &&
  export ASEPRITE_AGENT_DIR
```

Omit the sprite path to start with the home screen. The launcher prints
only the session path on success. An agent can pass it to `--session`
on later calls. The directory is private and temporary. A launch timeout
(default 30 seconds, adjustable with `--timeout`) cancels the pending
start and leaves the editor open. Ordinary launches keep their usual
behavior.

For fresh artwork, use `python3 misc/agent-control.py --new 32x32`.
This launches a new editor with an untitled RGB canvas. The first
`run` can draw on the empty cel. Use dimensions of 1–65,535 pixels
per side and at most 33,554,432 pixels total. Apply leaves the sprite
open for saving in Aseprite.

### Connect to an open editor

Open a sprite, choose **File → Agent Control…** and click **Start**.
Click **Copy session path** or select the path in the Session field.
This directory is under your Aseprite user configuration folder.

```sh
export ASEPRITE_AGENT_DIR='/paste/the/session/path/here'
```

### Check the connection

With a sprite open, try a read-only request.

```sh
python3 misc/agent-control.py '{"op":"inspect","checks":["structure"],"limit":0}'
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
**Apply agent preview** in Undo History. Previews with zero changes
create no Undo entry. The client prints errors as JSON with
`ok: false` and exits with status 1 for rejected requests.

## Reuse a saved program

With the Python client from 0.19.0, save a trusted Lua program once
and send its name and fresh arguments on later calls. For example,
[shift-ink.lua](examples/shift-ink.lua) moves the artwork, recolors
its most common visible color and draws an outline in one preview.
Select an unlinked RGB cel with room around the artwork and clear
the selection first.

```sh
python3 misc/agent-control.py --save-script shift-ink docs/examples/shift-ink.lua
python3 misc/agent-control.py '{"op":"run","script":"shift-ink","args":{"dx":1,"dy":-1,"r":255,"g":160,"b":48}}'
```

Review, Apply or Discard using the returned ID. A new run replaces
the pending preview. The library commands work without an editor.

```sh
python3 misc/agent-control.py --list-scripts
python3 misc/agent-control.py --show-script shift-ink
python3 misc/agent-control.py --remove-script shift-ink
```

The default folder is `~/.aseprite-agent/scripts`. Set
`ASEPRITE_AGENT_SCRIPTS` to choose a different private directory.
Use 1–64 ASCII letters, digits, underscores or hyphens, with no leading
hyphen. Save reads a UTF-8 file or stdin, up to 16 KiB, and refuses to
overwrite a name. Check the source before running a saved script.
Anyone able to change the library can change the Lua you run.

The client expands `script` to `program` locally before sending a
normal `run`. Use one of these fields per request. Direct mailbox
clients must send `program`. The usual size limits apply after expansion.
Apply uses the frozen preview even if the library changes.

In a GUI test with the command above, the named request used 34 tokens
and the same program inline used 200. With a 44-token reply, the repeat
preview used 78 versus 244 tokens. These counts use the
[benchmark](#measure-token-costs) with compact JSON and `o200k_base`.
They exclude saving the file, Apply and tool definitions.

## Review a frame

Click **Review** to compare the live frame with the pending preview in
Aseprite. Enter a frame number or use **<** and **>** to navigate.
This stays local and writes no PNG. With no pending edits, Review shows
the live sprite. The panel shows a snapshot. Click **Review** again to
refresh it after editing.

For agent feedback, request just the frame you need. The reply contains
a local file path. Only send the image to a model if it needs to see it.

```sh
# Inspect the live first frame at up to 128 pixels on the longest side.
python3 misc/agent-control.py '{"op":"render","frame":1,"max_size":128}'

# Stage an edit and get a preview of the active frame in one call.
python3 misc/agent-control.py '{"op":"run","program":"stage.layer(app.layer,{opacity=128}) return \"Dim layer\"","render":true,"max_size":128}'

# Inspect another frame of the same edit using the returned ID.
python3 misc/agent-control.py '{"op":"render","preview_id":"<id>","frame":2,"max_size":128}'
```

* `frame` starts at 1 and defaults to the active frame. The reply gives
  `frame` and `frame_count`. Image replies include `width` and `height`.
  Omit `max_size` to export at full resolution. `duration_ms` is the
  duration of the rendered frame if present. A changed or removed
  duration also returns the previous value in `live_duration_ms`.
* If the frame count changes, `frame_count` is the larger of
  `live_frame_count` and `preview_frame_count`. Review compares the
  same frame number on each side. A missing frame appears transparent
  and the panel labels it **no frame**.
* A live canvas render returns `image`. A staged canvas render returns `preview_image`
  and `pixels_changed`, the number of pixels whose composited RGBA value
  differs at full resolution on that frame. Renaming a layer, editing a
  hidden cel or changing another frame can leave the count at zero.
* Rendering a pending ID checks the staged targets again. The program
  runs only once and the ID stays available for Apply or Discard.
  A live render also leaves the pending preview intact.
* The session keeps one live and one preview PNG. Exporting another of
  the same kind replaces it. Closing the panel removes both files.

For visual and structural previews the extension briefly activates a
temporary copy of the sprite. This can trigger document
events and use extra memory for large animations. It restores the active
sprite, layer and frame. A timeline selection of individual cels may
return as a frame selection because Lua cannot set the cel range directly.

## Inspect sprite quality

Extension 0.14.0 can check a sprite or a pending preview without
creating files, changing the document or consuming the preview ID.
Click **Inspect** to see counts in the panel for the pending preview,
or the live sprite when there is no preview. The client can request
either source explicitly.

```sh
# Live sprite, counts and frame metadata only.
python3 misc/agent-control.py '{"op":"inspect","limit":0}'

# Check a staged animation, keeping up to two examples per check.
python3 misc/agent-control.py '{"op":"inspect","preview_id":"<id>","checks":["strays","empty","duplicates"]}'
```

The reply's `report` includes the canvas width and height, the first
and last frame numbers, frame count and total duration in milliseconds.
Omit `checks` to run the five checks below. Each has a count, even
when it finds nothing. `report.examples` appears only when there are
examples to show. Set `limit` from 0 to 16 per check, default 2.

| Check | What it counts | Example fields |
| --- | --- | --- |
| `strays` | Visible pixels with no visible neighbor in any of the eight directions. A pixel with any alpha above zero counts as visible. | `frame`, `x`, `y` |
| `empty` | Frames with a fully transparent composite. | Frame number |
| `duplicates` | Nonempty frames that exactly match an earlier composite in the range, even with different durations or layers. | `frame`, `match` (earliest match) |
| `alignment` | Nonempty frames whose chosen edge differs from the first nonempty frame by more than `tolerance` pixels. | `frame`, signed `delta` |
| `unused` | Palette entries with no matching stored artwork in the range or in any tileset. | `palette_frame`, `index` |

Choose a unique `tag` or an inclusive `from` and `to` range. The default
covers the whole timeline in frame order, ignoring tag direction and
repeats. Frames start at 1. Pixel coordinates and palette indices start
at 0. Use `edge` with `"bottom"` (default), `"top"`, `"left"`, `"right"`,
`"centerX"` or `"centerY"`.
The alignment check reports the reference frame, edge and pixel value
in `baseline`. Positive deltas mean down or right. The default tolerance
is zero. The check measures the visible bounds of the whole composite,
so an opaque backdrop can hide movement on another layer.

The unused-color check includes hidden and off-canvas cel pixels and
unplaced tiles. It checks each active palette separately. Indexed sprites
use exact indices and exclude the reserved transparent index. RGB and
grayscale sprites use exact RGBA values, including alpha. A swatch
unused in a tag may be used elsewhere. Check the full timeline before
considering palette cleanup.

### Inspect loops and sprite structure

Extension 0.19.0 adds two optional checks. Request either or both on
the live sprite, a `preview_id`, or inside `run.inspect`.

```sh
python3 misc/agent-control.py '{"op":"inspect","tag":"Walk","checks":["loop"],"limit":1}'
python3 misc/agent-control.py '{"op":"inspect","checks":["structure"],"limit":8}'
```

**Loop** compares neighboring rendered frames and the transition back
to the start. A tag follows its playback direction, including ping-pong
turns. The check considers one repeating cycle regardless of the tag's
repeat count. A numeric range plays forward.

`report.loop` gives the number of `transitions`, `jumps`, and the final
transition in `seam`. Each transition includes `from`, `to`, the count
of changed RGBA `pixels`, and `jump`. When both frames have visible
artwork, `dx` and `dy` track its bounding box center in whole pixels.
The shift is the larger absolute offset, or zero for an empty endpoint.
A jump exceeds twice the typical pixel count **or** twice the typical
shift. Both typical values use the lower median over the cycle.
`examples` shows up to `limit` jumps in playback order. Even with
`limit: 0`, the seam is included. Treat jumps as review suggestions.
An intentional cut may trigger one, and a static background can mask
motion. The check measures per-frame changes without weighting durations.

**Structure** reads native objects without rendering frames.
`report.structure` counts layers (including groups), groups, cels,
linked images and their cel exposures, tags, palettes and tilesets.
It also reports the color `mode`. With a frame range, layers and tilesets
cover the sprite, cels and links count exposures in range, tags overlap
the range and palettes are those active in it.

The nested `examples` contains up to `limit` entries each for `layers`,
`tags`, `links` and `palettes`. Use `limit: 0` for totals, or set
`offset` to skip that many entries in each list. Layer indices start at
1 in native stack order, visiting groups before their children.
`parent` gives the containing group's index. Visibility and editability
are the layer's own flags. Tag indices use the full sprite's tag order.
These indices can select duplicate names in a [batch export](#batch-export-assets).
Refresh them after structural changes.

### Check proposed edits in one request

Pass `"inspect":true` to `run` for the default checks, or supply an
`inspect` object with the options above. The report covers the proposed
sprite, including new frames and tags. Apply still validates the edits
again. The findings are advisory. A hold, a sparkle or a deliberate
movement can be intentional.

For example, apply [mint-potion.lua](examples/mint-potion.lua) to a blank
96×64 RGB sprite. With the potion cel active and no selection, preview
five poses over a two-pixel drop.

```sh
python3 misc/agent-control.py '{"op":"run","inspect":{"checks":["duplicates","alignment"],"tolerance":1},"program":"stage.tween(app.cel,{frames=5,dy=2}) return \"Five poses\""}'
```

Rounding to whole pixels makes frame 3 repeat frame 2 and frame 5 repeat
frame 4. Frames 4 and 5 are two pixels below the baseline. The report
therefore includes `"duplicates":2` and `"alignment":2`. Use the returned
ID with `inspect` to try a different tolerance, or Discard to keep the
original artwork.

## Inspect a region or compare edits

With extension 0.7.0 or later, use **Zoom to changes** to compare the
affected area with two pixels of context. **Highlight changes** marks
each difference on a dimmed preview. The arrows keep the chosen mode
as you switch frames. **Review** returns to the whole frame.

The same options work on `render` and on `run` with `"render":true`.
For example, on an RGB sprite with an active, unlocked raster cel, request
the counts first. This call writes no PNG.

```sh
python3 misc/agent-control.py '{"op":"run","render":true,"view":"stats","program":"stage.draw(app.cel,function(d) d:rect(2,2,4,4,0xffffffff,true) end) return \"Paint a white square\""}'
```

On a blank RGB sprite at least 6×6 with no selection, the reply reports
16 added pixels and `"changed_bounds":{"x":2,"y":2,"width":4,"height":4}`.
Reuse the returned ID to ask for just the comparison you need.

```sh
# Live on the left, preview on the right, both in one PNG.
python3 misc/agent-control.py '{"op":"render","preview_id":"<id>","view":"compare","region":"changes","padding":2,"max_size":128}'

# Highlight changed pixels without losing isolated edits at small sizes.
python3 misc/agent-control.py '{"op":"render","preview_id":"<id>","view":"diff","max_size":96}'

# Read a specific area of a live sprite large enough to contain it.
python3 misc/agent-control.py '{"op":"render","region":{"x":16,"y":8,"width":32,"height":24}}'
```

| `view` | Result |
| --- | --- |
| `"image"` (default) | Live image or the pending preview. |
| `"stats"` | Counts of `added`, `removed` and `modified` pixels, plus the smallest `changed_bounds` rectangle when pixels differ. |
| `"compare"` | Two equal panels separated by one gray pixel. `max_size` limits the combined PNG and must be at least 3. |
| `"diff"` | Green for added pixels, pink for removed pixels, amber for modified pixels. White indicates multiple change types mapped to one output pixel. |
| `"palette"` | A grid of the frame's swatches. With a preview ID, compare live and staged palettes side by side. |
| `"mask"` | The selection outlined in mint over the frame. A pending ID shows the live and proposed masks side by side. |

`"stats"`, `"compare"`, `"diff"` and `"region":"changes"` require a preview. Added and
removed pixels cross the boundary between transparent and visible.
Changes in color or opacity of visible pixels count as modified.

* An explicit `region` uses zero-based sprite coordinates, integer sizes
  and positive dimensions. It must fit inside the canvas. The extension
  composites and counts just that rectangle at full resolution.
* `"region":"changes"` finds the visible changes across the whole frame
  and crops to their bounds. Optional integer `padding` adds context on
  every side, stopping at the canvas edges. The default is zero.
* The returned `region` gives the source rectangle before scaling. When
  an automatic crop finds no changed pixels, the reply reports
  `"pixels_changed":0` and omits the rectangle and image. This and
  `"view":"stats"` leave previous PNGs intact.

**Apply commits the entire preview.** A region limits what you inspect.
Edits outside it, including changes on other frames, still apply.

## Write a program

The program has the native [Aseprite Lua API](https://aseprite.org/api/),
`sprite` for the active sprite, `args` for the optional JSON object
and the `stage` functions. Return a UTF-8 summary of up to 512 bytes or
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
  links. This helper excludes background, reference and tilemap cels.
* [Edit tilemaps and tilesets](#edit-tilemaps-and-tilesets) with `stage.tiles`
  for cell placement and `stage.tile` for shared artwork.
* `stage.copy(cel)` returns a detached copy of the current staged image
  and its canvas position. Pass the edited image to `stage.image`.
* `stage.draw(cel, function(d) ... end)` draws on a detached copy of an
  existing, unlinked raster cel. Finish the callback before calling
  another image edit on that cel.
* For color analysis, swatch edits and pixel replacement, see the
  [color helpers](#analyze-and-edit-colors).
* [Selection helpers](#select-and-mask-pixels) can limit drawings and
  color edits to a temporary mask or stage a new document selection.
* [Transform artwork](#transform-artwork) with `stage.transform(cel, options)`
  to move, flip, resize, rotate or duplicate pixels in one call.
* [Tween a cel](#tween-a-cel) to generate intermediate poses and play
  the resulting animation before applying it.
* [Import sprite sheets](#import-sprite-sheets) with `stage.importSheet(args)`
  to create editable cels, frames and tags from a PNG grid or Aseprite JSON.
* [Align animation frames](#align-animation-frames) with `stage.align(options)`
  to correct horizontal jitter or uneven baselines.
* [Retime an animation](#retime-an-animation) with `stage.retime(options)`
  to change the speed, total length or frame rate of a sequence.
* [Clean up artwork](#clean-up-artwork) with `stage.cleanup(options)` to
  remove isolated pixels, combine holds or compact the palette.

Staging requires editable layers and ancestors. Programs can read other
data, such as a layer's custom properties. If inputs outside the staged edits
change, run a fresh preview.

For example, this program replaces a color in the entire active cel,
including off-canvas pixels and pixels outside a selection. Pass
`from` and `to` as native pixel integers in `args`.

```lua
local cel = assert(app.cel, "Select a cel")
local copy = stage.copy(cel)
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

### Compose edits on one cel

In 0.19.0, consecutive raster calls on an existing cel see the result of
the previous call. For example, on an unlinked RGB cel with no selection,
move the artwork one pixel right, recolor its white pixels, then outline it.

```lua
local cel = assert(app.cel)
stage.transform(cel,{dx=1})
stage.replace(cel,0xffffffff,app.pixelColor.rgba(255,160,48))
stage.draw(cel,function(d) d:outline(app.pixelColor.rgba(24,16,54)) end)
return "Moved, recolored and outlined"
```

`stage.mask` and `stage.histogram` read the staged pixels and use the
staged palette for indexed transparency. Native
`cel.image` and `cel.position` keep showing the live sprite. Use
`local image, position = stage.copy(cel)` for custom Lua between steps.
Convert JSON pixel values with `math.tointeger` when using native
`image:drawPixel`. A replacement must match the current staged dimensions,
which can change when a cropped cel moves or grows.

The final image and position count once. Restoring both to the original
values removes that change. Apply checks the live source, and all edits
share one Undo step. For linked images, use sprite-wide remaps. Keep
[tween sources](#tween-a-cel) unchanged. Structural operations and
[cleanup](#clean-up-artwork) run on the resulting artwork and can add
their own changes.

## Align animation frames

With extension 0.17.0 or later, `stage.align()` matches the bottom
visible pixel of each pose to the first nonempty frame. It moves
whole cels together and keeps the original images, tags and timing.
The selection stays in place and does not limit this operation.

For example, preview a walk cycle on a transparent canvas. Correct up
to two pixels of vertical jitter and leave larger movements alone.
The inspection report measures the result before Apply.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.align(args)","args":{"tag":"Walk","maxShift":2},"inspect":{"tag":"Walk","checks":["alignment"]},"play":"all"}'
```

| Option | Meaning |
| --- | --- |
| `tag` or `from`, `to` | Choose a unique tag or an inclusive range of frame numbers starting at 1. Defaults to the whole timeline. Empty frames stay empty. |
| `edge` | Align vertically with `"bottom"` (default), `"top"` or `"centerY"`. Align horizontally with `"left"`, `"right"` or `"centerX"`. For even sizes the center is the left or upper middle pixel. |
| `reference` | Use a nonempty frame number in the range, or `"median"` to avoid anchoring to an unusual opening pose. Each nonempty frame contributes once. An even count uses the lower middle coordinate. |
| `target` | Supply a fixed canvas coordinate starting at 0 instead of a reference frame. |
| `tolerance` | Leave differences up to this many pixels alone. Defaults to 0. |
| `maxShift` | Skip larger corrections. Defaults to unlimited and must be at least `tolerance`. |
| `layer` | Pass a native layer, group or staged layer handle in Lua to measure and move just that subject. The default is the whole visible sprite. |

An opaque backdrop can hide a moving subject from the whole-sprite
measurement. To align a character over a fixed background, select its
layer or group and run both axes in one preview.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.align{layer=app.layer,edge=\"centerX\",reference=\"median\"} stage.align{layer=app.layer,edge=\"bottom\",reference=\"median\"}","render":true,"view":"compare"}'
```

Alignment sees earlier staged edits, including imported cels and new
tags. Place it before `stage.cleanup`. The default summary counts
distinct frame numbers moved and reports corrections over `maxShift`.
Each native position edit adds one to `changes`. A linked position
moves once and only when every exposure needs the same shift.

Only visible, editable raster artwork can move. A preview fails if a
move would affect locked artwork, a background, a reference layer or a
tilemap, or if the stored artwork would extend outside the canvas before
or after the move. Transparent padding can extend past the canvas.
Review and Apply reuse the positions computed in the preview. One
Undo restores the original positions.

## Clean up artwork

Use `stage.cleanup(args)` once at the end of a program. Choose one or
more passes. Aseprite runs them in the order below on the proposed
sprite. Review the preview before applying it, especially if the art
uses single-pixel highlights or the palette includes colors for later use.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.cleanup(args)","args":{"strays":true,"duplicates":true,"unused":true}}'
```

The reply includes `cleanup` with the number of pixels, frames and
swatches to remove under the requested keys. Each removal adds one to
`changes`. Add `"inspect":{"limit":0}` to get counts for the resulting
sprite in the same reply. Some findings can remain by design.

| Option | What the pass does |
| --- | --- |
| `strays` | Erases visible pixels with no neighbors in any of the eight directions. The current selection or temporary mask limits erasure. A point must have a single editable, unlinked raster source. The optional `skipped_strays` count includes protected or ambiguous points in scope. |
| `duplicates` | Combines adjacent, nonempty identical frames by adding their durations, up to 65,535 ms per hold. Keeps distinct hidden artwork, cel metadata, tag boundaries and ping-pong endpoints. Skips frames with reference cels or custom cel properties. |
| `unused` | Removes unused swatches in palette order, keeping at least one. Checks hidden and off-canvas artwork and unplaced tiles. On indexed sprites it remaps stored pixels and the transparent index together, preserving links and tile IDs. RGB and grayscale pixels stay unchanged. |

For pixels and holds, pass a unique `tag` or inclusive `from` and `to`
frame numbers. The default is the whole timeline. Palette cleanup
always requires the whole sprite. Combining holds and compacting
palettes each require a single palette. Combining holds also requires
a sprite without slices because deleting a frame can move slice keys
out of sync. All layers and groups must be editable for frame removal
or indexed palette cleanup.

To try it on the [potion example](#inspect-sprite-quality), start with
the original single frame at 100 ms. Generate and clean up the five
poses in one request.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.tween(app.cel,{frames=5,dy=2}) stage.cleanup{duplicates=true}","inspect":{"checks":["duplicates"]},"play":"all"}'
```

The preview has three frames at 100, 200 and 200 ms. The two merged
holds preserve the full 500 ms. Apply rechecks the original artwork
and timeline, then commits the frozen edits in one Undo step.

## Transform artwork

With extension 0.10.0 or later, pass a Lua table or the request's JSON
`args` directly to `stage.transform`. For example, apply the
[mint potion](examples/mint-potion.lua) to a blank **64×36 RGB sprite**
with no selection. The artwork fits on the left. Preview a smaller,
mirrored copy tilted 18 degrees on the right.

```sh
python3 misc/agent-control.py '{"op":"run","render":true,"view":"compare","args":{"copy":true,"flip":"x","scale":0.8,"rotate":18,"dx":31,"dy":3,"select":true},"program":"return stage.transform(app.cel,args) .. \" pixels copied\""}'
```

Click **Mask** to inspect the 325 pixels that will be selected. **Apply**
commits both the artwork and the new selection in one Undo step.

| Option | Effect |
| --- | --- |
| `flip` | `"x"` mirrors left to right, `"y"` mirrors top to bottom, `"both"` does both. |
| `scale` | Positive multiplier, rounded to the nearest whole pixel per dimension, minimum 1. |
| `width`, `height` | Positive integer dimensions before rotation. Omitted dimensions stay unchanged. Use these or `scale`. |
| `rotate` | Clockwise degrees. Negative angles turn counterclockwise. Quarter-turns are exact. |
| `anchor` | Align the output box to the original `"topLeft"` (default) or `"center"`. Half-pixel offsets round toward the top left. |
| `dx`, `dy` | Integer offset after alignment. Positive values move right and down. |
| `copy` | Set to `true` to keep the source when placing the result. The default moves it. |
| `clip` | Set to `true` to allow partial cropping at the canvas edge. By default the output box must fit. |
| `select` | Set to `true` to select the pixels placed. By default the existing selection stays put. |

Use a regular editable, unlinked raster cel. The active, staged or temporary
mask **selects the source**. The destination can extend beyond it. The
on-canvas mask bounds define the transform box, including empty margins.
Without a selection, the box fits the nontransparent artwork on the canvas.
Off-canvas pixels stay intact.

The extension flips, resizes and rotates in that order, sampling the
original pixels once with nearest-neighbor interpolation. Arbitrary
rotations and reductions can lose fine detail. Transparent gaps leave the
destination alone. Other source pixels replace whatever they land on,
including alpha. Copies that overlap the original can overwrite it.
Clipping or resizing that would discard all source artwork is rejected.

The return value counts pixels placed, including matches with existing
pixels. An empty source returns zero. Each changed cel counts once toward
`changes`. The optional `select` uses the
run's one selection change, so omit it inside `stage.withMask` or when
staging a separate selection.

For a multi-frame example, start with the same potion on several
unlinked frames and select the left 32×32 square. Pass
`{"flip":"x","copy":true,"dx":32}` as `args`. The same program mirrors
the selected pixels into the right half of every cel.

```lua
local n=0
for _,cel in ipairs(sprite.cels) do
  n=n+stage.transform(cel,args)
end
return n.." copied"
```

## Select and mask pixels

With extension 0.9.0 or later, build a native `Selection` inside Aseprite.
For example, select all nontransparent pixels on the active raster cel.
The agent gets a count and a preview ID without sending any coordinates.

```sh
python3 misc/agent-control.py '{"op":"run","program":"return stage.selection(stage.mask(app.cel)) .. \" selected\""}'
python3 misc/agent-control.py '{"op":"render","preview_id":"<id>","view":"mask","max_size":256}'
```

**Mask** in the panel shows the current selection, or a side-by-side
comparison when an edit is pending. **Review** shows the artwork without
the overlay. The selection applies across frames. Use the arrows to see
it over different artwork.

| Call | Effect |
| --- | --- |
| `stage.mask()` | Copy the current selection, including any staged or temporary mask. |
| `stage.mask(cel)` | Select on-canvas content using the histogram's transparency rules. |
| `stage.mask(cel, pixel)` | Select exact native pixel values, including alpha or a transparent index. |
| `stage.expand(mask, radius)` | Grow a copy using Aseprite's square brush shape. |
| `stage.contract(mask, radius)` | Shrink a copy with the same shape. Outside the canvas counts as unselected. |
| `stage.invert(mask)` | Select the rest of the canvas. |
| `stage.selection(mask)` | Stage a frozen copy for Apply and return its selected pixel count. |
| `stage.deselect()` | Clear the selection. Subsequent edits can use the whole canvas. |
| `stage.withMask(mask, fn)` | Use a temporary selection during `fn()`, restore the previous one and return the callback results. |

Cel masks read the latest staged pixels of a regular raster cel, including
hidden or locked layers. They ignore the existing selection. To restrict the result,
call `mask:intersect(stage.mask())` when a selection exists. You can also
start with `Selection(x,y,width,height)`, combine shapes using `:add()`
and `:subtract()`, or move them with `mask.origin = Point(x,y)`.
Coordinates are zero-based. Radii are nonnegative integers in pixels.

**Empty masks stop the edit.** Staging and temporary masks clip to the
canvas and reject an empty result. Check `mask.isEmpty` if a search can
miss. Only `stage.deselect()` explicitly removes the selection. Stage one
selection change per run, outside temporary callbacks. A changed selection
counts as one edit and shares Undo with the artwork. Review and Apply
check the canvas, original selection position and pixels, and any cel
used to build a mask.

The mask affects subsequent `stage.draw`, `stage.newCel` drawing callbacks,
`stage.histogram`, `stage.replace`, `stage.remap` and the source of
`stage.transform`. Whole-image
replacements and palette changes keep their full scope. Native reads of
`sprite.selection` still see the live selection until Apply.

For example, use a temporary rectangle to recolor just one part of a cel
and leave the artist's selection in place. Pass native pixels in `args`.

```lua
local n = stage.withMask(Selection(0,0,8,8), function()
  return stage.replace(app.cel, args.from, args.to)
end)
return n .. " replacements"
```

For a complete example, apply the [mint potion](examples/mint-potion.lua)
on a blank 32×32 RGB sprite. Then preview a
[sticker border](examples/sticker-border.lua). The program expands the
artwork mask, subtracts the original and paints the remaining 146 pixels.

```sh
python3 -c 'import json,sys; print(json.dumps(dict(op="run",render=True,view="mask",program=sys.stdin.read())))' < docs/examples/sticker-border.lua | python3 misc/agent-control.py
```

`"view":"mask"` reports `selected_pixels` and, for a nonempty mask,
`selection_bounds`. Comparisons also report `live_selected_pixels` and
`selection_pixels_changed`, the number of pixels that entered or left
the selection. Omit `region` and `padding` for mask views. A comparison
needs `max_size` of at least 3 if supplied. To skip the PNG, use
`"view":"stats"` with a staged selection. The reply includes these
whole-canvas selection counts alongside the artwork statistics.

## Analyze and edit colors

With extension 0.8.0 or later, keep the histogram in Aseprite and return
just the result. This program replaces the most common nontransparent
pixel in the active cel. Pass a native pixel integer in `args.to`.

```lua
local _, best, total = stage.histogram(app.cel)
if not best then return "No opaque or translucent pixels" end
local n = stage.replace(app.cel, best, args.to)
return n .. " replacements among " .. total .. " pixels"
```

| Call | Return value |
| --- | --- |
| `stage.histogram(target)` | Sparse table of counts by pixel value, most frequent value and total counted. Ties favor the lowest value. An empty histogram has no winner (`nil`). |
| `stage.replace(target, from, to)` | Number of pixels changed by an exact match, including alpha. |
| `stage.remap(target, map)` | Number changed by a simultaneous mapping. Swaps and rotations read the original pixels once. |
| `stage.palette(palette, patch)` | Number of swatches edited, added or removed. Each edited palette counts as one change in the reply. |

For the first three calls, pass a regular raster cel or `sprite`. The
sprite includes hidden layers and skips backgrounds, references and
tilemaps. Work is limited to existing pixels on the canvas. An active
selection excludes pixels outside it and in its holes. Locked layers can be counted.
Changing pixels requires editable layers. Use `sprite` to change linked
cels together. Counts include each frame that shows a linked image, but
the edit preserves the links and counts once toward `changes`.

Use `app.pixelColor.rgba(r,g,b,a)`, `app.pixelColor.graya(value,a)` or
zero-based indices according to the sprite mode. The histogram ignores
zero alpha and the transparent index, using each frame's palette. It
counts stored pixels before opacity and blending. Replacement can target
transparent pixels explicitly. In JSON maps, use decimal strings as
keys. For example, swap indices 1 and 2 across an indexed sprite.

```sh
python3 misc/agent-control.py '{"op":"run","args":{"map":{"1":2,"2":1}},"program":"return stage.remap(sprite,args.map) .. \" pixels\""}'
```

**Edit swatches** to recolor indexed art while keeping its pixel indices.
On RGB and grayscale sprites, a palette edit leaves the pixels unchanged.
Use a palette from `sprite.palettes` (starting at 1). Its `frameNumber`
is the first frame using it. A patch maps zero-based swatch indices to
`Color` objects or packed RGBA integers in **all** modes. Palette edits
affect every frame sharing the palette, regardless of the selection.

```sh
python3 misc/agent-control.py '{"op":"run","render":true,"frame":1,"view":"palette","program":"local p=sprite.palettes[1] return \"Swatches changed = \" .. stage.palette(p,{[1]=Color(255,120,64)})"}'
```

Click **Palette** to inspect the frame's swatches, including unused
colors. Use the arrows to change frames and **Review** to return to the
art. The same `"view":"palette"` works on a live render. It reports
`palette_size` and `palette_columns`, ordered from index 0 across each row.
A comparison reports `swatches_changed` and, if resized, `live_palette_size`.
It needs `max_size` of at least 3 if supplied. Omit `region` and `padding`.

To resize or reorder, pass a detached `Palette` as the patch. For example,
on a single-palette indexed sprite with only on-canvas regular raster
cels, no selection and two opaque colors at 1 and 2, swap their positions
and preserve the artwork in one Undo step.

```lua
local p = sprite.palettes[1]
local copy = Palette(p)
copy:setColor(1, p:getColor(2))
copy:setColor(2, p:getColor(1))
stage.palette(p, copy)
return stage.remap(sprite, {[1]=2, [2]=1}) .. " indices updated"
```

Stage each palette once. Indexed palettes must retain the transparent
index and have 1–256 colors. You can remap pixels and resize in either
order. Shrinking checks the final indices, including hidden and off-canvas
pixels. Every tile, even an unused one, must fit the smallest resized
palette when shrinking. Indexed palette changes require all layers to be
editable. Review and Apply recheck palette contents, frame assignments
and transparency for indexed pixel edits. Sprite-wide remaps and indexed
palette edits also check the document snapshot and Undo count.

## Edit layers, frames and cels

In extension 0.5.0 or later, one program can create a group and paint
several frames in it. On an unlocked 32×32 RGB sprite, try this as the
`program` in a single `run`. Review the last four frames before Apply.

```lua
local group = stage.newGroup("Motion")
local ink = stage.newLayer("Dot", group)
local color = app.pixelColor.rgba(255, 190, 50)
for i=1,4 do
  local frame = stage.newFrame()
  stage.newCel(ink, frame, function(d)
    d:circle(i*6, 16, 3, color, true)
  end)
end
return "Added a moving dot in frames " .. (#sprite.frames+1) .. " to " .. (#sprite.frames+4)
```

Native reads still see the original sprite. Palette edits run first,
followed by layer property changes and existing image edits. The structural
calls below then run in program order, followed by the final selection
change. Each structural call uses the frame numbers and
layer positions left by the previous call. Indices start at 1. Each
structural call counts once, excluding moves that change nothing.

| Call | Effect |
| --- | --- |
| `stage.newGroup(name, parent, index)` | Create a group and return its handle. |
| `stage.newLayer(name, parent, index)` | Create an empty raster layer and return its handle. |
| `stage.moveLayer(layer, parent, index)` | Move a layer or group to its final position. |
| `stage.deleteLayer(layer)` | Remove a layer or a group and all its children. |
| `stage.newFrame(index)` | Insert an empty frame at this index or append if omitted. Return its number. |
| `stage.moveFrame(from, to)` | Move a frame with its cels and duration. Tag ranges stay in place. |
| `stage.deleteFrame(index)` | Remove the frame and its cels. |
| `stage.newCel(layer, frame, content, position)` | Fill an empty slot with a blank cel, an image copy or a drawing callback. |
| `stage.moveCel(layer, from, to, position)` | Move to an empty frame on the same layer. Use the same frame to reposition in place. |
| `stage.deleteCel(layer, frame)` | Remove the cel at this slot. |

* Use native layers or handles from this run in structural calls. Omit
  `parent` for the sprite root and `index` for the top of the stack.
  Index 1 is the bottom. The background stays at the bottom. The last
  top-level layer and last frame cannot be deleted.
* Moving or deleting a group requires all children to be editable.
  Timeline changes require every layer to be editable. Frame insertion
  and deletion use Aseprite's native tag adjustments.
* The cel helpers in this table require regular raster layers. Omit `content` for a
  blank canvas or pass an image matching the mode and transparent color.
  An optional `Point(x,y)` sets the top left, defaulting to the origin
  for new cels and the current position for moves. Linked cels cannot
  be repositioned. A drawing callback uses sprite coordinates and the
  active selection, so omit `position` with a callback.

Even a summary-only structural request tries the complete sequence on a
copy before returning an ID. The extension keeps a local snapshot of the
layer tree, frame timing, tags, cel state and pixels, storing linked image
bytes once. Review and Apply check it and the Undo count. This uses extra
memory on large sprites and can reject unrelated edits. The snapshot and
the list of changes stay inside Aseprite.

## Edit tilemaps and tilesets

With extension 0.13.0 or later, use `stage.tiles` to change **which tile
appears in each cell**. Use `stage.tile` to change **the artwork everywhere
a tile is used**, including other layers and frames sharing the tileset.

Try the [creek example](examples/creek.lua) on a blank **256×160 RGB**
sprite with no selection. The program creates a native map with nine
reusable tiles, including a mirrored riverbank. Apply the preview to
keep all 160 cells in one Undo step.

```sh
python3 -c 'import json,sys; print(json.dumps(dict(op="run",render=True,program=sys.stdin.read())))' < docs/examples/creek.lua | python3 misc/agent-control.py
```

Select the Creek cel and try replacing the bridge with water. This
request returns `4 cells` and a preview ID. The map stays inside Aseprite.

```sh
python3 misc/agent-control.py '{"op":"run","args":{"old":9,"new":7},"program":"return stage.tiles(app.cel,function(m) m:replace(args.old,args.new) end)..\" cells\""}'
```

Inspect the result with **Review** or **Highlight changes**. Discard
to keep the bridge, or Apply to commit the four cells as one cel edit.

| Call | Effect |
| --- | --- |
| `stage.newTilemap(name, w, h, parent, index)` | Create a layer with a fresh tileset and return its handle. Tile dimensions are in pixels. Parent and stack index are optional, as for `stage.newLayer`. |
| `stage.newTile(layer, content)` | Append a tile and return its numeric index. Use the index in later map callbacks in the same program. |
| `stage.tile(layer, index, content)` | Replace artwork at an existing nonzero index. Every layer sharing that tileset and its ancestors must be editable. |
| `stage.newTileCel(layer, frame, paint)` | Create a full grid at pixel (0,0) in an empty frame slot. Frames start at 1. |
| `stage.tiles(cel, paint)` | Edit an existing unlinked map. Keep all writes to one cel in one callback. Edit it before moving its frame. |

Tile `content` is a matching image or a [drawing callback](#draw-on-a-cel)
in tile-local pixels. Appending starts with a transparent tile. Replacing
starts with a copy of the original artwork. These shared edits ignore
the canvas selection. Tile 0 is reserved for empty cells.

Both map helpers call `paint(m)` once and return the number of cells
whose final values changed. A changed cel counts once in the request's
`changes`. Use `m.width` and `m.height` for the grid size in cells.
Coordinates start at (0,0) in the first cell touching the canvas.
`m.origin` is that cell's top left in sprite pixels. The grid includes
partial edge cells. Cropped maps can grow, preserving off-canvas cells.

| Map method | Effect |
| --- | --- |
| `m:get(x,y)` | Return the current tile index and flip flags as two values. |
| `m:count(index)` | Count visible grid cells with this index, including flips. |
| `m:set(x,y,index,flags)` | Place a tile or clear the cell with index 0. Flags default to 0. |
| `m:fill(x,y,w,h,index,flags)` | Fill a rectangle measured in cells. |
| `m:replace(old,new)` | Replace all matching indices, preserving flip flags unless clearing. |
| `m:copy(x,y,w,h,toX,toY)` | Copy a rectangle including flags. Overlapping copies read the original block. |

Combine `app.pixelColor.TILE_XFLIP`, `TILE_YFLIP` and `TILE_DFLIP` with
Lua's bitwise OR operator. Regions must fit the grid. A selection or
temporary mask limits writes to cells whose center pixel is selected,
clamped to the canvas at partial edges. Reads still cover the whole grid.

Tile edits use the structural snapshot described above and check map
references and tileset pixels before Review, export or Apply. Large
maps and tilesets use extra memory. Each tile axis is limited to 65,535
pixels. Each tile image or working map can hold up to 33,554,432 pixels
or cells respectively.

## Animate and play a preview

With extension 0.6.0 or later, an agent can generate an animation and
start playback in the panel with one `run`. On a blank 48×48 RGB sprite
with one frame and no selection, try the [bouncing jelly](examples/bounce.lua).
It draws nine poses on separate body and shadow layers, holds the top
of the jump and uses a ping-pong tag for the return trip.

```sh
python3 -c 'import json,sys; print(json.dumps(dict(op="run",play="tag",frame=2,args={"height":20},program=sys.stdin.read())))' < docs/examples/bounce.lua | python3 misc/agent-control.py
```

The reply contains the usual summary, change count and preview ID.
Playback stays local and writes no PNGs unless you also request
`"render":true`. Apply saves the entire edit in one Undo step. Discard
leaves the original sprite alone.

| Staging call | Effect |
| --- | --- |
| `stage.duration(frame, ms)` | Set an integer duration of 1 to 65,535 milliseconds. Native `Frame.duration` reads seconds. |
| `stage.retime(options)` | Adjust all frame durations in a tag, frame range or the whole animation. |
| `stage.newTag(name, first, last, options)` | Mark an inclusive range. Return a handle for other tag calls in the same run. |
| `stage.tag(tag, patch)` | Change fields on a native tag or a new tag handle. |
| `stage.deleteTag(tag)` | Remove the tag and keep the frames. |

The optional tag options table accepts `aniDir`, `repeats`, `color` and
`data` (UTF-8 text).
Patches can also set `name`, `fromFrame` and `toFrame`. A changed patch
counts once. Directions are `AniDir.FORWARD`, `AniDir.REVERSE`,
`AniDir.PING_PONG` and `AniDir.PING_PONG_REVERSE`. Repeats range from 0
to 65,535. Use a native `Color` for the timeline label.

These calls follow the same order as structural edits. Create the frames
before adding the tag to keep later insertions from extending its range.
For example, this program adjusts a tag and slows the last frame.

```lua
local tag = assert(sprite.tags[1], "Choose a sprite with a tag")
stage.tag(tag, {name="Turn", aniDir=AniDir.PING_PONG, repeats=2})
stage.duration(tag.toFrame.frameNumber, 180)
return "Play Turn forward and back"
```

### Retime an animation

With extension 0.18.0 or later, `stage.retime(args)` calculates new
durations inside Aseprite. For example, suppose the Walk tag spans
frames 2–4 with durations of 100, 200 and 100 ms. Preview a 1,001 ms
version and play the tag in the panel.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.retime(args)","args":{"tag":"Walk","total":1001},"play":"tag","frame":3}'
```

The preview uses 250, 501 and 250 ms. The longer middle pose keeps its
relative emphasis. The reply includes the before and after totals,
the number of changed durations and a preview ID. Apply commits the
timing edits in one Undo step. Artwork, links and tags stay intact.

To preview the original span at twice its speed, run this alternative
before applying. A new run replaces the pending preview.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.retime(args)","args":{"from":2,"to":4,"speed":2},"render":true,"view":"stats","frame":3}'
```

Choose a unique `tag` or inclusive `from` and `to` frame numbers starting
at 1. Omit the range to use the whole timeline. Choose one timing mode.

| Option | Effect |
| --- | --- |
| `total` | Set the exact duration in whole milliseconds, scaling existing holds proportionally. |
| `speed` | Divide the original total by this positive factor and round once to the nearest millisecond. Use `2` for double speed or `0.5` for half speed. |
| `ms` | Give every frame the same whole number of milliseconds. |
| `fps` | Set a uniform frame rate. Aseprite stores whole milliseconds, so 24 fps uses a mix of 41 and 42 ms and takes exactly one second for 24 frames. |

Each frame counts once in timeline order, including empty frames.
Ping-pong direction and repeats affect playback only. Timing is shared
by all layers, so all layers and groups must be editable. The top-level
`frame` selects the frame to review or the tag to play. It does not
change the range being retimed.

Each frame must last 1–65,535 ms. Proportional retiming holds frames
at those limits when necessary and distributes the remaining time
across the other frames. Impossible totals and frame rates fail
before a preview ID is issued. Rounding is cumulative so individual
rounding errors do not add up over a long clip.

Retiming uses earlier staged edits, including new frames, imported
tags and previous timing changes. Each changed duration counts once
per pass. Use [inspection](#inspect-sprite-quality) with the same
range to check the final `duration_ms`. Place cleanup last.

### Tween a cel

With extension 0.11.0 or later, `stage.tween(cel, options)` inserts poses
after an existing cel and returns the first and last frame numbers.
**The source counts as the first pose.** Later frames shift forward.
The original artwork stays in place, and each generated pose is independently
editable. Other layers hold their artwork using native frame duplication.

For example, on a sprite with one frame and at least 32 pixels of free
space to the right of the artwork, preview a slide that slows to a stop.

```sh
python3 misc/agent-control.py '{"op":"run","play":"all","args":{"frames":8,"dx":32,"ease":"out","ms":75},"program":"local a,b=stage.tween(app.cel,args) return \"Slide on frames \"..a..\" to \"..b"}'
```

| Option | Effect |
| --- | --- |
| `frames` | Required total number of poses, at least 2. The resulting timeline must fit the 65,535-frame limit of the Aseprite file format. |
| `dx`, `dy` | Final displacement in whole pixels from the original. Positive values move right and down. |
| `rotate` | Total clockwise rotation in degrees. Negative values turn counterclockwise. A full 360 makes a complete turn. |
| `scale` | Positive final size multiplier. The default is 1. |
| `ease` | `"linear"` (default), `"in"` to accelerate, `"out"` to decelerate or `"inOut"` for both. These curves apply to movement, rotation and scale. |
| `ms` | Optional duration per pose in whole milliseconds, including the first. Omit to inherit the source duration. |
| `anchor` | Align the transformed box to `"center"` (default) or `"topLeft"` before moving it. |
| `clip` | Set to `true` to allow partial cropping. Losing the entire subject on any pose rejects the preview. |

Each pose samples the original pixels with nearest-neighbor interpolation.
The active, staged or temporary selection limits the moving pixels. With
no selection the box fits the cel's on-canvas artwork. Use a regular
raster cel with nontransparent content. As with other frame insertions,
all layers must be editable. Keep the source image, position and frame
slot unchanged in this run. Add any tag after generating its frames.

For a complete example, apply [mint-potion.lua](examples/mint-potion.lua)
on a blank **96×64 RGB sprite** with no selection. Then run
[potion-flight.lua](examples/potion-flight.lua) on that cel. It adds a
sky layer and moves, grows and rotates the potion over 17 poses.

```sh
python3 -c 'import json,sys; print(json.dumps(dict(op="run",play="tag",frame=1,program=sys.stdin.read())))' < docs/examples/potion-flight.lua | python3 misc/agent-control.py
```

The example stages 20 changes in one Undo step. It adds a layer and cel,
inserts 16 frames, changes the source duration and creates a ping-pong
tag. Playback and the generated images stay inside Aseprite. Long tweens
on large sprites can use substantial memory while the preview is pending.

### Playback controls

* **Play all** or `"play":"all"` loops forward from frame 1 using the
  frame durations and ignoring tags.
* **Play tag** or `"play":"tag"` plays the shortest tag containing the
  chosen frame, starting at the endpoint set by its direction. In a
  request, set `frame` or use the editor's active frame by default.
  Only the selected tag controls playback. Zero repeats loops continuously.
  Each ping-pong pass counts once and shares its turning frame with the
  next pass.
* The buttons play the pending preview or the live sprite when no preview
  is pending. **Stop playback** keeps the preview available. Review, Apply,
  Discard and new requests also stop playback.

The panel snapshots the chosen range when playback starts, using small
frame images and reducing their resolution for long clips. Preparing a
large animation can briefly block the editor. Display timing depends on
the UI timer. The active frame stays put and Apply checks for edits again.

## Import sprite sheets

Open an RGB sprite the size of **one frame**. Start with a blank sprite
for a new animation. With extension 0.16.0 or later, the program below
reads a PNG once, slices it locally and plays the preview. Replace the
path with a file accessible to Aseprite. The editor may prompt for read
access.

For example, use a 16×16 canvas and a 67×33 PNG with four columns, two
rows and one pixel between cells. The first row becomes Walk and the
second becomes Jump. The eight frames play for 640 ms in total.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.importSheet(args)","args":{"file":"/art/Moves.png","padding":1,"tags":["Walk","Jump"],"ms":80},"play":"all"}'
```

For a sheet [exported by Agent Control](#export-sprite-sheets-and-gifs),
pass the JSON file instead. Leave its PNG beside it. This command also
checks the proposed timeline without sending any pixels to the client.

```sh
python3 misc/agent-control.py '{"op":"run","program":"stage.importSheet(args)","args":{"file":"/art/Moves.json"},"inspect":{"limit":0}}'
```

The importer uses Aseprite's JSON **array** order, frame rectangles,
trim offsets, durations and tag ranges. It restores tag directions,
repeat counts, colors and text. Rotated cells and JSON hash layouts
are unsupported. A sheet contains flattened artwork, so importing it
creates a new top layer with one independent cel per frame, including
blank frames. Existing layers and tag ranges stay intact.

| Option | Meaning |
| --- | --- |
| `file` | Path to a PNG or JSON file. Aseprite resolves indexed PNG colors using the source palette. |
| `image` | In Lua, supply a native `Image` in place of `file`. Its color mode and transparent index must match the destination. Indexed images use the destination palettes. |
| `name` | Name of the new layer. Defaults to the file title or `Imported`. |
| `start` | First destination frame, starting at 1 (default). Use `#sprite.frames+1` to append. |
| `ms` | Optional duration for every imported frame, from 1 to 65,535 ms. Overrides JSON timing. A grid keeps existing timings and adds frames at 100 ms by default. |

These additional options apply only to PNG and native image grids.

| Option | Meaning |
| --- | --- |
| `width`, `height` | Cell size in pixels, defaulting to the destination canvas. Smaller cells sit at the top left. |
| `x`, `y`, `padding` | Starting pixel and gap between cells on both axes. Each defaults to 0. |
| `columns`, `rows` | Grid dimensions. By default the importer takes all complete cells that fit. |
| `order` | Read across `"rows"` (default) or down `"columns"`. |
| `count` | Stop after this many cells, for example to omit unused slots in the last row. |
| `tag` or `tags` | One tag name for the whole import or an array of names, one per imported row or column in reading order. |

`local first,last,layer = stage.importSheet(args)` returns the inclusive
frame numbers and a layer handle for later staging calls. The reply
counts layer, frame, cel, timing and tag edits separately. Frame timing
affects all layers. Appending frames or setting durations requires all
layers and groups to be editable. Use the [preview ID](#preview-and-apply)
to review, apply or discard. Review and Apply reuse the frozen artwork
even if the source file changes. Run again to pick up file changes.

The canvas must fit every frame. The timeline can have up to 65,535
frames. The PNG and the total area of the imported cells each have a
limit of 33,554,432 pixels. The same limit applies to newly generated
background pixels. JSON metadata is limited to 16 MiB.

## Export sprite sheets and GIFs

With extension 0.12.0 or later, one `export` request can write a PNG
sheet, Aseprite JSON metadata and a looping GIF. The agent receives the
output folder, filenames and counts. All the pixels and per-frame
metadata stay on disk.

Export the live sprite, or replace `<id>` with the preview ID from the
[potion flight example](#tween-a-cel) to export the proposed animation.

```sh
# Live artwork, with one PNG and one JSON file.
python3 misc/agent-control.py '{"op":"export","name":"Walk"}'

# Pending animation, with a five-column sheet, JSON and GIF.
python3 misc/agent-control.py '{"op":"export","name":"Flight","preview_id":"<id>","tag":"Flight","format":"both","columns":5,"padding":1,"scale":2}'
```

**Export writes files immediately.** With a preview ID, the extension
checks the pending targets and renders the frozen edits on a copy. You
can still Apply or Discard after export. Omitting the ID always exports
the active live sprite. Export leaves the document and its Undo history
alone. Discard, Undo and closing the panel leave exported files in place.

| Field | Meaning |
| --- | --- |
| `name` | Required filename stem, such as `Walk`. Aseprite creates a fresh folder of the same name and rejects an existing destination. |
| `directory` | Existing absolute parent directory. Defaults to the session folder, which may be temporary. Use a project folder to keep the files. |
| `format` | `"sheet"` (default) writes PNG and JSON, `"gif"` writes a GIF, and `"both"` writes all three. |
| `tag` | Select a unique tag by exact name. For GIF playback this also sets the direction. |
| `from`, `to` | Inclusive one-based range. Omitted endpoints default to the start and end of the timeline. Use a range or a tag, never both. |
| `scale` | Positive integer zoom with nearest-neighbor sampling. Defaults to 1. |
| `columns` | Sheet columns, from 1 to the number of source frames. Defaults to the square root of that count rounded up. |
| `padding` | Transparent gap between sheet cells in output pixels, from 0 (default) to 100. |

For example, exporting the applied Flight tag to `/art` with the same
settings returns a reply like this.

```json
{"ok":true,"directory":"/art/Flight","sheet":"Flight.png","data":"Flight.json","gif":"Flight.gif","frames":17,"gif_frames":32,"width":964,"height":515}
```

Join each filename to the returned `directory`. A staged export also
echoes `preview_id`. The sheet uses the visible composite in timeline
order, left to right and then down. Blank frames and duplicate exposures
each get their own cell. The JSON `frames` array gives pixel rectangles
and durations in milliseconds. `meta.frameTags` includes fully contained
tags with zero-based endpoints relative to the exported range.

A GIF loops one cycle. A named tag can reverse or ping-pong, with each
turning frame shown once. The sheet metadata retains tag repeat counts.
A full timeline or numeric range plays forward. GIF supports up to 256
colors per frame and binary transparency. The exporter rounds GIF delays
down to 10 ms increments with a 20 ms minimum. It temporarily sets the GIF
encoder to loop without an options dialog and restores those settings
afterward. Aseprite may still ask for file access.

To bound memory use, each scaled frame can be at most 65,535 pixels on
either axis. The sheet including padding, or the combined source frames
for GIF alone, can contain up to 33,554,432 pixels. Reduce the scale or
export a shorter range for larger animations.

### Batch export assets

With 0.19.0, add any of `tags`, `layers` or `variants` to an export.
For example, export each animation tag facing both ways, or split
one tag into separate equipment and body sheets.

```sh
python3 misc/agent-control.py '{"op":"export","name":"Animations","tags":true,"variants":["original","flipX"],"format":"both"}'
python3 misc/agent-control.py '{"op":"export","name":"Parts","tag":"Walk","layers":["Body","Hat"]}'
```

| Field | Choices |
| --- | --- |
| `tags` | `true` for every tag or an array of names or one-based indices. Omit `tag`, `from` and `to` when using this field. |
| `layers` | `true` for every non-group layer, or an array of layer or group names or one-based indices from [structure inspection](#inspect-loops-and-sprite-structure). Omit for the visible composite. |
| `variants` | An array chosen from `"original"`, `"flipX"`, `"flipY"`, `"flipXY"`. Flips mirror the entire canvas before scaling. The default is the original only. |

Each array must be nonempty with distinct entries. Names must resolve
uniquely. The exporter produces one asset for each combination, up to
256 assets. Each uses the selected format and the usual size limits.
An explicit `columns` must fit the shortest clip. Selected layers and
their ancestors are shown on a disposable copy, even when hidden.
Selecting a group preserves the visibility of its children.

The reply gives `directory`, `assets` (count), `frames` (total source
exposures) and `manifest` (`manifest.json`). The manifest's `assets`
array maps numbered, filesystem-safe filenames to the original labels,
indices where selected, variant and per-asset counts. A preview export
uses the proposed layer and tag order. The exporter processes one asset
at a time and publishes the folder only after all files pass validation.
For a large batch, increase the client's `--timeout`.

## Draw on a cel

In an RGB sprite with an active raster cel, this request previews a
shaded circle with a one-pixel outline.

```sh
python3 misc/agent-control.py <<'JSON'
{
  "op": "run",
  "render": true,
  "args": {"x": 15, "y": 15},
  "program": "local rgb=app.pixelColor.rgba stage.draw(app.cel,function(d) d:circle(args.x,args.y,8,rgb(95,210,255),true) d:shade(args.x-8,args.y-8,17,17,{rgb(95,210,255),rgb(39,104,232),rgb(45,34,124)}) d:outline(rgb(24,16,54)) end) return 'Shaded circle'"
}
JSON
```

Coordinates are zero-based integers relative to the sprite. Writes clip
to the canvas and active selection, including holes. A cropped cel can
grow to fit new paint. The original bounds and any off-canvas pixels
are preserved. The cel must intersect the canvas. Apply checks the
canvas size and selection as well as the original cel data.

Use native pixel integers for colors. In RGB use
`app.pixelColor.rgba(r,g,b,a)`, in grayscale use
`app.pixelColor.graya(value,a)`, and in indexed mode use palette indices.
Writes replace pixels, including their alpha. A ramp is an ordered array
of at least two colors. Gradients use only the supplied colors, with
axis `"y"` by default or `"x"` for horizontal shading.

| Inside the callback | Effect |
| --- | --- |
| `d:get(x,y)` | Read a staged pixel, or `nil` outside the canvas. |
| `d:pixel(x,y,c)` | Set one pixel. |
| `d:line(x,y,x2,y2,c)` | Draw a one-pixel line including both endpoints. |
| `d:curve(x,y,cx,cy,x2,y2,c)` | Draw a quadratic Bézier with control point `(cx,cy)`. |
| `d:rect(x,y,w,h,c,filled)` | Draw a rectangle. Omit `filled` for a border. |
| `d:ellipse(x,y,w,h,c,filled)` | Draw an ellipse inside the given rectangle. |
| `d:circle(x,y,r,c,filled)` | Draw a circle centered at `(x,y)`. |
| `d:fill(x,y,c)` | Flood fill matching pixels connected by shared edges. |
| `d:outline(c,diagonal)` | Outline nontransparent artwork by one pixel. Pass `true` to include diagonal neighbors. |
| `d:gradient(x,y,w,h,ramp,axis)` | Paint a stepped gradient across the rectangle. |
| `d:shade(x,y,w,h,ramp,axis)` | Paint the gradient only over nontransparent pixels. |

For a complete example, open a blank 32×32 RGB sprite with no selection
and preview the [mint potion](examples/mint-potion.lua) from the repository root.

```sh
python3 -c 'import json,sys; print(json.dumps(dict(op="run",render=True,program=sys.stdin.read())))' < docs/examples/mint-potion.lua | python3 misc/agent-control.py
```

## Connect another client

An MCP tool can forward the same JSON requests to
[`misc/agent-control.py`](../misc/agent-control.py) on stdin. The
[token benchmark](#measure-token-costs) compares this interface with
named operations that an MCP client could use.

The client publishes a file named `<id>.request` by atomic rename, where
`<id>` is 32 hexadecimal digits unique to that call. Aseprite claims it
and publishes `<id>.response` in the same folder. The client reads and
removes the response. This file ID is independent of the preview ID.
After 30 seconds (configurable with `--timeout`), the client cancels a
queued request. If Aseprite already claimed it, check the editor before
retrying.

## Measure token costs

Use the [benchmark](../misc/agent-control-benchmark.py) to decide when
it pays to send a program. It runs Aseprite in batch mode with temporary
preferences and generated sprites. It makes no model calls and does
not need an open editor. Only the benchmark needs `tiktoken`. The first
run may download the selected encoding.

```sh
export ASEPRITE="$PWD/build/agent-gui/bin/aseprite"  # Adjust for your build.
python3 -m venv build/agent-bench-env
build/agent-bench-env/bin/python -m pip install tiktoken
build/agent-bench-env/bin/python misc/agent-control-benchmark.py
```

The [Aseprite test](../tests/scripts/agent_control_benchmark.lua) prefixes
layer names with `Walk `, skipping every fourth layer that already has it.
It also replaces the most frequent opaque palette index in each frame
of an 8×8 animation. Each method previews and applies the edit through
the real session. The test checks the initial names or pixels, the final
result and restoration with one Undo before trying the next method.

| Method | Messages sent to the editor |
| --- | --- |
| Lua | Send the program and arguments, then Apply. |
| Batch | Read all names or sparse frame histograms, send one array of edits, then Apply. |
| Dedicated | Call a preinstalled operation for the exact task with arguments, then Apply. |

The two named interfaces exist only in the benchmark. MCP can carry
any of the three interfaces. These results measure how much data the
model exchanges. They exclude tool schemas, transport framing, prompts,
repeated history, caching, reasoning and images.

### Example results

Each cell counts tokens in compact JSON requests and replies with
`o200k_base`. The benchmark substitutes the same UUID for each random
preview ID after executing the real calls.

| Task | Size | Lua | Batch | Dedicated |
| --- | ---: | ---: | ---: | ---: |
| Layers | 1 | 160 | 117 | 94 |
| Layers | 8 | 160 | 182 | 94 |
| Layers | 32 | 160 | 404 | 94 |
| Layers | 128 | 160 | 1,292 | 94 |
| Frames | 1 | 231 | 125 | 96 |
| Frames | 8 | 231 | 223 | 96 |
| Frames | 32 | 231 | 559 | 96 |
| Frames | 128 | 231 | 1,903 | 96 |

In these examples Lua first uses fewer tokens than batching at 6 layers
and 9 frames. A dedicated operation costs the fewest tokens when one
exists. The crossover depends on the program, data and tokenizer.

With `--color-helpers`, the frame program uses `stage.histogram` and
`stage.replace`. It takes **141 tokens** for the same preview and Apply
at each size shown, down 39% from 231. It first beats batching at three
frames (153 tokens). The layer task and both named interfaces stay the same.

```sh
build/agent-bench-env/bin/python misc/agent-control-benchmark.py --color-helpers --sizes 1 2 3 8 32 128
```

Use `--rates INPUT OUTPUT` for prices per million tokens. Each reply counts
once as model input and each request once as model output. The example
below uses illustrative rates of 1 and 4. Replace them with your prices.
Use `--json` to audit individual messages and input/output counts.

```sh
build/agent-bench-env/bin/python misc/agent-control-benchmark.py --sizes 5 6 8 9 128 --rates 1 4
build/agent-bench-env/bin/python misc/agent-control-benchmark.py --encoding o200k_base --json > build/agent-control-benchmark.json
```

## Test

Run `python3 tests/agent_control_client.py` to test the local program
library, canvas launcher and skill entry points.
With `ASEPRITE` set to the absolute path of a scripting-enabled executable,
run `cd tests && bash run-tests.sh agent_control`. The test exercises
the live Lua API, preview validation, the file exchange, frame rendering,
PNG cleanup and Undo/Redo. It compares the proposed frame with the
rendered result after Apply. The animation test compares the bounce
example with the applied composite and timing. Import tests cover grids,
trimmed frames, indexed PNGs and a JSON round trip with timing and tags.
Export tests reopen PNGs and GIFs, check metadata, and exercise stale
previews, destination collisions and cancelled writes. Tilemap tests cover shared tilesets,
flips, cropped cels, masks, stale content and the creek example.
Inspection tests compare staged and applied reports, including keyed
palettes and nonconsecutive repeats. Cleanup tests cover selections,
linked cels, hold timing, tag boundaries, indexed remapping and Undo.
Alignment tests cover grouped poses, clipped pixels, linked positions,
reference frames and median baselines. Retiming tests check exact totals,
speed, fractional frame rates, playback order and native limits.
Tests also check loop seams, paged layer inventories, composable raster
edits, linked images, mirrored exports and cleanup after a batch failure.
The startup test drives the
panel callbacks in batch mode to check launch, playback, cancellation
and cleanup.
