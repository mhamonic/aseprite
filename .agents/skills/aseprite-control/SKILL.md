---
name: aseprite-control
description: Create, inspect, edit, animate or export sprite artwork in a live Aseprite editor using Agent Control. Skip for work on Aseprite source code.
---

Use this skill directly for routine work. One operator per editor session. Set `A` to the absolute path of [scripts/ase.py](scripts/ase.py) beside this skill. Run `python3 "$A"` from the user's project.

## Connect

Use a supplied `--session PATH` or `ASEPRITE_AGENT_DIR`. For existing unsaved work, use the editor's **File → Agent Control → Start → Copy session path** if needed. Never scan for sessions.

For an existing file, `--launch FILE` opens a new editor. For new artwork use `--new 32x32` at the requested size. Both print a private path. Pass it to subsequent calls even across fresh shells. Keep it out of shared files. Set `ASEPRITE` to override the checkout's GUI build.

## Work locally

Pass one JSON object as an argument or stdin. Pick only what the task needs.

- Inspect unknowns with `{"op":"inspect","checks":["structure"],"limit":2}` or `{"op":"inspect","tag":"Walk","checks":["loop"],"limit":1}`. Set limit 0 for totals.
- Combine edits and verification. `{"op":"run","program":"stage.retime(args)","args":{"tag":"Walk","total":600},"inspect":{"tag":"Walk","checks":["loop"],"limit":0}}`
- Loop over native objects in Lua. Use `stage.*` for edits, `stage.copy(cel)` for staged pixels. Direct writes bypass preview and Undo. Run only trusted code. Return a short string or omit it. For a repeated program use `--save-script NAME FILE` once, then replace `program` with `"script":"NAME"`.
- For visual work, include `"render":true,"max_size":192` in run and view the returned PNG. For counts use `"render":true,"view":"stats"`. Review a crop with `{"op":"render","preview_id":"ID","view":"compare","region":"changes","max_size":256}`. Frames start at 1, pixels at 0.

A new run replaces the only preview even on failure. For preview-only work return its ID. For authorized edits verify the result, then send `{"op":"apply","preview_id":"ID"}` once. Apply groups changes in one Undo step and leaves the document unsaved. Use `"op":"discard"` with the ID to cancel. Reinspect stale data. After a claimed timeout check the editor before retrying. Export writes immediately. Use a fresh `name`, an absolute project `directory` and the ID for staged output.

## Load details on demand

For original sprites or motion, see [artwork](references/artwork.md). For API details use `python3 "$A" --guide TOPIC`. Topics include start, scripts, inspect, loop, render, compose, draw, colors, mask, transform, layers, tiles, tags, retime, align, tween, play, cleanup, import, export and batch.
