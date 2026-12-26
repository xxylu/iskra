-- Przykladowy demon systemowy: co minute usuwa z /tmp pliki starsze niz
-- 30 minut. Wlaczenie: sudo daemon enable czyszczenie-tmp
--                      sudo daemon start czyszczenie-tmp
local MAX_AGE = 30 * 60 * 1000 -- ms

print("Start: pilnuje /tmp (pliki starsze niz 30 min)")
while true do
    local now = os.epoch("utc")
    local removed = 0
    for _, name in ipairs(fs.list("/tmp")) do
        local path = fs.combine("/tmp", name)
        local ok, attr = pcall(fs.attributes, path)
        if ok and attr and not attr.isDir and now - (attr.modified or now) > MAX_AGE then
            fs.delete(path)
            removed = removed + 1
        end
    end
    if removed > 0 then print("Usunieto plikow: " .. removed) end
    sleep(60)
end
