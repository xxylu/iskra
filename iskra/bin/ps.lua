-- Iskra OS - ps: lista procesow jadra (wywolanie: ps)
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local list = iskra.kernel.list()
-- %CPU - obciazenie z ostatnich ~3 s, CZAS - laczny czas CPU
local rows = { { "PID", "UZYTK", "NAZWA", "STAN", "%CPU", "CZAS", "RODZ" } }
for _, p in ipairs(list) do
    rows[#rows + 1] = {
        tostring(p.pid), tostring(p.user), p.name, p.statusLabel,
        ("%.1f"):format(p.load or 0), math.floor(p.cpu + 0.5) .. "ms", tostring(p.parent),
    }
end

local widths = {}
for _, r in ipairs(rows) do
    for i, c in ipairs(r) do widths[i] = math.max(widths[i] or 0, #c) end
end
local w = term.getSize()
for n, r in ipairs(rows) do
    local line = ""
    for i, c in ipairs(r) do line = line .. c .. string.rep(" ", widths[i] - #c + 1) end
    term.setTextColor(n == 1 and colors.yellow or (list[n - 1].service and colors.lightBlue or colors.white))
    print(line:sub(1, w))
end
term.setTextColor(colors.white)
