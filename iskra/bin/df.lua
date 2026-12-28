-- NexiOS - df: wolne i zajete miejsce na dyskach
--   df [-h]
--   -h  rozmiary jak 1.5K, 12M (domyslnie w KiB)
--   Dysk komputera (/) i podlaczone napedy (dyskietki, zamontowane katalogi).
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o = U.parse({ ... }, { flags = "hk", long = { ["human-readable"] = "h" } })
if not o then return U.exit() end

local function fmt(n)
    if not n then return "-" end
    if o.h then return U.size(n, true) end
    return tostring(math.ceil(n / 1024))
end
local rows = { { "Naped", o.h and "Rozmiar" or "KiB", "Uzyte", "Wolne", "Uzycie", "Punkt montowania" } }
local function add(name, size, used, free, mount)
    local pct = (size and used and size > 0) and (math.ceil(used / size * 100) .. "%") or "-"
    rows[#rows + 1] = { name, fmt(size), fmt(used), fmt(free), pct, mount }
end

local d = iskra.kernel.disk and iskra.kernel.disk(true) or {}
add("hdd", d.limit, d.used, d.free, "/")
for _, n in ipairs(fs.list("")) do
    local drive = fs.getDrive(n)
    if fs.isDir(n) and drive and drive ~= "hdd" and drive ~= "rom" then
        local okC, cap = pcall(fs.getCapacity or function() end, n)
        local okF, free = pcall(fs.getFreeSpace, n)
        cap = okC and tonumber(cap) or nil
        free = okF and tonumber(free) or nil
        add(drive, cap, (cap and free) and math.max(0, cap - free) or nil, free, "/" .. n)
    end
end
U.table(rows, { false, true, true, true, true, false })
U.exit()
