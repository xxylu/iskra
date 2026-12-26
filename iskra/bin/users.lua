-- Iskra OS - users: lista kont i zalogowanych uzytkownikow
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local logged = {}
for _, s in ipairs(iskra.gui.sessions()) do logged[s.user] = s.active and "aktywna sesja" or "zalogowany" end
for _, name in ipairs(iskra.users.list()) do
    term.setTextColor(name == "root" and colors.red or colors.white)
    write(name)
    term.setTextColor(colors.lightGray)
    print("  " .. iskra.users.home(name) .. (logged[name] and ("  (" .. logged[name] .. ")") or ""))
end
term.setTextColor(colors.white)
