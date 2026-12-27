--[[
  Iskra OS - okno z prosba o haslo roota dla operacji systemowych
  wywolywanych z pulpitu (np. "Wyjdz do CraftOS"). Wersja tekstowa dla
  komputerow bez trybu graficznego (uruchamia ja system/sudo.lua).
  Uzycie: sudo <akcja>    akcje: exit
]]

local action = ...
local th = ui.theme

local ACTIONS = {
    exit = {
        text = "Wyjscie do CraftOS wymaga hasla roota.",
        run = function() return kernel.shutdown("exit") end,
    },
}

local a = ACTIONS[action]
local w, h = term.getSize()
ui.fill(1, 1, w, h, th.bg)
if not a then
    ui.alert("Haslo roota", "Nieznana operacja: " .. tostring(action), { embedded = true })
    return
end

-- Okno jest samym dialogiem: pytamy o haslo na calym oknie (tytul
-- i ramke ma juz okno), zamiast rysowac w nim drugi dialog z ramka.
local EMB = { embedded = true }
local ok, err
if kernel.sudoValid() then
    ok, err = kernel.sudo(nil, a.run)
else
    err = "Anulowano"
    for attempt = 1, 3 do
        local pw = ui.password("Haslo roota", attempt == 1 and a.text or ("Nieprawidlowe haslo. " .. a.text), EMB)
        if not pw then err = "Anulowano" break end
        ok, err = kernel.sudo(pw, a.run)
        if ok then break end
        err = "Nieprawidlowe haslo roota"
    end
end
if not ok and err ~= "Anulowano" then
    ui.fill(1, 1, w, h, th.bg)
    ui.alert("Haslo roota", tostring(err), EMB)
end
