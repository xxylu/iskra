--[[
  Iskra OS - Paint: program paint z CraftOS w oknie (wersja tekstowa - bez trybu graficznego).
  Uzycie: paint [plik.nfp] - bez argumentu pyta o nazwe rysunku
  (domyslnie na pulpicie).
]]

local path = ...
if not path then
    term.setBackgroundColor(ui.theme.bg)
    term.clear()
    local default = "/" .. fs.combine(gui.desktop() or gui.home(), "rysunek.nfp")
    path = ui.prompt("Paint", "Ktory rysunek otworzyc albo utworzyc?", default)
    if not path or path == "" then return end
end
if path:sub(1, 1) ~= "/" then path = "/" .. path end
if fs.isDir(path) then
    ui.alert("Paint", path .. " to folder.")
    return
end

gui.setTitle("Paint - " .. fs.getName(path))
term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
os.run({ shell = shell, multishell = multishell }, "/rom/programs/shell.lua", "paint", '"' .. path .. '"')
