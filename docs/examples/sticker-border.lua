-- Add a light border around the nontransparent art on an RGB cel.
assert(sprite.colorMode == ColorMode.RGB, "Open an RGB sprite")
local art = stage.mask(app.cel)
local border = stage.expand(art,args.radius or 1)
border:subtract(art)
if border.isEmpty then return "No room for a border" end
local n = stage.selection(border)
stage.draw(app.cel,function(d)
  d:rect(0,0,sprite.width,sprite.height,args.color or app.pixelColor.rgba(255,244,220),true)
end)
return n .. " border pixels"
