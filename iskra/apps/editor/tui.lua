--[[
  Iskra OS - Edytor: wbudowany edytor CraftOS (edit) w oknie (wersja tekstowa - bez trybu graficznego).
  Uzycie: editor [plik]   - bez argumentu pyta o nazwe pliku.
  W edytorze: Ctrl otwiera menu (Save, Run, Exit...). "Run" otwiera
  program w nowym oknie. Plik bez prawa zapisu edit oznacza jako
  tylko do odczytu ("Access denied" przy zapisie).
]]

local path = ...
if not path then
    term.setBackgroundColor(ui.theme.bg)
    term.clear()
    local default = fs.combine(gui.home(), "notatki.txt")
    path = ui.prompt("Edytor", "Ktory plik otworzyc albo utworzyc?", "/" .. default)
    if not path or path == "" then return end
end
if path:sub(1, 1) ~= "/" then path = "/" .. fs.combine(shell.dir(), path) end
if fs.isDir(path) then
    ui.alert("Edytor", path .. " to folder.")
    return
end

gui.setTitle("Edytor - " .. fs.getName(path) .. (fs.isReadOnly(path) and " [odczyt]" or ""))
term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
-- edit przez shell, zeby "Run" w edytorze otwieral nowe okno
os.run({ shell = shell, multishell = multishell }, "/rom/programs/shell.lua", "edit", '"' .. path .. '"')
