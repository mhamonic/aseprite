# Artwork and motion

For existing art, sample one representative frame or crop before drawing.
Preserve its silhouette, lighting, ramp, outline weight, pivot and transparent
index unless the task changes them. Use `stage.histogram(cel)` to choose from
existing colors inside Lua. Check the selection and linked cels before
deciding how broadly to edit.

## Build a pose

Choose a few value groups that read at native size. Place large connected
shapes first, then the shadow mass, contour breaks and sparse highlights.
Use repeated primitives or row spans in one callback. Keep independently
animated parts on separate layers. For example, on a blank 32×32 RGB sprite
with no selection, this draws a small raised button.

```lua
local rgb=app.pixelColor.rgba
local edge,shade,face,light=rgb(32,22,51),rgb(107,45,62),rgb(222,79,63),rgb(255,189,99)
local function button(d)
  d:ellipse(6,10,20,15,shade,true)
  d:ellipse(6,8,20,13,face,true)
  d:curve(9,13,12,9,18,10,light)
  d:outline(edge)
end
stage.draw(app.cel,button)
```

For an empty slot use `stage.newCel(layer,frame,button)`. For an existing
cel use `stage.draw`. A layer handle from `stage.newLayer` works in subsequent
structural calls. Use palette indices for indexed canvases.

## Check the result

Inspect one small render at sprite scale. Look for clipped edges, accidental
holes, isolated dots and lost contrast. For animation, check contacts and
extreme poses, keep planted feet stable and avoid a duplicated loop endpoint.
Use `stage.tween` for rigid movement and draw changing poses with keyed
callbacks. Check the relevant tag with `loop` and `empty`. A jump is a
lead to inspect, especially on a deliberate cut or a static backdrop.
Use panel playback for timing. Keep intentional holds and highlights
when considering cleanup. If a sheet is already requested, review its PNG
as a contact sheet instead of fetching every frame.
