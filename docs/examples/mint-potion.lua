local rgb = app.pixelColor.rgba
local ink, glass, white = rgb(31,20,64), rgb(90,97,171), rgb(236,255,245)
local rim, gold = rgb(151,199,255), rgb(255,188,94)
local water = {rgb(71,248,210), rgb(26,182,202), rgb(44,107,190), rgb(77,59,155)}
stage.draw(app.cel, function(d)
  d:circle(15,19,10,glass,true)
  d:rect(12,6,7,8,glass,true)
  d:circle(14,18,9,rim,true)
  d:shade(5,16,21,13,water)
  d:ellipse(6,15,19,4,water[1],true)
  d:ellipse(9,15,12,2,rgb(164,255,225),true)
  d:curve(7,14,9,11,12,11,white)
  d:line(7,16,7,18,white)
  d:curve(23,20,23,24,18,26,water[2])
  d:line(12,8,18,8,ink)
  d:rect(10,5,11,3,rim,true)
  d:rect(12,2,7,4,rgb(197,86,64),true)
  d:rect(12,2,7,2,gold,true)
  d:pixel(16,3,rgb(227,126,74))
  d:line(11,6,13,6,white)
  d:outline(ink)
  for _,p in ipairs{{3,9,gold},{26,6,gold},{18,21,white},{11,24,white}} do
    local x,y,c = table.unpack(p)
    d:line(x-1,y,x+1,y,c)
    d:line(x,y-1,x,y+1,c)
  end
end)
return "Mint potion"
