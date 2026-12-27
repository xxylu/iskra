--[[
  Iskra OS - instalator (CraftOS-PC, tryb graficzny)

      wget https://raw.githubusercontent.com/xxylu/iskra/main/install.lua install.lua
      install [uzytkownik/repozytorium] [galaz]

  (napisy w trybie tekstowym bez polskich liter - czcionka CC ich nie ma)

  Ten plik jest maly: pobiera do katalogu tymczasowego (/.iskra-instalator)
  biblioteki systemu (interfejs w pikselach, konta, pobieranie) i sam
  instalator (installer/main.lua), uruchamia go, a na koniec - takze po
  przerwaniu albo bledzie - usuwa ten katalog. Po udanej instalacji usuwa
  tez sam siebie (chyba ze lezy w kopii repozytorium z /.git).
]]

local REPO, BRANCH = "xxylu/iskra", "main"
local TMP = "/.iskra-instalator"
-- pliki potrzebne instalatorowi (sciezki w repozytorium)
local FILES = {
    "installer/main.lua",
    "iskra/lib/pui.lua", "iskra/lib/papp.lua", "iskra/lib/font.lua", "iskra/lib/util.lua",
    "iskra/lib/update.lua", "iskra/lib/users.lua", "iskra/lib/catalog.lua",
    "iskra/icons/paleta.txt", "iskra/apps/about/icon.ipx",
}

local args = { ... }
local repo, branch = args[1] or REPO, args[2] or BRANCH
local self = shell and shell.getRunningProgram() or nil

local function fail(msg)
    if term.isColour() then term.setTextColour(colours.red) end
    print(msg)
    term.setTextColour(colours.white)
end

if not term.setGraphicsMode then
    return fail("Instalator Iskra OS wymaga CraftOS-PC (tryb graficzny).")
end
if _G.iskra then
    return fail("Iskra OS jest uruchomiona. Wylacz ja i uruchom instalator z powloki CraftOS.")
end
if not http then
    return fail("Internet (HTTP) jest wylaczony w ustawieniach komputera.")
end

local HEADERS = { ["User-Agent"] = "Iskra-OS-Installer" }

local function get(url, accept)
    local h = { ["User-Agent"] = HEADERS["User-Agent"], Accept = accept }
    local r, err, bad = http.get { url = url, headers = h, binary = true }
    if not r then
        local code = bad and bad.getResponseCode and bad.getResponseCode()
        if bad then bad.close() end
        return nil, code and ("HTTP " .. code) or tostring(err)
    end
    local body = r.readAll() or ""
    r.close()
    return body
end

local function cleanup()
    if fs.exists(TMP) then pcall(fs.delete, TMP) end
end

local function restoreScreen()
    local t = term.native()
    pcall(t.setGraphicsMode, false)
    for i = 0, 15 do t.setPaletteColour(2 ^ i, term.nativePaletteColour(2 ^ i)) end
    t.setBackgroundColour(colours.black)
    t.setTextColour(colours.white)
    t.clear()
    t.setCursorPos(1, 1)
end

-- biezacy commit galezi (pliki z jednego commitu - bez starej pamieci podrecznej)
print("Iskra OS - instalator")
write("Laczenie z github.com/" .. repo .. "... ")
local ref = get("https://api.github.com/repos/" .. repo .. "/commits/" .. branch, "application/vnd.github.sha")
ref = ref and ref:match("^%s*(%x+)%s*$")
if not ref or (#ref ~= 40 and #ref ~= 64) then ref = branch end
print("ok")

cleanup()
for i, path in ipairs(FILES) do
    write(("\rPobieranie instalatora %d/%d"):format(i, #FILES))
    local url = "https://raw.githubusercontent.com/" .. repo .. "/" .. ref .. "/" .. path
    local data, err = get(url)
    if not data then
        print()
        cleanup()
        return fail(path .. ": " .. err)
    end
    local dest = fs.combine(TMP, path)
    if not fs.isDir(fs.getDir(dest)) then fs.makeDir(fs.getDir(dest)) end
    local h = fs.open(dest, "wb")
    h.write(data)
    h.close()
end
print()

-- instalator dziala w osobnym srodowisku: biblioteki z katalogu tymczasowego
local state = { tmp = TMP, repo = repo, branch = branch, ref = ref, self = self, theme = "light" }
local env = setmetatable({}, { __index = _G })
env.installer = state
env.iskra = { root = fs.combine(TMP, "iskra") }
env.gui = {
    graphics = function() return true end,
    config = function(key) if key == "theme" then return state.theme end end,
}
env.shell = shell

local fn, err = loadfile(fs.combine(TMP, "installer/main.lua"), nil, env)
local ok, res
if fn then ok, res = pcall(fn) else ok, res = false, err end

restoreScreen()
cleanup()
if not ok then
    return fail("Instalacja przerwana: " .. tostring(res))
end
if res == "reboot" or res == "done" then
    if self and fs.exists(self) and not fs.exists("/.git") then pcall(fs.delete, self) end
    print("Iskra OS zostala zainstalowana.")
    if res == "reboot" then
        sleep(0.5)
        os.reboot()
    end
    print("Uruchom ponownie komputer (reboot), aby uruchomic Iskra OS.")
else
    print("Instalacja anulowana. Pliki tymczasowe usuniete.")
end
