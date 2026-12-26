-- Iskra OS - open: otwiera aplikacje albo plik w nowym oknie
--   open <aplikacja> [argumenty]   np. "open files /rom"
--   open <plik>                    aplikacja skojarzona z rozszerzeniem
if not (iskra and iskra.gui) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local args = { ... }
if #args == 0 then
    print("Uzycie: open <aplikacja> [argumenty]")
    print("Dostepne aplikacje:")
    for _, app in ipairs(iskra.gui.apps()) do
        term.setTextColor(colors.yellow)
        write("  " .. app.id)
        term.setTextColor(colors.white)
        print(" - " .. app.name)
    end
    return
end

local isApp = false
for _, app in ipairs(iskra.gui.apps()) do
    if app.id == args[1] then isApp = true end
end
local pid
if not isApp and #args == 1 and fs.exists(shell.resolve(args[1])) then
    pid = iskra.gui.openFile("/" .. shell.resolve(args[1]))
else
    pid = iskra.gui.open(table.unpack(args))
end
if pid then print("Otwarto okno (PID " .. pid .. ")") end
