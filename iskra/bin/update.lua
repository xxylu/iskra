-- Iskra OS - update: uaktualnienia systemu z repozytorium na GitHubie
--   update           sprawdza, czy jest nowa wersja
--   update install   pobiera i instaluje nowa wersje (haslo roota)
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local args = { ... }
local kernel, ui = iskra.kernel, iskra.ui
local update = dofile(fs.combine(iskra.root, "lib/update.lua"))
local A = ui.ascii

if args[1] and args[1] ~= "install" then
    print("Uzycie: update [install]")
    print("Sprawdza wersje systemu w repozytorium " .. update.source())
    print("i (z \"install\") instaluje nowa wersje.")
    return
end

local cur = update.current()
print("Zainstalowana wersja: " .. A(update.label(cur)))
write("Sprawdzanie... ")
local ok, res = update.wait(update.task(update.check))
print()
if not ok then
    printError(A(res))
    return
end
if not res.newer then
    term.setTextColor(colors.lime)
    print("System jest aktualny.")
    term.setTextColor(colors.white)
    if update.compare(res.remote.version, cur.version) < 0 then
        print("(W repozytorium jest starsza wersja: " .. A(update.label(res.remote)) .. ")")
    end
    return
end

term.setTextColor(colors.yellow)
print("Dostepna wersja: " .. A(update.label(res.remote)))
term.setTextColor(colors.white)
for _, n in ipairs(res.remote.notes) do
    print("- " .. A(n):gsub("\n", "\n  "))
end
if args[1] ~= "install" then
    print("Aby zainstalowac: update install")
    return
end

local password
if not kernel.sudoValid() then
    term.setTextColor(colors.yellow)
    write("[sudo] haslo roota: ")
    term.setTextColor(colors.white)
    password = read("*")
end
-- sprawdz haslo przed pobieraniem
local okPw, err = kernel.sudo(password, function() return true end)
if not okPw then
    printError(A(err or "Nieprawidlowe haslo"))
    return
end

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
