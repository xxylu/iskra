--[[
  Iskra OS - okno z prosba o haslo roota dla operacji systemowych
  wywolywanych z pulpitu (np. "Wyjdz do CraftOS"), wersja graficzna.
  Uzycie: sudo <akcja>    akcje: exit
  Bez trybu graficznego - wersja tekstowa z system/sudo_tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then
    return papp.fallback(fs.combine(iskra.root, "system/sudo_tui.lua"), ENV, table.unpack(args))
end

local ACTIONS = {
    exit = {
        title = "Wyjście do CraftOS",
        text = "Wszystkie programy zostaną zamknięte. Wymaga hasła roota.",
        button = "Wyjdź",
        run = function() return kernel.shutdown("exit") end,
    },
}
local MAX_TRIES = 3

local A = papp.new()
local a = ACTIONS[args[1]]
if not a then
    A:page { icon = "xmark", tone = "danger", title = "Hasło roota", text = "Nieznana operacja: " .. tostring(args[1]) }
    return
end

-- kernel.sudo: true - zrobione, nil - zle haslo; blad akcji - komunikat
local function attempt(pw)
    local okc, ok, err = pcall(kernel.sudo, pw, a.run)
    if not okc then return false, (tostring(ok):gsub("^.-:%d+: ", "")) end
    return ok, err
end

-- haslo podane niedawno (kernel.sudoValid) - bez pytania
if kernel.sudoValid() and attempt(nil) then return end

local tries = 0
A:page {
    icon = "lock", title = a.title, text = a.text,
    input = { mask = true, placeholder = "Hasło roota" },
    buttons = { a.button, "Anuluj" },
    submit = function(i, pw, field)
        if i ~= 1 then return nil end
        if pw == "" then return "Wpisz hasło roota." end
        local ok, err = attempt(pw)
        if ok then return nil end
        if ok == false then return err end   -- haslo dobre, akcja sie nie udala
        tries = tries + 1
        field:set("")
        if tries >= MAX_TRIES then
            gui.notify("Nieprawidłowe hasło roota", "error")
            return nil
        end
        return ("Nieprawidłowe hasło roota (próba %d z %d)."):format(tries, MAX_TRIES)
    end,
}
