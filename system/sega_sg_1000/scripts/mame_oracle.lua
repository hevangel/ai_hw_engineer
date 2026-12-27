-- Drive MAME's sg1000 machine as a third-party oracle and dump checkpoints.
-- ORACLE_OUT: output prefix. ORACLE_CHECKS: "120,480". ORACLE_PADS:
-- "frame:mask,..." with mask bits 0..5 = up, down, left, right, b1, b2 and
-- bit 6 = the PAUSE switch.
local out = os.getenv("ORACLE_OUT")
local checks, pads, last = {}, {}, 0
for n in string.gmatch(os.getenv("ORACLE_CHECKS"), "%d+") do
  checks[tonumber(n)] = true
  if tonumber(n) > last then last = tonumber(n) end
end
for f, m in string.gmatch(os.getenv("ORACLE_PADS") or "", "(%d+):(%d+)") do
  pads[tonumber(f)] = tonumber(m)
end
local names = { "P1 Up", "P1 Down", "P1 Left", "P1 Right", "P1 Button 1", "P1 Button 2" }
local port = manager.machine.ioport.ports[":ctrl1:mspad:JOYPAD"]
local pause = manager.machine.ioport.ports[":NMI"].fields["Pause"]
local frame = 0

local function write(name, data)
  local f = assert(io.open(out .. name, "wb"))
  f:write(data)
  f:close()
end

local function dump(space, first, count)
  local t = {}
  for i = 0, count - 1 do t[#t + 1] = string.char(space:read_u8(first + i)) end
  return table.concat(t)
end

local function on_frame()
  frame = frame + 1
  if pads[frame] then
    for i, name in ipairs(names) do
      port.fields[name]:set_value((pads[frame] >> (i - 1)) & 1)
    end
    pause:set_value((pads[frame] >> 6) & 1)
  end
  if checks[frame] then
    local m = manager.machine
    local screen = m.screens[":screen"]
    local pixels, w, h = screen:pixels()
    write(frame .. ".size", w .. " " .. h)
    write(frame .. ".argb", pixels)
    write(frame .. ".vram", dump(m.devices[":tms9918a"].spaces["vram"], 0, 16384))
    write(frame .. ".ram", dump(m.devices[":z80"].spaces["program"], 0xC000, 1024))
  end
  if frame >= last then manager.machine:exit() end
end

subscription = emu.add_machine_frame_notifier(on_frame)
