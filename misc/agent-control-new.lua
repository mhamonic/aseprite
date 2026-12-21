-- Start a separate unsaved canvas so the first run can stage artwork.
local width = assert(tonumber(app.params.width))
local height = assert(tonumber(app.params.height))
Sprite(width, height, ColorMode.RGB)
