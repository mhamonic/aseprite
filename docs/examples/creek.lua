-- Start with a blank 256x160 RGB sprite and no selection.
assert(sprite.width==256 and sprite.height==160 and sprite.colorMode==ColorMode.RGB)
local layer = stage.newTilemap("Creek",16,16)
local rgb = app.pixelColor.rgba
local lawn, light, shade = rgb(139,196,91),rgb(193,222,105),rgb(84,165,86)
local pine, dark, gold = rgb(40,131,91),rgb(30,78,75),rgb(255,207,83)
local water, deep, foam = rgb(43,169,190),rgb(34,119,164),rgb(140,233,215)
local bark, plank, sun = rgb(110,66,53),rgb(203,122,68),rgb(255,186,89)
local function grass(d)
  d:rect(0,0,16,16,lawn,true)
  d:line(2,5,3,6,shade)
  d:line(4,5,4,4,light)
  d:line(11,12,13,12,light)
end

local field = stage.newTile(layer,grass)
local flowers = stage.newTile(layer,function(d)
  grass(d)
  for _,p in ipairs{{4,10},{9,5},{13,11}} do
    d:line(p[1],p[2],p[1],p[2]+2,pine)
    d:circle(p[1],p[2],1,rgb(255,250,200),true)
    d:pixel(p[1],p[2],gold)
  end
end)
local tree = stage.newTile(layer,function(d)
  grass(d)
  d:ellipse(1,10,15,6,shade,true)
  d:rect(6,11,4,4,bark,true)
  d:line(7,12,7,13,plank)
  for y=0,11 do
    local r = 1+y//2-y%4//3
    d:line(7-r,y+1,8+r,y+1,dark)
    d:line(7-r,y,8+r,y,pine)
    d:line(7-r,y,7+y%3,y,shade)
    if y%4==0 then d:line(7-r,y,7,y,light) end
  end
end)
local rock = stage.newTile(layer,function(d)
  grass(d)
  d:ellipse(2,7,13,6,shade,true)
  d:ellipse(3,5,10,7,rgb(78,97,111),true)
  d:ellipse(3,4,9,6,rgb(147,161,148),true)
  d:line(5,5,9,5,rgb(215,215,170))
end)
local road = stage.newTile(layer,function(d)
  grass(d)
  d:rect(0,2,16,12,rgb(210,154,85),true)
  d:rect(0,3,16,10,rgb(251,206,128),true)
  d:line(3,8,5,8,sun)
  d:line(9,5,12,5,rgb(255,229,150))
  d:line(12,11,13,11,plank)
  d:line(1,2,4,2,lawn)
end)
local function river(d)
  d:rect(0,0,16,16,water,true)
  d:line(3,4,8,4,rgb(75,202,202))
  d:line(0,12,3,12,deep)
  d:line(12,11,15,11,deep)
end
local ripple = stage.newTile(layer,function(d)
  river(d)
  d:line(4,7,9,7,foam)
  d:line(9,6,11,6,foam)
  d:pixel(12,8,foam)
end)
local stream = stage.newTile(layer,river)
local bank = stage.newTile(layer,function(d)
  river(d)
  for y=0,15 do
    local edge = 6+math.floor(2*math.sin(y*math.pi/8))
    d:line(0,y,edge+3,y,deep)
    d:line(0,y,edge+1,y,bark)
    d:line(0,y,edge,y,shade)
    d:line(0,y,edge-1,y,lawn)
    if y%6<3 then d:pixel(edge+4,y,foam) end
  end
end)
local bridge = stage.newTile(layer,function(d)
  d:rect(0,0,16,16,bark,true)
  for x=0,15,4 do
    d:rect(x,2,3,11,plank,true)
    d:line(x,2,x,11,sun)
    for y=3,11,8 do d:pixel(x+1,y,bark) end
  end
  for y=0,12,12 do
    d:line(0,y+1,15,y+1,sun)
    d:rect(5,y,5,4,bark,true)
    d:rect(6,y,3,3,plank,true)
    d:line(6,y,8,y,sun)
  end
end)

local flip = app.pixelColor.TILE_XFLIP
local cells = stage.newTileCel(layer,1,function(m)
  local meadow = {tree,field,field,flowers,field,rock,tree,flowers,field}
  for y=0,m.height-1 do
    for x=0,m.width-1 do
      local k = (x*x+3*y*y+5*x*y+7*y+x)%#meadow+1
      local tile = (x==0 or x==15 or y==0 or y==9) and tree or meadow[k]
      m:set(x,y,tile)
    end
    m:set(6,y,bank)
    m:set(9,y,bank,flip)
    m:set(7,y,y%3==0 and ripple or stream)
    m:set(8,y,y%3==1 and ripple or stream,flip)
  end
  m:fill(0,4,16,1,road)
  m:fill(6,4,4,1,bridge)
end)
return cells.." cells, "..bridge.." tiles"
