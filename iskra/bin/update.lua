-- NexiOS - update: uaktualnienia systemu z repozytorium na GitHubie
--   update                  sprawdza, czy jest nowa wersja
--   update install          pobiera i instaluje nowa wersje (haslo roota)
--   update kanal            pokazuje kanal uaktualnien
--   update kanal beta       wersje beta (galaz test): nowe funkcje wczesniej, moga miec bledy
--   update kanal stabilny   tylko wersje stabilne (galaz main); po becie update install wraca do nich
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w NexiOS.")
    return
end

local args = { ... }
local kernel, ui = iskra.kernel, iskra.ui
local update = dofile(fs.combine(iskra.root, "lib/update.lua"))
local A = ui.ascii
local CHANNEL_NAME = { stable = "stabilny", beta = "beta" }
local CHANNEL_ARG = { stabilny = "stable", stabilne = "stable", stable = "stable", main = "stable",
    beta = "beta", test = "beta" }

-- "beta, xxylu/iskra (galaz test)"
local function sourceText()
    local repo, branch, channel, manual = update.source()
    return CHANNEL_NAME[channel] .. ", " .. repo .. " (galaz " .. branch
        .. (manual and ", ustawiona recznie" or "") .. ")"
end

-- haslo roota (o ile nie ma waznego sudo); true albo false po bledzie
local function rootPassword()
    local password
    if not kernel.sudoValid() then
        term.setTextColor(colors.yellow)
        write("[sudo] haslo roota: ")
        term.setTextColor(colors.white)
        password = read("*")
    end
    local okPw, err = kernel.sudo(password, function() return true end)
    if not okPw then
        printError(A(err or "Nieprawidlowe haslo"))
        return false
    end
    return true
end

if args[1] == "kanal" or args[1] == "channel" then
    if not args[2] then
        print("Kanal uaktualnien: " .. sourceText())
        print("Zmiana: update kanal beta | update kanal stabilny")
        return
    end
    local ch = CHANNEL_ARG[args[2]:lower()]
    if not ch then
        printError("Nieznany kanal: " .. args[2] .. " (beta albo stabilny)")
        return
    end
    if ch == update.channel() then
        print("Kanal " .. CHANNEL_NAME[ch] .. " jest juz wybrany.")
        return
    end
    if not rootPassword() then return end
    local done, res, err = kernel.sudo(nil, update.setChannel, ch)
    if not done or not res then
        printError(A(tostring(err or res or "Nie udalo sie zmienic kanalu")))
        return
    end
    term.setTextColor(colors.lime)
    print("Kanal uaktualnien: " .. CHANNEL_NAME[ch] .. ".")
    term.setTextColor(colors.white)
    if ch == "beta" then
        print("Wersje beta maja nowe funkcje wczesniej, ale moga zawierac bledy.")
    end
    print("Sprawdz uaktualnienia: update")
    return
end

if args[1] and args[1] ~= "install" then
    print("Uzycie: update [install] | update kanal [beta|stabilny]")
    print("Sprawdza wersje systemu (kanal " .. sourceText() .. ")")
    print("i (z \"install\") instaluje nowa wersje.")
    return
end

local cur = update.current()
print("Zainstalowana wersja: " .. A(update.label(cur)))
print("Zrodlo: kanal " .. sourceText())
write("Sprawdzanie... ")
local ok, res = update.wait(update.task(update.check))
print()
if not ok then
    printError(A(res))
    return
end
if not res.newer and not res.back then
    term.setTextColor(colors.lime)
    print("System jest aktualny.")
    term.setTextColor(colors.white)
    if update.compare(res.remote.version, cur.version) < 0 then
        print("(W repozytorium jest starsza wersja: " .. A(update.label(res.remote)) .. ")")
    end
    return
end

term.setTextColor(colors.yellow)
if res.back then
    print("Dostepna wersja stabilna: " .. A(update.label(res.remote)) .. " (powrot z bety)")
else
    print("Dostepna wersja: " .. A(update.label(res.remote)))
end
term.setTextColor(colors.white)
for _, n in ipairs(res.remote.notes) do
    print("- " .. A(n):gsub("\n", "\n  "))
end
if args[1] ~= "install" then
    print("Aby zainstalowac: update install")
    return
end

-- sprawdz haslo przed pobieraniem
if not rootPassword() then return end

local _, y = term.getCursorPos()
local ok2, pkg = update.wait(update.task(update.download, res), function(t)
    term.setCursorPos(1, y)
    term.clearLine()
    write(A(t.status) .. (t.total > 0 and (" " .. t.count .. "/" .. t.total) or ""))
end)
print()
if not ok2 then
    printError(A(pkg))
    return
end
local done, n, ierr = kernel.sudo(nil, update.install, pkg)
if not done or not n then
    printError(A(tostring(ierr or n or "Instalacja nie powiodla sie")))
    return
end
term.setTextColor(colors.lime)
print("Zainstalowano wersje " .. A(update.label(pkg.info)) .. " (" .. n .. " plikow).")
term.setTextColor(colors.white)
print("Uruchom komputer ponownie, aby zakonczyc.")
