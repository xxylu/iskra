--[[
  Iskra OS - Ustawienia: logika wspolna wersji pikselowej (main.lua)
  i tekstowej (tui.lua)

  Bez rysowania: lista tapet, typy plikow, autostart, ustawienia systemu,
  konta, aplikacje (lib/appman.lua) i proste akcje przyciskow. Obie wersje
  laduja modul tak samo:

      local C = dofile(fs.combine(dir, "common.lua")) {
          gui = gui, users = iskra.users, root = iskra.root, wallpaperLib = wallpaperLib,
          say = say, asRoot = asRoot, prompt = ..., confirm = ..., menu = ...,
      }

  dofile dziala w srodowisku uzytkownika, nie aplikacji (nie widzi gui),
  dlatego API systemu jest przekazywane jawnie. Funkcje programu (h):
      say(text, level)                       - komunikat ("ok" / "error")
      asRoot(reason, fn, ...)                - true i wyniki fn albo nil
                                               (blad jest juz pokazany)
      prompt(title, text, default, mask)     - wpisany tekst albo nil;
                                               mask = true: haslo
      confirm(title, text, yes, no, danger)  - true / false
      menu(x, y, items)                      - numer pozycji albo nil

  Napisy sa po polsku w UTF-8; wersja tekstowa zamienia je na ASCII
  (say w tui.lua; okna dialogowe z lib/ui.lua robia to same).
]]

