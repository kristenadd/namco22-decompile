-- play.lua: MAME autoboot script that plays Air Combat while the debugger traces it (aircomb/tools/mame/trace.sh): the
-- coverage of the two 68000s (the lifter's seeds), the C67 master/slave DSPs, the 6809 and the C68 comes from these sessions.
--   SCENARIO=attract  boot and attract mode only
--   SCENARIO=play     coined games: the stick swung, the throttle moved, trigger / missile / view held now and then (default)
--   SCENARIO=test     the operator test mode (the Service Button switch on): every page the stick and buttons reach
-- FRAMES=n ends the session after n frames. SNAP=1 saves a snapshot every 600 frames.
local scenario = os.getenv("SCENARIO") or "play"
local frames = tonumber(os.getenv("FRAMES") or "21600")
local ports = manager.machine.ioport.ports
local function fld(port, name) return ports[port] and ports[port].fields[name] end
local coin, start, test = fld(":MCUC", "Coin 1"), fld(":MCUB", "1 Player Start"), fld(":MCUC", "Service Button")
local sx, sy, sz = fld(":AN1", "AD Stick X"), fld(":AN2", "AD Stick Y"), fld(":AN3", "AD Stick Z")
local b = {}
for i = 1, 6 do b[i] = fld(":MCUH", "P1 Button " .. i) end
local f = 0
local function set(field, v) if field then field:set_value(v) end end
-- the traces (trace.sh sets TRACE): every CPU from TRACE_FROM, the two DSPs only for DSP_FRAMES frames
local dbg = os.getenv("TRACE") and manager.machine.debugger
local trace_from = tonumber(os.getenv("TRACE_FROM") or "0")
local dsp_frames = tonumber(os.getenv("DSP_FRAMES") or "300")
local cpus = { main = "maincpu", slave = "slave", snd = "audiocpu", c68 = "c68mcu:mcu",
               dspm = "namcos21dsp_c67:dspmaster", dsps = "namcos21dsp_c67:dspslave0" }
emu.register_frame_done(function()
  f = f + 1
  local t = f
  if dbg and t == trace_from + 1 then
    for file, cpu in pairs(cpus) do dbg:command("trace " .. file .. ".tr," .. cpu .. ",noloop") end
  end
  if dbg and t == trace_from + 1 + dsp_frames then
    dbg:command("trace off,namcos21dsp_c67:dspmaster"); dbg:command("trace off,namcos21dsp_c67:dspslave0")
  end
  if scenario == "play" then
    local c = t % 3600 - 1200                                                -- four coins a minute: a credit (the game, and continues)
    set(coin, (c >= 0 and c < 120 and c % 30 < 6) and 1 or 0)
    set(start, (t % 300 >= 100 and t % 300 < 106) and 1 or 0)               -- start / confirm often
    set(sx, math.floor(128 + (math.sin(t / 53) * 0.7 + math.sin(t / 11) * 0.2) * 60))
    set(sy, math.floor(128 + math.sin(t / 71) * 100))
    set(sz, math.floor(128 + math.sin(t / 400) * 60))
    set(b[1], (t % 40) < 12 and 1 or 0)                                      -- trigger
    set(b[2], (t % 333) < 5 and 1 or 0)
    set(b[3], (t % 777) < 5 and 1 or 0)
    set(b[4], (t % 1111) < 5 and 1 or 0)
    set(b[5], (t % 1999) < 5 and 1 or 0)
    set(b[6], (t % 2333) < 5 and 1 or 0)
  elseif scenario == "test" then
    set(test, (t > 600 and t < frames - 600) and 1 or 0)
    set(sx, math.floor(128 + math.sin(t / 90) * 60))
    set(sy, math.floor(128 + math.sin(t / 130) * 100))
    for i = 1, 6 do set(b[i], ((t + i * 97) % (150 + 37 * i)) < 6 and 1 or 0) end
    set(start, (t % 211) < 6 and 1 or 0)
    set(coin, (t % 500) == 250 and 1 or 0)
  end
  if os.getenv("SNAP") and t % 600 == 0 then manager.machine.video:snapshot() end
  if t >= frames then manager.machine:exit() end
end)
