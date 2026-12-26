--[[
  Iskra OS - konta uzytkownikow i uprawnienia do plikow

  * Konta trzymane sa w /iskra/etc/passwd (tylko root moze go czytac).
    Hasla nie sa zapisywane wprost: zapisujemy sol i skrot SHA-256
    liczony wielokrotnie (sol + haslo).
  * root ma pelny dostep. Zwykly uzytkownik:
      - czyta wszystko poza cudzymi katalogami domowymi i /iskra/etc,
      - zapisuje tylko w swoim katalogu domowym, w /tmp i na dyskietkach.
    Pliki systemu (/iskra, /iskra.lua, /startup...) naleza wiec do roota.

  Uwaga: CC nie ma prawdziwej izolacji pamieci - te uprawnienia chronia
  przed pomylkami i przypadkowym zepsuciem systemu, a nie przed kodem,
  ktory celowo obchodzi zabezpieczenia (np. przez bibliotke debug).
]]

local users = {}

local rawfs = fs        -- funkcje fs bez kontroli uprawnien (ustawiane w setup)
local PASSWD = "/iskra/etc/passwd"
local ETC = "iskra/etc"   -- katalog z plikami poufnymi (czyta tylko root)
local kernelRunning, kernelWhoami = nil, nil
local configured = false
local ITERATIONS = 32

-- ---------------------------------------------------------------------
-- SHA-256 (czysta Lua + bit32)
-- ---------------------------------------------------------------------
local band, bor, bxor, bnot = bit32.band, bit32.bor, bit32.bxor, bit32.bnot
local rrotate, rshift = bit32.rrotate, bit32.rshift

local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function add(...)
    local s = 0
    for i = 1, select("#", ...) do s = s + select(i, ...) end
    return s % 4294967296
end

