-- NexiOS - cd: zmienia biezacy katalog
--   cd [katalog]      bez argumentu - katalog domowy (~)
--   cd -              poprzedni katalog          cd ..  - katalog nadrzedny
--   Przyklady: cd Pulpit   cd /iskra/bin   cd ~   cd ..
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local args = { ... }
if args[1] == "--help" then return U.help() end
if #args > 1 then
    U.err("za duzo argumentow")
    return U.exit()
end
-- shell, w ktorym zapamietujemy poprzedni katalog (w potoku - kopia shella)
local real = shell
while rawget(real, "setDir") == nil do
    local mt = getmetatable(real)
    if not (mt and type(mt.__index) == "table") then break end
    real = mt.__index
end

local a = args[1] or "~"
local target
if a == "-" then
    target = rawget(real, "__oldpwd")
    if not target then
        U.err("brak poprzedniego katalogu")
        return U.exit()
    end
    print("/" .. target)
else
    target = U.path(a)
end
if not fs.exists(target) then
    U.err(a .. ": nie ma takiego katalogu")
elseif not fs.isDir(target) then
    U.err(a .. ": nie jest katalogiem")
else
    rawset(real, "__oldpwd", shell.dir())
    shell.setDir(target)
end
U.exit()
