-- NexiOS - file: rodzaj pliku (po nazwie i zawartosci)
--   file plik...
--   Przyklad: file *   ->   notatki.txt: tekst ASCII
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {})
if not o then return U.exit() end
if #args == 0 then
    U.err("brak pliku")
    U.hint()
    return U.exit()
end
local KINDS = {
    lua = "program Lua", nfp = "obraz NFP (Paint)", nft = "obraz NFT", bimg = "obraz BIMG",
    ipx = "ikona NexiOS", iwp = "tapeta NexiOS", cpp = "kod C++", cc = "kod C++", c = "kod C",
    h = "naglowek C/C++", hpp = "naglowek C++", md = "tekst Markdown",
    json = "dane JSON", cfg = "ustawienia", log = "dziennik", csv = "tabela CSV", py = "kod Python",
}
-- poprawny UTF-8 (urwany znak na koncu fragmentu sie nie liczy)
local function utf8ok(s)
    local i, n = 1, #s
    while i <= n do
        local c = s:byte(i)
        local len = (c < 0x80 and 1) or (c >= 0xC2 and c <= 0xDF and 2) or (c >= 0xE0 and c <= 0xEF and 3)
            or (c >= 0xF0 and c <= 0xF4 and 4) or nil
        if not len then return false end
        for k = 1, len - 1 do
            local d = s:byte(i + k)
            if not d then return true end
            if d < 0x80 or d > 0xBF then return false end
        end
        i = i + len
    end
    return true
end
-- kodowanie tekstu albo nil (dane binarne)
local function encoding(s)
    if s:find("\0", 1, true) then return nil end
    local ctrl = select(2, s:gsub("[\1-\8\11\12\14-\31\127]", ""))
    if ctrl > #s / 20 then return nil end
    if not s:find("[\128-\255]") then return "ASCII" end
    if utf8ok(s) then return "UTF-8" end
    return "8-bitowy"
end
local width = 0
local list = U.expand(args)
for _, s in ipairs(list) do width = math.max(width, #s.name) end
for _, s in ipairs(list) do
    local kind
    if not fs.exists(s.path) then
        kind = "nie ma takiego pliku ani katalogu"
        U.ok = false
    elseif fs.isDir(s.path) then
        kind = "katalog"
    else
        local data = U.read(s.path)
        if not data then
            kind = "brak dostepu"
        elseif #data == 0 then
            kind = "pusty"
        else
            local ext = (s.name:match("%.([%w_]+)$") or ""):lower()
            local head = data:sub(1, 4096)
            local enc = encoding(head)
            if ext == "bimg" or ext == "ipx" or ext == "iwp" then
                kind = KINDS[ext]
            elseif not enc then
                kind = "dane binarne"
            elseif head:sub(1, 2) == "#!" then
                kind = "skrypt (" .. head:match("^#!%s*(%S*)") .. "), tekst " .. enc
            elseif KINDS[ext] then
                kind = KINDS[ext] .. " (" .. enc .. ")"
            else
                kind = "tekst " .. enc
            end
        end
    end
    print(s.name .. ":" .. (" "):rep(width - #s.name + 1) .. kind)
end
U.exit()