function users.sha256(msg)
    local len = #msg
    msg = msg .. "\128" .. string.rep("\0", (55 - len) % 64)
    local bits = len * 8
    local tail = {}
    for i = 7, 0, -1 do
        tail[#tail + 1] = string.char(math.floor(bits / 2 ^ (i * 8)) % 256)
    end
    msg = msg .. table.concat(tail)
    local H = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
    local w = {}
    for chunk = 1, #msg, 64 do
        for i = 0, 15 do
            local a, b, c, d = msg:byte(chunk + i * 4, chunk + i * 4 + 3)
            w[i] = ((a * 256 + b) * 256 + c) * 256 + d
        end
        for i = 16, 63 do
            local x, y = w[i - 15], w[i - 2]
            local s0 = bxor(rrotate(x, 7), rrotate(x, 18), rshift(x, 3))
            local s1 = bxor(rrotate(y, 17), rrotate(y, 19), rshift(y, 10))
            w[i] = add(w[i - 16], s0, w[i - 7], s1)
        end
        local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
        for i = 0, 63 do
            local S1 = bxor(rrotate(e, 6), rrotate(e, 11), rrotate(e, 25))
            local ch = bxor(band(e, f), band(bnot(e), g))
            local t1 = add(h, S1, ch, K[i + 1], w[i])
            local S0 = bxor(rrotate(a, 2), rrotate(a, 13), rrotate(a, 22))
            local maj = bxor(band(a, b), band(a, c), band(b, c))
            local t2 = add(S0, maj)
            h, g, f, e, d, c, b, a = g, f, e, add(d, t1), c, b, a, add(t1, t2)
        end
        H[1], H[2], H[3], H[4] = add(H[1], a), add(H[2], b), add(H[3], c), add(H[4], d)
        H[5], H[6], H[7], H[8] = add(H[5], e), add(H[6], f), add(H[7], g), add(H[8], h)
    end
    local out = {}
    for i = 1, 8 do out[i] = ("%08x"):format(H[i]) end
    return table.concat(out)
end

local function hashPassword(password, salt, iter)
    local h = users.sha256(salt .. ":" .. password)
    for _ = 2, iter or ITERATIONS do h = users.sha256(h .. salt .. password) end
    return h
end

local function newSalt()
    local t = {}
    for i = 1, 16 do t[i] = ("%x"):format(math.random(0, 15)) end
    return table.concat(t)
end

-- ---------------------------------------------------------------------
-- Plik passwd
-- ---------------------------------------------------------------------
local cache = nil

local function load()
    if cache then return cache end
    local h = rawfs.open(PASSWD, "r")
    if not h then return { users = {} } end
    local data = textutils.unserialize(h.readAll() or "")
    h.close()
    if type(data) ~= "table" or type(data.users) ~= "table" then data = { users = {} } end
    cache = data
    return data
end

local function save(data)
    if not rawfs.isDir(rawfs.getDir(PASSWD)) then rawfs.makeDir(rawfs.getDir(PASSWD)) end
    local h = assert(rawfs.open(PASSWD, "w"))
    h.write(textutils.serialize(data))
    h.close()
    cache = data
end

local function whoami()
    if not kernelRunning or not kernelRunning() then return "root" end -- instalator, start systemu
    return kernelWhoami()
end
local function isRoot() return whoami() == "root" end

--[[ opts: fs (surowe fs, zanim jadro zalozy kontrole uprawnien),
     path (plik passwd), kernel. Mozna wywolac tylko raz - pozniej nikt
     nie podmieni modulowi jadra ani systemu plikow. ]]
function users.setup(opts)
    if configured then return false end
    configured = true
    rawfs = opts.fs or fs
    PASSWD = opts.path or PASSWD
    ETC = rawfs.combine(rawfs.getDir(PASSWD), "")
    if opts.kernel then
        -- kopie funkcji: podmiana pol w tabeli kernel nic nie zmieni
        kernelRunning, kernelWhoami = opts.kernel.isRunning, opts.kernel.whoami
    end
    cache = nil
    math.randomseed(os.epoch and os.epoch("utc") or os.time())
    return true
end

function users.reload() cache = nil end

-- Czy istnieje juz jakiekolwiek konto (pierwsze uruchomienie = nie).
function users.any()
    return next(load().users) ~= nil
end

function users.validName(name)
    if type(name) ~= "string" or not name:match("^[a-z][a-z0-9_]*$") or #name > 16 then
        return false, "Nazwa: male litery, cyfry i _, do 16 znakow"
    end
    if name == "home" or name == "tmp" then return false, "Ta nazwa jest zastrzezona" end
    return true
end

function users.home(name)
    if name == "root" then return "/root" end
    return "/home/" .. name
end

function users.exists(name) return load().users[name] ~= nil end

-- Lista nazw (root na koncu).
function users.list()
    local out = {}
    for name in pairs(load().users) do
        if name ~= "root" then out[#out + 1] = name end
    end
    table.sort(out)
    if load().users.root then out[#out + 1] = "root" end
    return out
end

function users.get(name)
    local u = load().users[name]
    if not u then return nil end
    return { name = name, uid = u.uid, home = users.home(name), admin = name == "root" }
end

function users.check(name, password)
    local u = load().users[name]
    if not u or type(password) ~= "string" then return false end
    return hashPassword(password, u.salt, u.iter) == u.hash
end

local function makeHome(name)
    local home = users.home(name)
    for _, dir in ipairs { home, home .. "/Pulpit", home .. "/.iskra" } do
        if not rawfs.isDir(dir) then rawfs.makeDir(dir) end
    end
end
users.makeHome = function(name)
    if not isRoot() then return false end
    makeHome(name)
    return true
end

-- Dodaje konto (tylko root; przy pierwszym uruchomieniu kazdy).
function users.add(name, password)
    if users.any() and not isRoot() then return false, "Tylko root moze dodawac konta" end
    if name ~= "root" then
        local ok, err = users.validName(name)
        if not ok then return false, err end
    end
    if users.exists(name) then return false, "Konto " .. name .. " juz istnieje" end
    if type(password) ~= "string" or #password < 1 then return false, "Haslo nie moze byc puste" end
    local data = load()
    local uid = 0
    if name ~= "root" then
        uid = 1000
        for _, u in pairs(data.users) do if u.uid >= uid then uid = u.uid + 1 end end
    end
    local salt = newSalt()
    data.users[name] = { uid = uid, salt = salt, hash = hashPassword(password, salt), iter = ITERATIONS }
    save(data)
    makeHome(name)
    return true
end

function users.remove(name)
    if not isRoot() then return false, "Tylko root moze usuwac konta" end
    if name == "root" then return false, "Konta root nie mozna usunac" end
    local data = load()
    if not data.users[name] then return false, "Nie ma konta " .. tostring(name) end
    data.users[name] = nil
    save(data)
    return true
end

-- Usuwa tez katalog domowy (osobno, bo moze byc potrzebna kopia plikow).
function users.removeHome(name)
    if not isRoot() or name == "root" or not users.validName(name) then return false end
    local home = users.home(name)
    if rawfs.exists(home) then rawfs.delete(home) end
    return true
end

-- Zmiana hasla: root moze kazdemu, uzytkownik sobie (podajac stare haslo).
function users.setPassword(name, newPassword, oldPassword)
    local data = load()
    local u = data.users[name]
    if not u then return false, "Nie ma konta " .. tostring(name) end
    if not isRoot() then
        if whoami() ~= name then return false, "Brak uprawnien" end
        if not users.check(name, oldPassword) then return false, "Nieprawidlowe stare haslo" end
    end
    if type(newPassword) ~= "string" or #newPassword < 1 then return false, "Haslo nie moze byc puste" end
    u.salt = newSalt()
    u.hash = hashPassword(newPassword, u.salt)
    u.iter = ITERATIONS
    save(data)
    return true
end

-- ---------------------------------------------------------------------
-- Uprawnienia do plikow
-- ---------------------------------------------------------------------

--[[ Czy uzytkownik moze wykonac operacje na sciezce?
     path - znormalizowana sciezka bez "/" na poczatku, op - "read" | "write" ]]
local function under(path, prefix)
    return path == prefix or path:sub(1, #prefix + 1) == prefix .. "/"
end

function users.policy(user, path, op)
    if user == "root" then return true end
    local first, second = path:match("^([^/]*)/?([^/]*)")
    if op == "read" then
        if first == "home" and second ~= "" and second ~= user then return false end
        if first == "root" then return false end
        if under(path, ETC) then return false end
        return true
    end
    if first == "home" and second == user then return true end
    if first == "tmp" then return true end
    -- dyskietki i inne napedy poza dyskiem komputera
    if first ~= "" and rawfs.exists(first) then
        local drive = rawfs.getDrive(first)
        if drive and drive ~= "hdd" and drive ~= "rom" then return true end
    end
    return false
end

return users
