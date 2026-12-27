--[[
  Iskra OS - uruchamianie systemu
  Uzycie: iskra

  Wymaga zaawansowanego komputera (kolorowy ekran + mysz) z CC: Tweaked.
  Pliki systemu leza w katalogu "iskra" obok tego programu.
]]

local VERSION = "1.0" -- gdy brak pliku .version (numer wersji czytany z niego przy starcie)

if _G.iskra and _G.iskra.running then
    printError("Iskra OS juz dziala.")
    return
end
if not term.isColor() then
    printError("Iskra OS wymaga zaawansowanego komputera (kolorowy ekran i mysz).")
    return
end
local w, h = term.getSize()
if w < 26 or h < 12 then
    printError("Ekran jest za maly (minimum 26x12).")
    return
end

local ROOT = fs.combine(fs.getDir(shell.getRunningProgram()), "iskra")
if not fs.isDir(ROOT) then
    printError("Nie znaleziono plikow systemu w /" .. ROOT)
    return
end

-- Kopia funkcji systemu plikow sprzed uruchomienia jadra (jadro zaklada
-- na fs kontrole uprawnien; modul kont potrzebuje dostepu bez niej).
local rawfs = {}
for k, v in pairs(fs) do rawfs[k] = v end

-- Moduly ladujemy we wlasnych srodowiskach (z dostepem do _G).
local function load(name)
    local fn, err = loadfile(fs.combine(ROOT, name), nil, setmetatable({}, { __index = _G }))
    if not fn then error(err, 0) end
    return fn()
end

local kernel = load("kernel.lua")
local ui = load("lib/ui.lua")
local users = load("lib/users.lua")
local registry = load("lib/apps.lua")
local wallpaperLib = load("lib/wallpaper.lua")
local wm = load("gui/wm.lua")
VERSION = load("lib/update.lua").current(fs.getDir(shell.getRunningProgram()), VERSION).version
local init = load("init.lua")

users.setup { fs = rawfs, kernel = kernel, path = "/" .. fs.combine(ROOT, "etc/passwd") }

local ctx = {
    version = VERSION,
    kernel = kernel, ui = ui, wm = wm, users = users, registry = registry,
    wallpaper = wallpaperLib,
    root = ROOT,
    shell = shell,
    term = term.current(),
}
-- Tryb graficzny CraftOS-PC (term.setGraphicsMode) - tylko gdy dostepny.
if term.native().setGraphicsMode then
    ctx.pixel = load("gui/pixel.lua")
    ctx.font = load("lib/font.lua")
    ctx.pui = load("lib/pui.lua")   -- elementy rysowane w pikselach (pasek zadan)
    ctx.menus = load("gui/menus.lua") -- menu Start, sesji i podreczne w pikselach
    ctx.display = load("gui/display.lua") -- skala, rozdzielczosc, kopia pulpitu na monitorach
end
wm.setup(ctx)

-- Globalne API dla programow uruchamianych w terminalach (ps, kill, sudo...).
-- Moduly sa tylko do odczytu - podmiana ich funkcji przez zwyklego
-- uzytkownika dzialalaby tez w procesach roota.
local ro = kernel.readonly
_G.iskra = {
    version = VERSION, running = true, root = "/" .. ROOT,
    kernel = ro(kernel), gui = ro(wm.api), ui = ro(ui), users = ro(users),
}

local ok, mode, panic = pcall(kernel.boot, {
    init = function() return init(ctx) end,
    term = ctx.term,
    auth = users.check,
    fsPolicy = users.policy,
})
_G.iskra = nil
-- ekran z powrotem w trybie tekstowym (normalnie robi to juz jadro)
pcall(wm.shutdownGraphics)

-- Po awarii nie zostawiamy otwartej konsoli CraftOS (z pelnym dostepem do
-- plikow): powrot do niej wymaga hasla roota, inaczej komputer sie restartuje.
local function guardConsole()
    if not users.any() then return end
    term.setTextColor(colors.yellow)
    print("Powrot do CraftOS wymaga hasla roota (puste haslo = restart).")
    for _ = 1, 3 do
        term.setTextColor(colors.white)
        write("Haslo roota: ")
        local pw = read("*")
        if pw == "" then break end
        if users.check("root", pw) then return end
        printError("Nieprawidlowe haslo")
    end
    os.reboot()
    while true do coroutine.yield() end
end

if not ok then
    term.redirect(ctx.term)
    term.setBackgroundColor(colors.black)
    term.clear()
    term.setCursorPos(1, 1)
    printError("Iskra OS: " .. tostring(mode))
    guardConsole()
    return
end
if panic then guardConsole() end
if mode == "reboot" then
    os.reboot()
elseif mode == "shutdown" then
    os.shutdown()
end
term.setTextColor(colors.orange)
print("Iskra OS zakonczyl dzialanie. Do zobaczenia!")
term.setTextColor(colors.white)