return function(h)
    local gui, users, wallpaperLib, ROOT = h.gui, h.users, h.wallpaperLib, h.root
    local util = dofile(fs.combine(ROOT, "lib/util.lua"))
    local say, asRoot = h.say, h.asRoot
    local C = {}

    -- -----------------------------------------------------------------
    -- Tapeta
    -- -----------------------------------------------------------------
    local PRESETS = fs.combine(ROOT, "wallpapers")

    -- "las.nfp" -> "Las"
    local function presetLabel(name)
        local base = name:gsub("%.[^.]+$", "")
        return base:sub(1, 1):upper() .. base:sub(2)
    end

    function C.wallpaperName(path)
        if not path then return "Jednolity kolor" end
        local name = fs.getName(path)
        if fs.getDir(fs.combine(path, "")) == fs.combine(PRESETS, "") then return presetLabel(name) end
        return name
    end

    -- Wbudowane tapety + pliki .nfp/.nft/.bimg/.iwp z katalogu domowego
    -- (do 4 poziomow, bez ukrytych folderow). Lista { label, path, preset }.
    function C.findWallpapers()
        local list = { { label = "Brak (sam kolor)", path = nil } }
        if fs.isDir(PRESETS) then
            local names = fs.list(PRESETS)
            table.sort(names)
            for _, n in ipairs(names) do
                if wallpaperLib.EXT[wallpaperLib.ext(n) or ""] then
                    list[#list + 1] = { label = presetLabel(n), path = "/" .. fs.combine(PRESETS, n), preset = true }
                end
            end
        end
        local home = gui.home()
        local found = 0
        local function scan(dir, depth)
            if depth > 4 or found >= 60 then return end
            local ok, names = pcall(fs.list, dir)
            if not ok then return end
            table.sort(names)
            for _, n in ipairs(names) do
                local p = fs.combine(dir, n)
                if fs.isDir(p) then
                    if n:sub(1, 1) ~= "." then scan(p, depth + 1) end
                elseif wallpaperLib.EXT[wallpaperLib.ext(n) or ""] then
                    found = found + 1
                    local rel = p:sub(#fs.combine(home, "") + 2)
                    list[#list + 1] = { label = "~/" .. rel, path = "/" .. p }
                end
            end
        end
        scan(fs.combine(home, ""), 1)
        -- biezaca tapeta spoza listy (np. ustawiona z Plikow)
        local cur = gui.config("wallpaperImage")
        if cur then
            local known = false
            for _, e in ipairs(list) do if e.path == cur then known = true end end
            if not known then list[#list + 1] = { label = cur, path = cur } end
        end
        return list
    end

    -- Obrazek tapety z pliku (do podgladu): obraz albo nil i blad.
    function C.loadWallpaper(path)
        local data = util.read(path, true)
        if not data then return nil, "Nie można otworzyć pliku" end
        local img, err = wallpaperLib.parse(data, wallpaperLib.ext(path))
        if not img then return nil, tostring(err or "Nieznany format pliku") end
        return img
    end

    -- "Inny plik...": sciezka od uzytkownika. true, gdy tapeta zmieniona.
    function C.wallpaperFromFile()
        local path = h.prompt("Tapeta z pliku", "Ścieżka do pliku .nfp, .nft, .bimg albo .iwp:", gui.home() .. "/")
        if not path or path == "" then return false end
        if path:sub(1, 1) ~= "/" then path = fs.combine(gui.home(), path) end
        local ok, err = gui.setWallpaperImage(path)
        if not ok then say(err, "error") end
        return ok and true or false
    end

    -- -----------------------------------------------------------------
    -- Pliki: domyslne aplikacje
    -- -----------------------------------------------------------------
    -- Rozszerzenia znane aplikacjom + te wybrane przez uzytkownika.
    -- Lista { ext, handlers, chosen, cur (id wybranej), app (nazwa) }.
    function C.fileTypes()
        local apps = gui.apps()
        local assoc = gui.assoc()
        local exts, seen = {}, {}
        local function addExt(e)
            if e ~= "*" and e ~= "dir" and e ~= "" and not seen[e] then
                seen[e] = true
                exts[#exts + 1] = e
            end
        end
        for _, a in ipairs(apps) do
            for _, e in ipairs(a.opens or {}) do addExt(e) end
        end
        for e in pairs(assoc) do addExt(e) end
        table.sort(exts)
        local out = {}
        for _, e in ipairs(exts) do
            local best, any = {}, {}
            for _, a in ipairs(apps) do
                local hit = false
                for _, o in ipairs(a.opens or {}) do
                    if o == e then hit = "best" elseif o == "*" and not hit then hit = "any" end
                end
                if hit == "best" then best[#best + 1] = a elseif hit == "any" then any[#any + 1] = a end
            end
            for _, a in ipairs(any) do best[#best + 1] = a end
            local cur = assoc[e]
            local name
            for _, a in ipairs(best) do
                if a.id == cur then name = a.name end
            end
            out[#out + 1] = {
                ext = e, handlers = best, chosen = cur ~= nil, cur = cur,
                app = name or (best[1] and best[1].name) or "-",
            }
        end
        return out
    end

    -- Menu aplikacji dla typu pliku t (z C.fileTypes) w punkcie (x, y).
    function C.chooseApp(t, x, y)
        local items = { { label = "Automatycznie", checked = not t.chosen }, "-" }
        for _, a in ipairs(t.handlers) do items[#items + 1] = { label = a.name, checked = t.cur == a.id } end
        local c = h.menu(x, y, items)
        if c == 1 then
            gui.setAssoc(t.ext, nil)
            say("Pliki ." .. t.ext .. ": wybór automatyczny")
        elseif c and c > 2 then
            local a = t.handlers[c - 2]
            gui.setAssoc(t.ext, a.id)
            say("Pliki ." .. t.ext .. ": " .. a.name)
        end
    end

    -- -----------------------------------------------------------------
    -- Konta
    -- -----------------------------------------------------------------
    -- Stan sesji kont: { [nazwa] = "aktywny" | "zalogowany" }.
    function C.sessionStates()
        local out = {}
        for _, s in ipairs(gui.sessions()) do out[s.user] = s.active and "aktywny" or "zalogowany" end
        return out
    end

    -- Zmiana wlasnego hasla; v = { old, new, new2 } z formularza. Zwraca
    -- "ok", "empty", "mismatch" (rozne nowe) albo "failed" (np. zle obecne).
    function C.changePassword(v)
        if v.new == "" then
            say("Nowe hasło nie może być puste", "error")
            return "empty"
        end
        if v.new ~= v.new2 then
            say("Hasła się różnią", "error")
            return "mismatch"
        end
        local ok, err = users.setPassword(gui.user(), v.new, v.old)
        if ok then
            say("Hasło zostało zmienione")
            return "ok"
        end
        say(err, "error")
        return "failed"
    end

    function C.addUser()
        local name = h.prompt("Nowe konto", "Nazwa konta (małe litery, cyfry):", "")
        if not name or name == "" then return end
        local ok, err = users.validName(name)
        if not ok then return say(err, "error") end
        if users.exists(name) then return say("Konto " .. name .. " już istnieje", "error") end
        local pw = h.prompt("Nowe konto", "Hasło dla " .. name .. ":", nil, true)
        if not pw or pw == "" then return end
        local pw2 = h.prompt("Nowe konto", "Powtórz hasło:", nil, true)
        if pw ~= pw2 then return say("Hasła się różnią", "error") end
        local done, res, rerr = asRoot("Dodawanie kont wymaga hasła roota.", users.add, name, pw)
        if done then
            if res then say("Dodano konto " .. name) else say(rerr, "error") end
        end
    end

    function C.userPassword(name)
        local pw = h.prompt("Zmiana hasła", "Nowe hasło dla " .. name .. ":", nil, true)
        if not pw or pw == "" then return end
        local pw2 = h.prompt("Zmiana hasła", "Powtórz hasło:", nil, true)
        if pw ~= pw2 then return say("Hasła się różnią", "error") end
        local done, res, rerr = asRoot("Zmiana hasła innego konta wymaga hasła roota.", users.setPassword, name, pw)
        if done then
            if res then say("Zmieniono hasło: " .. name) else say(rerr, "error") end
        end
    end

    function C.delUser(name)
        if name == "root" then return end
        for _, s in ipairs(gui.sessions()) do
            if s.user == name then return say(name .. " jest zalogowany - najpierw musi się wylogować", "error") end
        end
        if not h.confirm("Usuń konto", "Usunąć konto " .. name .. "?", "Usuń", "Anuluj", true) then return end
        local wipe = h.confirm("Usuń konto", "Usunąć też pliki z katalogu " .. users.home(name) .. "?",
            "Usuń pliki", "Zostaw", true)
        local done, res, rerr = asRoot("Usuwanie kont wymaga hasła roota.", function()
            local ok, err = users.remove(name)
            if ok and wipe then users.removeHome(name) end
            return ok, err
        end)
        if done then
            if res then say("Usunięto konto " .. name) else say(rerr, "error") end
        end
    end

    -- Menu konta z listy uzytkownikow w punkcie (x, y).
    function C.userMenu(name, x, y)
        local c = h.menu(x, y, {
            { label = "Zmień hasło..." },
            { label = "Usuń konto...", disabled = name == "root" },
        })
        if c == 1 then C.userPassword(name) elseif c == 2 then C.delUser(name) end
    end

    function C.logout()
        if h.confirm("Wyloguj", "Zamknąć wszystkie programy i wylogować?", "Wyloguj", "Anuluj", true) then
            gui.logout()
        end
    end

    -- -----------------------------------------------------------------
    -- System (zmiany jako root)
    -- -----------------------------------------------------------------
    local STARTUP = "/startup/iskra.lua"

    function C.autostart()
        return fs.exists(STARTUP)
    end

    function C.setAutostart(on)
        local done, res = asRoot("Zmiana autostartu wymaga hasła roota.", function()
            if on then
                if fs.exists("/startup") and not fs.isDir("/startup") then
                    error("Plik /startup już istnieje - dopisz do niego: shell.run(\"/iskra.lua\")", 0)
                end
                if not fs.isDir("/startup") then fs.makeDir("/startup") end
                local f = assert(fs.open(STARTUP, "w"))
                f.write('shell.run("' .. ROOT:gsub("/iskra$", "") .. '/iskra.lua")\n')
                f.close()
            elseif fs.exists(STARTUP) then
                fs.delete(STARTUP)
            end
            return true
        end)
        if done and res then say(on and "Autostart włączony" or "Autostart wyłączony") end
    end

    function C.setSystemSetting(key, value, text)
        local done, res = asRoot("Ustawienia systemu wymagają hasła roota.", function()
            settings.set(key, value)
            return settings.save()
        end)
        if done then
            if res then say(text) else say("Nie udało się zapisać ustawień", "error") end
        end
    end

    function C.setLabel()
        local text = h.prompt("Etykieta komputera", "Nowa etykieta (puste = brak):", os.getComputerLabel() or "")
        if not text then return end
        local done = asRoot("Zmiana etykiety wymaga hasła roota.", os.setComputerLabel, text ~= "" and text or nil)
        if done then say("Zmieniono etykietę") end
    end

    -- -----------------------------------------------------------------
    -- Aplikacje (lib/appman.lua): odinstalowanie; instalacja - pobieranie
    -- w tle (appman.download w zadaniu lib/update.lua), potem zapis jako root
    -- -----------------------------------------------------------------
    local appman = dofile(fs.combine(ROOT, "lib/appman.lua"))
    C.appman = appman
    local APP_ROOT = "Instalowanie i odinstalowywanie aplikacji wymaga hasła roota."
    C.APP_ROOT = APP_ROOT

    -- Lista aplikacji: { id, name, desc, system, installed, external, user, dir, group }
    -- (group: 1 - systemowe, 2 - z repozytorium, 3 - zewnetrzne).
    function C.apps() return appman.list(gui.home()) end
    C.APP_GROUPS = { "Systemowe", "Z repozytorium", "Zewnętrzne" }

    -- Odinstalowanie z potwierdzeniem; true, gdy aplikacje usunieto.
    function C.uninstallApp(a)
        if not a or not a.installed or a.system then return false end
        local text = a.external
            and "Tej aplikacji nie ma w repozytorium systemu - później nie da się jej zainstalować ponownie."
            or "Aplikacja zniknie z menu Start i z pulpitu. Można ją później zainstalować ponownie."
        if not h.confirm("Odinstalować " .. a.name .. "?", text, "Odinstaluj", "Anuluj", true) then return false end
        local ok, err
        if appman.needsRoot(a) then
            local done, r1, r2 = asRoot(APP_ROOT, appman.uninstall, a.id, gui.home())
            if not done then return false end
            ok, err = r1, r2
        else
            ok, err = appman.uninstall(a.id, gui.home())
        end
        if ok then say("Odinstalowano " .. a.name) else say(err or "Nie udało się odinstalować", "error") end
        return ok and true or false
    end

    -- Zapis pobranej paczki aplikacji (appman.download) jako root.
    function C.finishInstall(pkg, name)
        local done, n, err = asRoot(APP_ROOT, appman.install, pkg)
        if not done then return false end
        if n then
            say("Zainstalowano " .. name)
            return true
        end
        say("Instalacja nie powiodła się: " .. tostring(err), "error")
        return false
    end

    -- -----------------------------------------------------------------
    -- Proste akcje przyciskow (takie same w obu wersjach)
    -- -----------------------------------------------------------------
    -- id i data strefy klikniecia; false, gdy to nie wspolna akcja.
    function C.click(id, data)
        if id:sub(1, 6) == "theme:" then
            gui.setConfig("theme", id:sub(7))
        elseif id:sub(1, 3) == "wp:" then
            local v = id:sub(4)
            gui.setConfig("wallpaper", v ~= "default" and tonumber(v) or nil)
        elseif id == "shadows" then
            gui.setConfig("shadows", gui.config("shadows") == false)
        elseif id == "wpitem" then
            local ok, err = gui.setWallpaperImage(data.path)
            if not ok then say(err, "error") end
        elseif id:sub(1, 6) == "clock:" then
            gui.setConfig("clock", id:sub(7))
        elseif id:sub(1, 5) == "icon:" then
            local appId = id:sub(6)
            for _, a in ipairs(gui.apps()) do
                if a.id == appId then gui.setDesktopApp(appId, not a.desktop) end
            end
        elseif id == "trashicon" then
            gui.setConfig("trashIcon", gui.config("trashIcon") == false)
        elseif id == "arrange" then
            gui.resetIcons()
            say("Ikony uporządkowane")
        elseif id == "lock" then
            gui.lock()
        elseif id == "logout" then
            C.logout()
        elseif id == "useradd" then
            C.addUser()
        elseif id == "autostart" then
            C.setAutostart(not C.autostart())
        elseif id:sub(1, 9) == "deftheme:" then
            C.setSystemSetting("iskra.theme", id:sub(10), "Zapisano motyw dla nowych kont")
        elseif id == "label" then
            C.setLabel()
        else
            return false
        end
        return true
    end

    return C
end
