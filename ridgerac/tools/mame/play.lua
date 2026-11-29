-- play.lua: MAME autoboot script that plays Ridge Racer while the debugger traces it (ridgerac/tools/mame/trace.sh):
-- the coverage of the 68020, the master DSP and the sound MCU comes from these sessions.
--   SCENARIO=attract  boot and attract mode only
--   SCENARIO=race     a coined race: gas held, the wheel swung, now and then the brake, gears up and down (default)
--   SCENARIO=test     the test menus: every page the wheel and gas reach
-- FRAMES=n ends the session after n frames; TRACE_FROM=n starts the 68020 trace at frame n (trace.sh traces the DSP and MCU from reset).
local scenario = os.getenv("SCENARIO") or "race"
local frames = tonumber(os.getenv("FRAMES") or "21600")
local ports = manager.machine.ioport.ports
local function fld(port, name) return ports[port] and ports[port].fields[name] end
local coin, test = fld(":INPUTS", "Coin 1"), fld(":DSW", "Test Mode")
local up, down = fld(":INPUTS", "Shift Up"), fld(":INPUTS", "Shift Down")
local wheel, gas, brake = fld(":ADC.0", "Steering Wheel"), fld(":ADC.1", "Gas Pedal"), fld(":ADC.2", "Brake Pedal")
local f = 0
-- the 68020 is traced from TRACE_FROM (default: after the boot-time memory tests, which would fill gigabytes and add nothing)
local trace_from = tonumber(os.getenv("TRACE_FROM") or "1500")
local dbg = manager.machine.debugger
local function set(field, v) if field then field:set_value(v) end end
emu.register_frame_done(function()
  f = f + 1
  local t = f
  if t == trace_from and dbg then dbg:command("trace main.tr,maincpu,noloop") end
  if scenario == "race" then
    set(coin, (t % 1800 >= 900 and t % 1800 < 906) and 1 or 0)              -- a coin every 30 s (the race and continues)
    local s = math.sin(t / 47) * 0.6 + math.sin(t / 13) * 0.25                -- swing the wheel
    set(wheel, math.floor(2048 + s * 1400))
    local braking = (t % 600) >= 540
    set(gas, braking and 0 or ((t % 240) < 200 and 1552 or 0))                -- pedal pumps: gas also confirms menus
    set(brake, braking and 1552 or 0)
    set(up, (t % 300) == 100 and 1 or 0); set(down, (t % 700) == 350 and 1 or 0)
  elseif scenario == "test" then
    set(test, t > 600 and 1 or 0)
    set(wheel, math.floor(2048 + math.sin(t / 90) * 1300))
    set(gas, (t % 120) < 8 and 1552 or 0)
    set(brake, (t % 400) < 8 and 1552 or 0)
    set(coin, (t % 500) == 250 and 1 or 0)
  end
  if os.getenv("SNAP") and t % 600 == 0 then manager.machine.video:snapshot() end
  if t >= frames then manager.machine:exit() end
end)
