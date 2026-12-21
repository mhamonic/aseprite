-- Use an unlinked RGB cel with a clear margin and no selection.
local cel = assert(app.cel, "Select a cel")
assert(sprite.colorMode == ColorMode.RGB, "Expected an RGB sprite")
assert(sprite.selection.bounds.isEmpty, "Clear the selection first")
local moved = stage.transform(cel,{dx=args.dx,dy=args.dy})
if moved == 0 then return "Empty cel" end
local _,ink = stage.histogram(cel)
local n = stage.replace(cel,ink,app.pixelColor.rgba(args.r,args.g,args.b))
stage.draw(cel,function(d) d:outline(app.pixelColor.rgba(24,16,54)) end)
return moved.." moved, "..n.." recolored"
