-- Apply mint-potion.lua to a blank 96x64 RGB sprite first.
local potion = assert(app.cel, "Select the potion cel")
local rgb = app.pixelColor.rgba
local sky = stage.newLayer("Twilight",sprite,1)
stage.newCel(sky,potion.frameNumber,function(d)
  local dark = rgb(25,22,68)
  d:gradient(0,0,96,64,{dark,dark,rgb(42,34,98),rgb(67,47,126),
                        rgb(100,64,146),rgb(155,82,155),rgb(234,132,144)})
  d:circle(81,10,6,rgb(255,222,154),true)
  d:circle(84,8,6,dark,true)
  for _,p in ipairs{{33,7},{43,15},{57,6},{68,13},{90,19},{7,38},{33,33},
                    {12,50},{25,43},{54,27},{82,49},{65,51},{48,46}} do
    d:pixel(p[1],p[2],rgb(208,201,254))
  end
  for _,p in ipairs{{-1,57,9},{12,61,8},{23,66,9},{39,69,11},{52,70,10},
                    {69,71,11},{83,66,8},{95,61,9}} do
    d:circle(p[1],p[2],p[3],rgb(246,171,187),true)
    d:circle(p[1],p[2]+2,p[3],rgb(108,75,168),true)
  end
end)
local first,last = stage.tween(potion,{
  frames=17,dx=54,dy=23,rotate=18,scale=1.3,ease="inOut",ms=60
})
stage.newTag("Flight",first,last,{aniDir=AniDir.PING_PONG})
return "Flight on frames " .. first .. " to " .. last
