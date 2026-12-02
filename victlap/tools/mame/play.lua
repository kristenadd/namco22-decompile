-- play.lua: MAME autoboot script that plays Ace Driver: Victory Lap while the debugger traces it (victlap/tools/mame/trace.sh):
-- the coverage of the 68020, the master DSP and the sound MCU comes from these sessions. Ridge Racer's script with Ace Driver's
-- ports (INPUT_PORTS_START(acedrive): the Test switch is INPUTS 0x0400, the wheel 0x200..0xE00, gas 0..0x480, brake 0..0x240).
--   SCENARIO=attract  boot and attract mode only
--   SCENARIO=race     a coined race: gas held, the wheel swung, now and then the brake, gears up and down, the view changed (default)
--   SCENARIO=test     the test menus: every page the wheel and gas reach
--   SCENARIO=testseq  discover.sh's scripted test-menu run (ITEM=n picks the menu item), printing the test pages' state words
-- FRAMES=n ends the session after n frames; TRACE_FROM=n starts the 68020 trace at frame n (trace.sh traces the DSP and MCU from reset).
local scenario = os.getenv("SCENARIO") or "race"
local frames = tonumber(os.getenv("FRAMES") or "21600")
local ports = manager.machine.ioport.ports
local function fld(port, name) return ports[port] and ports[port].fields[name] end
local coin, test = fld(":INPUTS", "Coin 1"), fld(":INPUTS", "Service Mode")
local up, down, view = fld(":INPUTS", "Shift Up"), fld(":INPUTS", "Shift Down"), fld(":INPUTS", "View Change")
local wheel, gas, brake = fld(":ADC.0", "Steering Wheel"), fld(":ADC.1", "Gas Pedal"), fld(":ADC.2", "Brake Pedal")
local f = 0
local last_st
local GASV = tonumber(os.getenv("GASV") or "1152")     -- 0x480, the pedal fully down
local noshift = os.getenv("NOSHIFT")
local trace_from = tonumber(os.getenv("TRACE_FROM") or "1500")
local dbg = manager.machine.debugger
local function set(field, v) if field then field:set_value(v) end end
emu.register_frame_done(function()
  f = f + 1
  local t = f
  if t == trace_from and dbg then dbg:command("trace main.tr,maincpu,noloop") end
  if t < 1200 then                                                            -- boot: pedals up, wheel centred (the game may take them as its rest positions)
    set(wheel, 2048); set(gas, 0); set(brake, 0)
  elseif scenario == "race" then
    set(coin, (t % 1800 >= 900 and t % 1800 < 906) and 1 or 0)              -- a coin every 30 s (the race and continues)
    local s = math.sin(t / 47) * 0.6 + math.sin(t / 13) * 0.25                -- swing the wheel
    set(wheel, math.floor(2048 + s * 1500))
    local braking = (t % 600) >= 540
    set(gas, braking and 0 or ((t % 240) < 200 and GASV or 0))               -- pedal pumps: gas also confirms menus
    set(brake, braking and 0x240 or 0)
    if not noshift then set(up, (t % 300) == 100 and 1 or 0); set(down, (t % 700) == 350 and 1 or 0) end
    set(view, (t % 1100) == 500 and 1 or 0)
  elseif scenario == "iotest" then                                            -- the I/O test page (menu item 3), pedals pressed in turn
    set(test, t > 600 and 1 or 0)
    set(up, (t == 1500 or t == 1560) and 1 or 0)                              -- "Shift Up" moves the cursor down
    set(down, 0)
    set(gas, (t >= 1700 and t < 1706) and 0x480 or ((t >= 1900 and t < 2100) and 0x480 or 0))
    set(brake, (t >= 2100 and t < 2300) and 0x240 or 0)
    set(wheel, t >= 2300 and 0xE00 or 2048)
  elseif scenario == "testseq" then                                           -- discover.sh's test-menu runs: item ITEM, then gas and Shift Up pulses
    local item = tonumber(os.getenv("ITEM") or "6")
    set(test, (t >= 700 and t <= 9000) and 1 or 0)
    local t0 = t; t = t - tonumber(os.getenv("SHIFT") or "0")              -- SHIFT=n: every press n frames later (MAME's menu comes up later)
    local u = (t >= 2500 and (t - 2500) % 500 < 6) and 1 or 0
    for k = 1, item do if t >= 1000 + 60 * k and t <= 1005 + 60 * k then u = 1 end end
    set(up, u); set(down, 0)
    set(gas, (t >= 1600 and (t - 1600) % 240 < 8) and 0x480 or 0)
    local w = 2048
    for _, st in ipairs({ {900, 0x400}, {1800, 0xC00}, {2700, 0x800}, {3600, 0x300}, {4500, 0xD00} }) do if t >= st[1] then w = st[2] end end
    set(wheel, w)
    local mem = manager.machine.devices[":maincpu"].spaces["program"]
    local st = string.format("%04X %04X %04X", mem:read_u16(0x1000C102), mem:read_u16(0x1000C104), mem:read_u16(0x1000C106))
    if st ~= last_st then print(string.format("f%d state/x/y %s", t0, st)); last_st = st end
    t = t0
  elseif scenario == "test" then
    set(test, t > 600 and 1 or 0)
    set(wheel, math.floor(2048 + math.sin(t / 90) * 1500))
    set(gas, (t % 120) < 8 and 0x480 or 0)
    set(brake, (t % 400) < 8 and 0x240 or 0)
    set(coin, (t % 500) == 250 and 1 or 0)
    set(up, (t % 350) == 100 and 1 or 0); set(down, (t % 450) == 200 and 1 or 0)
  end
  local se = tonumber(os.getenv("SNAP") or "0"); if se > 0 and t % (se == 1 and 600 or se) == 0 then manager.machine.video:snapshot() end
  if t >= frames then manager.machine:exit() end
end)
