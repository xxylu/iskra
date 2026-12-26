--[[
  Iskra OS - Muzyka: odtwarzacz i pianino na glosniku (speaker)

  Wymaga glosnika (blok "Speaker") podlaczonego do komputera - z dowolnej
  strony albo przez modem przewodowy. Gdy glosnikow jest kilka, graja
  wszystkie naraz.

  Odtwarzacz:
    * pliki .dfpwm (dzwiek; z mp3: ffmpeg -i a.mp3 -ac 1 -ar 48000 a.dfpwm),
    * pliki .mel (melodie z nut - format nizej, zapisuje je tez Pianino),
    * kilka wbudowanych melodii.
    Utwory leza w ~/Muzyka. "URL" pobiera plik .dfpwm z internetu.
    Spacja - graj/pauza, strzalki lewo/prawo - przewijanie o 5 s,
    gora/dol + Enter - wybor utworu, +/- - glosnosc, Tab - Pianino.

  Pianino: klikaj w klawisze albo graj z klawiatury (dolny rzad z x c v
  b n m , . / i q w e r - biale klawisze, rzad wyzej - czarne).
  Strzalki lewo/prawo zmieniaja instrument. "Nagraj" zapisuje to, co
  zagrasz, jako plik .mel w ~/Muzyka.

  Format .mel (zwykly tekst):
    # tytul: Moja melodia     <- komentarz: # na poczatku linii albo po spacji
    tempo 120                 <- uderzenia na minute (mozna zmieniac w trakcie)
    instrument flute          <- harp, bass, flute, bell, guitar, chime ...
    C4 D4 E4:2 -:1 C4+E4+G4:2 F#4@bell:0.5
  Nuta = nazwa + oktawa (C4, F#4, Bb3), po ":" dlugosc w uderzeniach
  (domyslnie 1), "-" to pauza, "+" laczy nuty w akord, "@" zmienia
  instrument jednej nuty. Glosnik gra od F#3 do F#5 - nuty spoza
  zakresu sa przenoszone o oktawe.
]]

local args = { ... }
local th = ui.theme
local hb = ui.hitbox()
local dfpwm = require("cc.audio.dfpwm")

local HOME = gui.home()
local MUSIC = fs.combine(HOME, "Muzyka")
local CFG = fs.combine(HOME, ".iskra/muzyka.cfg")
local CHUNK = 16 * 1024          -- bajtow dfpwm na porcje (ok. 2,7 s dzwieku)
local BYTES_PER_SEC = 6000       -- 48000 probek/s, 8 probek na bajt

local INSTRUMENTS = {
    "harp", "bass", "flute", "bell", "guitar", "chime", "xylophone", "iron_xylophone",
    "cow_bell", "didgeridoo", "bit", "banjo", "pling", "basedrum", "snare", "hat",
}
local INST_LABEL = {
    harp = "Pianino (harfa)", bass = "Bas", flute = "Flet", bell = "Dzwonek", guitar = "Gitara",
    chime = "Dzwonki", xylophone = "Ksylofon", iron_xylophone = "Wibrafon", cow_bell = "Krowi dzwonek",
    didgeridoo = "Didgeridoo", bit = "8-bit", banjo = "Banjo", pling = "Pling",
    basedrum = "Beben", snare = "Werbel", hat = "Talerz",
}
local VALID_INST = {}
for _, n in ipairs(INSTRUMENTS) do VALID_INST[n] = true end

-- ---------------------------------------------------------------------
-- Ustawienia
-- ---------------------------------------------------------------------
local cfg = { volume = 70, repeatMode = "all", shuffle = false, instrument = "harp" }
do
    local h = fs.open(CFG, "r")
    if h then
        local data = textutils.unserialize(h.readAll() or "")
        h.close()
        if type(data) == "table" then
            for k, v in pairs(data) do if cfg[k] ~= nil and type(v) == type(cfg[k]) then cfg[k] = v end end
        end
    end
    if not VALID_INST[cfg.instrument] then cfg.instrument = "harp" end
    cfg.volume = math.max(0, math.min(100, cfg.volume))
end

local function saveCfg()
    pcall(function()
        if not fs.isDir(fs.getDir(CFG)) then fs.makeDir(fs.getDir(CFG)) end
        local h = fs.open(CFG, "w")
        h.write(textutils.serialize(cfg))
        h.close()
    end)
end

-- ---------------------------------------------------------------------
-- Glosniki
-- ---------------------------------------------------------------------
local speakers = {}

local function findSpeakers()
    speakers = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "speaker") then speakers[#speakers + 1] = name end
    end
end
findSpeakers()

local function vol() return cfg.volume / 100 * 3 end

local function playNote(inst, pitch, volume)
    for _, name in ipairs(speakers) do
        pcall(peripheral.call, name, "playNote", inst, volume or vol(), pitch)
    end
end

local function stopSpeakers()
    for _, name in ipairs(speakers) do pcall(peripheral.call, name, "stop") end
end

-- ---------------------------------------------------------------------
-- Nuty
-- ---------------------------------------------------------------------
local NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
local SEMI = { C = 0, D = 2, E = 4, F = 5, G = 7, A = 9, B = 11 }

-- wysokosc glosnika (0 = F#3 ... 24 = F#5) -> nazwa nuty
local function noteName(p)
    local midi = 54 + p
    return NAMES[midi % 12 + 1] .. (math.floor(midi / 12) - 1)
end

-- "C#4" -> wysokosc 0..24 (przeniesiona o oktawy do zakresu glosnika)
local function parsePitch(tok)
    local l, acc, oct = tok:match("^([A-Ga-g])([#b]?)(%-?%d)$")
    if not l then return nil end
    local midi = (tonumber(oct) + 1) * 12 + SEMI[l:upper()] + (acc == "#" and 1 or acc == "b" and -1 or 0)
    local p = midi - 54
    while p < 0 do p = p + 12 end
    while p > 24 do p = p - 12 end
    return p
end

-- Tekst .mel -> utwor { title, events = { {t, beats, notes = {{pitch, inst}}} }, length }
local function parseMel(text, defaultTitle)
    local song = { title = defaultTitle, events = {}, kind = "mel" }
    local tempo, inst, t = 120, "harp", 0
    local lineNo = 0
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        lineNo = lineNo + 1
        local title = line:match("^%s*#%s*[Tt]ytul%s*:%s*(.-)%s*$")
        if title and title ~= "" then song.title = title end
        -- komentarz: "#" na poczatku linii albo po spacji ("F#4" to nuta)
        line = line:gsub("^%s*#.*$", ""):gsub("%s#.*$", "")
        local words = {}
        for w in line:gmatch("%S+") do words[#words + 1] = w end
        local i = 1
        while i <= #words do
            local w = words[i]
            if w == "tempo" then
                tempo = tonumber(words[i + 1])
                if not tempo or tempo <= 0 then return nil, "linia " .. lineNo .. ": zle tempo" end
                i = i + 2
            elseif w == "instrument" then
                inst = words[i + 1]
                if not VALID_INST[inst] then return nil, "linia " .. lineNo .. ": nie ma instrumentu " .. tostring(inst) end
                i = i + 2
            else
                local body, dur = w:match("^([^:]+):(.+)$")
                body = body or w
                local beats = dur and tonumber(dur) or 1
                if not beats or beats <= 0 then return nil, "linia " .. lineNo .. ": zla dlugosc w \"" .. w .. "\"" end
                local notes = {}
                if body ~= "-" then
                    for part in body:gmatch("[^+]+") do
                        local name, ni = part:match("^([^@]+)@(.+)$")
                        name, ni = name or part, ni or inst
                        local p = parsePitch(name)
                        if not p then return nil, "linia " .. lineNo .. ": nie znam nuty \"" .. part .. "\"" end
                        if not VALID_INST[ni] then return nil, "linia " .. lineNo .. ": nie ma instrumentu " .. ni end
                        notes[#notes + 1] = { p, ni }
                    end
                end
                local secs = beats * 60 / tempo
                song.events[#song.events + 1] = { t = t, notes = notes }
                t = t + secs
                i = i + 1
            end
        end
    end
    if #song.events == 0 then return nil, "brak nut" end
    song.length = t
    return song
end

-- Wbudowane melodie (ludowe i klasyczne - domena publiczna)
local BUILTIN = {
    { title = "Oda do radosci (Beethoven)", text = [[
tempo 130
instrument flute
E4 E4 F4 G4 G4 F4 E4 D4 C4 C4 D4 E4 E4:1.5 D4:0.5 D4:2
E4 E4 F4 G4 G4 F4 E4 D4 C4 C4 D4 E4 D4:1.5 C4:0.5 C4:2
D4 D4 E4 C4 D4 E4:0.5 F4:0.5 E4 C4 D4 E4:0.5 F4:0.5 E4 D4 C4 D4 G3:2
E4 E4 F4 G4 G4 F4 E4 D4 C4 C4 D4 E4 D4:1.5 C4:0.5 C4:2
]] },
    { title = "Dla Elizy (Beethoven)", text = [[
tempo 120
instrument harp
E5:.5 D#5:.5 E5:.5 D#5:.5 E5:.5 B4:.5 D5:.5 C5:.5 A4+A3:1 -:.5
C4:.5 E4:.5 A4:.5 B4+E3:1 -:.5 E4:.5 G#4:.5 B4:.5 C5+A3:1 -:.5
E4:.5 E5:.5 D#5:.5 E5:.5 D#5:.5 E5:.5 B4:.5 D5:.5 C5:.5 A4+A3:1 -:.5
C4:.5 E4:.5 A4:.5 B4+E3:1 -:.5 E4:.5 C5:.5 B4:.5 A4+A3:2
]] },
    { title = "Panie Janie", text = [[
tempo 110
instrument bell
C4 D4 E4 C4 C4 D4 E4 C4 E4 F4 G4:2 E4 F4 G4:2
G4:.5 A4:.5 G4:.5 F4:.5 E4 C4 G4:.5 A4:.5 G4:.5 F4:.5 E4 C4
C4 G3 C4:2 C4 G3 C4:2
]] },
    { title = "Mrugaj, mrugaj, gwiazdko ma", text = [[
tempo 100
instrument chime
C4 C4 G4 G4 A4 A4 G4:2 F4 F4 E4 E4 D4 D4 C4:2
G4 G4 F4 F4 E4 E4 D4:2 G4 G4 F4 F4 E4 E4 D4:2
C4 C4 G4 G4 A4 A4 G4:2 F4 F4 E4 E4 D4 D4 C4:2
]] },
}

-- Rytm perkusji z basem - pokazuje akordy i rozne instrumenty naraz
do
    local parts = { "tempo 120" }
    for _, root in ipairs { "C4", "C4", "A3", "A3", "F4", "F4", "G3", "G3" } do
        parts[#parts + 1] = ("%s@bass+F#4@basedrum+F#5@hat:.5 F#5@hat:.5 %s@bass+F#4@snare+F#5@hat:.5 F#5@hat:.5")
            :format(root, root)
    end
    parts[#parts + 1] = "C4@bass+F#4@basedrum+F#5@snare:2"
    BUILTIN[#BUILTIN + 1] = { title = "Rytm (perkusja + bas)", text = table.concat(parts, "\n") }
end

-- ---------------------------------------------------------------------
-- Biblioteka
-- ---------------------------------------------------------------------
local player          -- stan odtwarzacza (nizej)
local library = {}   -- { title, kind = "demo"|"mel"|"dfpwm", path?, text?, length? }
local sel, listScroll = 1, 0
local follow = true  -- przewin liste do zaznaczenia przy rysowaniu
local status, statusColor = nil, nil

local function setStatus(text, color)
    status, statusColor = text, color
end

local function readFile(path, binary)
    local h = fs.open(path, binary and "rb" or "r")
    if not h then return nil end
    local data = h.readAll()
    h.close()
    return data
end

local function trackFromPath(path)
    local name = fs.getName(path)
    local ext = name:match("%.([^.]+)$")
    ext = ext and ext:lower()
    if ext == "dfpwm" then
        return { title = name:gsub("%.[^.]+$", ""), kind = "dfpwm", path = path,
            length = fs.getSize(path) / BYTES_PER_SEC }
    elseif ext == "mel" then
        local t = { title = name:gsub("%.[^.]+$", ""), kind = "mel", path = path }
        local text = readFile(path)
        local song = text and parseMel(text, t.title)
        if song then t.title, t.length = song.title, song.length end
        return t
    end
end

local extra = {}     -- pliki otwarte spoza ~/Muzyka

local function scanLibrary(keepPath)
    local cur = library[sel]
    library = {}
    for _, b in ipairs(BUILTIN) do
        local song = parseMel(b.text, b.title)
        library[#library + 1] = { title = b.title, kind = "demo", text = b.text, length = song and song.length }
    end
    if not fs.isDir(MUSIC) then pcall(fs.makeDir, MUSIC) end
    local files = fs.isDir(MUSIC) and fs.list(MUSIC) or {}
    table.sort(files, function(a, b) return a:lower() < b:lower() end)
    for _, name in ipairs(files) do
        local t = trackFromPath(fs.combine(MUSIC, name))
        if t then library[#library + 1] = t end
    end
    for _, path in ipairs(extra) do
        if fs.exists(path) then
            local t = trackFromPath(path)
            if t then library[#library + 1] = t end
        end
    end
    -- grany utwor mogl zmienic miejsce na liscie
    if player.trackKey then
        player.track = nil
        for i, t in ipairs(library) do
            if (t.path or t.title) == player.trackKey then player.track = i end
        end
    end
    -- zachowaj zaznaczenie
    local want = keepPath or (cur and (cur.path or cur.title))
    sel = math.min(math.max(1, sel), #library)
    if want then
        for i, t in ipairs(library) do
            if t.path == want or (not t.path and t.title == want) then sel = i end
        end
    end
end

-- ---------------------------------------------------------------------
-- Odtwarzanie
-- ---------------------------------------------------------------------
player = {
    track = nil, trackKey = nil,      -- indeks w bibliotece
    state = "stop",   -- "stop" | "play" | "pause"
    pos = 0,          -- pozycja w sekundach (gdy pauza / stop)
    base = 0,         -- os.clock() odpowiadajacy pozycji 0 (gdy gra)
    length = 0,
    title = nil,
    song = nil,       -- utwor z nut
    idx = 1, noteTimer = nil,
    audio = nil,      -- stan dfpwm
}
local levels = {}     -- poziom dzwieku w czasie (klucz: dziesiate czesci sekundy)
local uiTimer = nil
local resync          -- definicja nizej

local function position()
    if player.state == "play" then
        local p = os.clock() - player.base
        if player.audio then p = math.min(p, player.audio.queued) end
        return math.min(p, player.length)
    end
    return player.pos
end

local function closeAudio()
    local a = player.audio
    if a and a.h then pcall(a.h.close) end
    player.audio = nil
end

local function stopPlayback(keepPos)
    if player.noteTimer then os.cancelTimer(player.noteTimer) end
    player.noteTimer = nil
    player.pos = keepPos and position() or 0
    closeAudio()
    stopSpeakers()
    player.state = keepPos and "pause" or "stop"
    if not keepPos then gui.setTitle("Muzyka") end
end

local function markLevel(t, v)
    local k = math.floor(t * 10)
    levels[k] = math.max(levels[k] or 0, v)
end

local function levelAt(t)
    local k = math.floor(t * 10)
    return math.max(levels[k] or 0, (levels[k - 1] or 0) * 0.6, (levels[k - 2] or 0) * 0.3)
end

-- --- melodie z nut ---
local function scheduleNotes()
    local song = player.song
    local ev = song.events[player.idx]
    if not ev then
        player.noteTimer = os.startTimer(math.max(0.05, song.length - position()))
        return
    end
    local wait = player.base + ev.t - os.clock()
    player.noteTimer = os.startTimer(math.max(0, wait))
end

local function noteTick()
    local song = player.song
    local ev = song.events[player.idx]
    if not ev then return "end" end
    for _, n in ipairs(ev.notes) do
        playNote(n[2], n[1])
        markLevel(ev.t, 0.35 + 0.65 * n[1] / 24)
    end
    player.idx = player.idx + 1
    scheduleNotes()
end

-- --- dfpwm ---
local function openAudio(path, offset)
    local h = fs.open(path, "rb")
    if not h then return nil, "Nie mozna otworzyc " .. path end
    offset = math.floor(offset)
    if offset > 0 then
        local ok = h.seek and pcall(h.seek, "set", offset)
        if not ok then h.read(offset) end
    end
    return { h = h, decoder = dfpwm.make_decoder(), queued = offset / BYTES_PER_SEC, waiting = {} }
end

-- Wysyla do glosnikow kolejne porcje, dopoki przyjmuja (bufor glosnika
-- ma ograniczony rozmiar - reszta po zdarzeniu "speaker_audio_empty").
local function feedAudio()
    local a = player.audio
    if not a then return end
    while true do
        if not a.buffer then
            if a.eof then return end
            local chunk = a.h.read(CHUNK)
            if not chunk or #chunk == 0 then
                a.eof = true
                return
            end
            a.buffer = a.decoder(chunk)
            -- poziom glosnosci co 0,1 s (do wizualizacji)
            local step = 4800
            for i = 1, #a.buffer, step do
                local sum, n = 0, 0
                for j = i, math.min(#a.buffer, i + step - 1), 16 do
                    sum = sum + math.abs(a.buffer[j])
                    n = n + 1
                end
                markLevel(a.queued + (i - 1) / 48000, math.min(1, ((sum / n) / 50) ^ 0.7))
            end
            a.queued = a.queued + #chunk / BYTES_PER_SEC
            a.waiting = {}
            for _, name in ipairs(speakers) do a.waiting[name] = true end
        end
        for name in pairs(a.waiting) do
            local ok, accepted = pcall(peripheral.call, name, "playAudio", a.buffer, vol())
            if not ok or accepted then a.waiting[name] = nil end
        end
        if next(a.waiting) then return end
        a.buffer = nil
    end
end

local function startUiTimer()
    if not uiTimer then uiTimer = os.startTimer(0.2) end
end

-- Uruchamia utwor nr i od pozycji pos (sekundy).
local function playTrack(i, pos)
    local t = library[i]
    if not t then return end
    stopPlayback(false)
    levels = {}
    pos = pos or 0
    player.track, player.title, player.trackKey = i, t.title, t.path or t.title
    player.song = nil
    if t.kind == "dfpwm" then
        if not fs.exists(t.path) then return setStatus("Nie ma pliku " .. t.path, th.error) end
        player.length = fs.getSize(t.path) / BYTES_PER_SEC
        pos = math.max(0, math.min(pos, player.length))
        -- poczatek porcji wyrownany do bajtu
        local a, err = openAudio(t.path, pos * BYTES_PER_SEC)
        if not a then return setStatus(err, th.error) end
        player.audio = a
        pos = a.queued
    else
        local text = t.text or readFile(t.path)
        local song, err = parseMel(text or "", t.title)
        if not song then return setStatus(t.title .. ": " .. tostring(err), th.error) end
        player.song, player.length = song, song.length
        pos = math.max(0, math.min(pos, song.length))
        player.idx = 1
        while song.events[player.idx] and song.events[player.idx].t < pos - 1e-6 do player.idx = player.idx + 1 end
    end
    player.state = "play"
    player.base = os.clock() - pos
    if #speakers == 0 then
        setStatus("Brak glosnika - podlacz Speaker do komputera", th.warn)
    else
        setStatus(nil)
    end
    if player.audio then feedAudio() else scheduleNotes() end
    gui.setTitle("Muzyka - " .. t.title)
    startUiTimer()
end

local function pause()
    if player.state == "play" then
        stopPlayback(true)
    elseif player.state == "pause" and player.track then
        playTrack(player.track, player.pos)
    else
        playTrack(sel)
    end
end

local function seek(pos)
    if player.track and player.state ~= "stop" then
        if player.state == "play" then
            playTrack(player.track, pos)
        else
            player.pos = math.max(0, math.min(pos, player.length))
        end
    end
end

local function nextIndex(dir)
    local n = #library
    if n == 0 then return nil end
    local cur = player.track or sel
    if cfg.shuffle and n > 1 then
        local r
        repeat r = math.random(1, n) until r ~= cur
        return r
    end
    local i = cur + dir
    if i > n then i = 1 elseif i < 1 then i = n end
    return i
end

local function trackEnded()
    if cfg.repeatMode == "one" then
        playTrack(player.track)
    elseif cfg.repeatMode == "all" then
        playTrack(nextIndex(1))
        sel = player.track or sel
    else
        local last = player.track
        stopPlayback(false)
        player.track = last
        if not cfg.shuffle and last and last < #library then
            sel = last + 1
            playTrack(sel)
        end
    end
end

-- ---------------------------------------------------------------------
-- Pianino: klawisze, nagrywanie
-- ---------------------------------------------------------------------
local WHITE = { 1, 3, 5, 6, 8, 10, 11, 13, 15, 17, 18, 20, 22, 23 }   -- G3 .. F5
local WHITE_KEYS = "zxcvbnm,./qwer"
local BLACK_KEYS = { a = 0, s = 2, d = 4, g = 7, h = 9, k = 12, l = 14, [";"] = 16, ["2"] = 19, ["3"] = 21, ["5"] = 24 }
local KEY_OF = {}            -- wysokosc -> znak klawiatury
local PITCH_OF = {}          -- znak -> wysokosc
for i, p in ipairs(WHITE) do
    local c = WHITE_KEYS:sub(i, i)
    KEY_OF[p], PITCH_OF[c] = c, p
end
for c, p in pairs(BLACK_KEYS) do KEY_OF[p], PITCH_OF[c] = c, p end

local pressed = {}           -- wysokosc -> os.clock() zgaszenia podswietlenia
local recent = {}            -- ostatnio zagrane nuty (nazwy)
local rec = nil              -- { start, events = {{t, pitch, inst}} }

local function pianoNote(p)
    playNote(cfg.instrument, p)
    pressed[p] = os.clock() + 0.25
    table.insert(recent, 1, noteName(p))
    while #recent > 8 do table.remove(recent) end
    if rec then
        rec.events[#rec.events + 1] = { t = os.clock() - rec.start, p = p, inst = cfg.instrument }
    end
    if #speakers == 0 then setStatus("Brak glosnika - podlacz Speaker do komputera", th.warn) end
    startUiTimer()
end

local function fmtBeats(b)
    local s = ("%.2f"):format(b):gsub("0+$", ""):gsub("%.$", "")
    return s
end

-- Zamienia nagranie na tekst .mel (tempo 120: uderzenie = 0,5 s,
-- dlugosci zaokraglone do cwiercnuty uderzenia).
local function recordingToMel(r, title)
    local groups = {}
    for _, e in ipairs(r.events) do
        local g = groups[#groups]
        if g and e.t - g.t < 0.06 then
            g.notes[#g.notes + 1] = e
        else
            groups[#groups + 1] = { t = e.t, notes = { e } }
        end
    end
    local out = { "# tytul: " .. title, "# nagrano w Iskra OS (Muzyka -> Pianino)", "tempo 120",
        "instrument " .. groups[1].notes[1].inst }
    local inst = groups[1].notes[1].inst
    local line = {}
    for i, g in ipairs(groups) do
        local nextT = groups[i + 1] and groups[i + 1].t
        local beats = nextT and math.max(0.25, math.floor((nextT - g.t) / 0.5 * 4 + 0.5) / 4) or 1
        local parts = {}
        for _, e in ipairs(g.notes) do
            parts[#parts + 1] = noteName(e.p) .. (e.inst ~= inst and ("@" .. e.inst) or "")
        end
        line[#line + 1] = table.concat(parts, "+") .. (beats ~= 1 and (":" .. fmtBeats(beats)) or "")
        if #line >= 8 then
            out[#out + 1] = table.concat(line, " ")
            line = {}
        end
    end
    if #line > 0 then out[#out + 1] = table.concat(line, " ") end
    return table.concat(out, "\n") .. "\n"
end

local function toggleRecording()
    if not rec then
        rec = { start = os.clock(), events = {} }
        setStatus("Nagrywanie... zagraj cos i kliknij Stop", th.error)
        startUiTimer()
        return
    end
    local r = rec
    rec = nil
    if #r.events == 0 then
        setStatus("Nic nie nagrano")
        return
    end
    if not fs.isDir(MUSIC) then fs.makeDir(MUSIC) end
    local n = 1
    while fs.exists(fs.combine(MUSIC, "nagranie-" .. n .. ".mel")) do n = n + 1 end
    local path = fs.combine(MUSIC, "nagranie-" .. n .. ".mel")
    local h = fs.open(path, "w")
    if not h then
        setStatus("Nie mozna zapisac " .. path, th.error)
        return
    end
    h.write(recordingToMel(r, "Nagranie " .. n))
    h.close()
    scanLibrary(path)
    setStatus("Zapisano ~/Muzyka/nagranie-" .. n .. ".mel", th.ok)
    gui.notify("Nagranie zapisane: nagranie-" .. n .. ".mel", "ok")
end

-- ---------------------------------------------------------------------
-- Pobieranie z internetu
-- ---------------------------------------------------------------------
local download = nil

local function startDownload()
    if not http then
        setStatus("HTTP jest wylaczone w konfiguracji serwera", th.error)
        return
    end
    local url = ui.prompt("Pobierz utwor", "Adres pliku .dfpwm:", "https://")
    if not url or url == "" or url == "https://" then return end
    local ok, err = http.checkURL(url)
    if not ok then
        setStatus("Zly adres: " .. tostring(err), th.error)
        return
    end
    local name = url:match("([^/?#]+)%.[dD][fF][pP][wW][mM]") or url:match("([^/?#]+)/?$") or "utwor"
    name = name:gsub("[^%w%-_ ]", "_"):sub(1, 30)
    download = { url = url, name = name }
    http.request { url = url, binary = true }
    setStatus("Pobieranie " .. name .. "...")
end

local function finishDownload(handle)
    local d = download
    download = nil
    local data = handle.readAll()
    handle.close()
    if not data or #data == 0 then
        return setStatus("Pobrany plik jest pusty", th.error)
    end
    if not fs.isDir(MUSIC) then fs.makeDir(MUSIC) end
    local path = fs.combine(MUSIC, d.name .. ".dfpwm")
    local n = 2
    while fs.exists(path) do
        path = fs.combine(MUSIC, d.name .. "-" .. n .. ".dfpwm")
        n = n + 1
    end
    local h = fs.open(path, "wb")
    if not h then return setStatus("Nie mozna zapisac " .. path, th.error) end
    h.write(data)
    h.close()
    scanLibrary(path)
    setStatus("Pobrano " .. fs.getName(path) .. " (" .. ui.formatSize(#data) .. ")", th.ok)
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local tab = "player"   -- "player" | "piano"
local W, H
local layout = {}

local function fmtTime(s)
    s = math.max(0, math.floor(s or 0))
    return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

local function drawTabs()
    ui.fill(1, 1, W, 1, th.panel)
    local x = 1
    for _, t in ipairs { { "player", "Odtwarzacz" }, { "piano", "Pianino" } } do
        local label = " " .. t[2] .. " "
        local on = tab == t[1]
        ui.write(x, 1, label, on and th.fg or th.panelText, on and th.bg or th.panel)
        hb:add("tab", x, 1, #label, 1, t[1])
        x = x + #label
    end
    local right = #speakers == 0 and "Brak glosnika" or (#speakers == 1 and "Glosnik" or (#speakers .. " glosniki"))
    if tab == "player" and W >= 44 then
        local bx = W - 13
        bx = bx + ui.button(hb, "folder", bx, 1, "Folder", "flat")
        ui.button(hb, "url", bx, 1, "URL", "flat")
        right = nil
    end
    if right and x + #right + 2 <= W then
        ui.write(W - #right, 1, right, #speakers == 0 and th.error or th.mutedText, th.panel)
    end
end

local function drawVisualizer(y, h, x, w)
    local now = position()
    local playing = player.state == "play"
    local bars = math.floor((w + 1) / 2)
    local x1 = x + math.floor((w - (bars * 2 - 1)) / 2)
    for b = 0, bars - 1 do
        -- slupki: historia glosnosci co 0,1 s (najnowsza po prawej)
        local v = 0
        if player.state ~= "stop" then v = levelAt(now - (bars - 1 - b) * 0.1) end
        local cells = math.floor(v * h + 0.5)
        for r = 1, h do                       -- r = 1 to dolny wiersz
            local c = th.bg
            if r <= cells then
                if not playing then c = th.muted
                elseif r == h then c = colors.red
                elseif r > h / 2 then c = colors.orange
                else c = colors.yellow end
            end
            ui.write(x1 + b * 2, y + h - r, " ", c, c)
        end
    end
end

local function drawPlayer()
    local listTop, listBottom = 2, H - 6
    local visible = listBottom - listTop + 1
    if follow then
        if sel > listScroll + visible then listScroll = sel - visible end
        if sel <= listScroll then listScroll = sel - 1 end
        follow = false
    end
    listScroll = math.max(0, math.min(listScroll, #library - visible))
    for r = 1, visible do
        local i = listScroll + r
        local t = library[i]
        local y = listTop + r - 1
        if t then
            local isSel = i == sel
            local isCur = i == player.track and player.state ~= "stop"
            local bg = isSel and th.select or th.bg
            local fg = isSel and th.selectText or (isCur and th.accent or th.fg)
            local tag = t.kind == "demo" and "demo" or t.kind
            local dur = t.length and fmtTime(t.length) or "?"
            local right = " " .. tag .. " " .. ("%5s"):format(dur) .. " "
            local icon = isCur and (player.state == "play" and "\16 " or "| ") or "\14 "
            ui.write(1, y, ui.pad(" " .. icon .. ui.trunc(t.title, W - #right - 4), W - #right), fg, bg)
            ui.write(W - #right + 1, y, right, isSel and th.selectText or th.mutedText, bg)
            hb:add("track", 1, y, W, 1, i)
        else
            ui.fill(1, y, W, 1, th.bg)
        end
    end
    if #library <= (#BUILTIN) and visible > #library + 1 then
        ui.write(3, listTop + #library + 1, ui.trunc("Wrzuc pliki .dfpwm albo .mel do ~/Muzyka", W - 4), th.mutedText, th.bg)
    end

    -- teraz grane / status
    local y = H - 5
    ui.fill(1, y, W, 1, th.bg)
    if status then
        ui.write(2, y, ui.trunc(status, W - 2), statusColor or th.mutedText, th.bg)
    elseif player.track and player.state ~= "stop" then
        ui.write(2, y, ui.trunc((player.state == "pause" and "Pauza: " or "Teraz: ") .. (player.title or ""), W - 2), th.fg, th.bg)
    elseif download then
        ui.write(2, y, "Pobieranie...", th.mutedText, th.bg)
    else
        ui.write(2, y, ui.trunc("Wybierz utwor i nacisnij \16 (albo Enter)", W - 2), th.mutedText, th.bg)
    end
    -- wizualizacja
    drawVisualizer(H - 4, 3, 2, W - 2)

    -- pasek postepu
    local pos = position()
    local len = player.state ~= "stop" and player.length or (library[sel] and library[sel].length) or 0
    local left, right = fmtTime(pos), fmtTime(len)
    y = H - 1
    ui.fill(1, y, W, 1, th.bg)
    ui.write(2, y, left, th.mutedText, th.bg)
    ui.write(W - #right, y, right, th.mutedText, th.bg)
    local bx, bw = 3 + #left, W - #left - #right - 5
    local fill = len > 0 and math.floor(bw * math.min(1, pos / len) + 0.5) or 0
    ui.fill(bx, y, bw, 1, th.muted)
    if fill > 0 then ui.fill(bx, y, fill, 1, th.accent) end
    layout.bar = { x = bx, w = bw }
    hb:add("bar", bx, y, bw, 1)

    -- przyciski
    y = H
    ui.fill(1, y, W, 1, th.panel)
    local x = 2
    x = x + ui.button(hb, "prev", x, y, "\17\17", "flat")
    x = x + ui.button(hb, "play", x, y, player.state == "play" and "||" or "\16 ", "primary") + 0
    x = x + ui.button(hb, "next", x, y, "\16\16", "flat") + 1
    local rep = ({ all = "Powtarzaj: wsz.", one = "Powtarzaj: 1", none = "Bez powt." })[cfg.repeatMode]
    if W < 56 then rep = ({ all = "Powt:wsz", one = "Powt:1", none = "Powt:-" })[cfg.repeatMode] end
    x = x + ui.button(hb, "repeat", x, y, rep, "flat")
    ui.button(hb, "shuffle", x, y, cfg.shuffle and "Losowo" or "Kolejno", "flat")
    local vtxt = ("%3d%%"):format(cfg.volume)
    local vx = W - 10
    ui.button(hb, "vol-", vx, y, "-", "flat")
    ui.write(vx + 3, y, vtxt, th.panelText, th.panel)
    ui.button(hb, "vol+", vx + 3 + #vtxt, y, "+", "flat")
end

local function drawPiano()
    -- pasek instrumentu
    local y = 2
    ui.fill(1, y, W, 1, th.bg)
    local x = 2
    x = x + ui.button(hb, "inst-", x, y, "<", "normal")
    local label = ui.pad(INST_LABEL[cfg.instrument] or cfg.instrument, 16, "center")
    ui.write(x, y, label, th.fg, th.bg)
    hb:add("instmenu", x, y, #label, 1)
    x = x + #label
    x = x + ui.button(hb, "inst+", x, y, ">", "normal") + 1
    if rec then
        ui.button(hb, "rec", W - 13, y, "Stop " .. fmtTime(os.clock() - rec.start), "danger")
    else
        ui.button(hb, "rec", W - 13, y, "\7 Nagraj", "normal")
    end

    -- klawiatura
    local kw = math.max(2, math.min(4, math.floor((W - 4) / #WHITE)))
    local total = kw * #WHITE
    local x0 = math.floor((W - total) / 2) + 1
    local top = 4
    local kh = math.max(4, math.min(7, H - top - 3))
    local blackH = math.max(2, kh - 2)
    local bw = math.max(1, kw - 1)
    local now = os.clock()
    ui.fill(1, 3, W, H - 2, th.bg)
    -- ramka wokol klawiatury (biale klawisze nie zlewaja sie z tlem)
    local fx = math.max(1, x0 - 2)
    ui.fill(fx, top - 1, math.min(W, x0 + total + 1) - fx + 1, kh + 2, colors.gray)
    for i, p in ipairs(WHITE) do
        local kx = x0 + (i - 1) * kw
        local lit = pressed[p] and pressed[p] > now
        local c = lit and colors.lightBlue or colors.white
        ui.fill(kx, top, kw - 1, kh, c)
        ui.fill(kx + kw - 1, top, 1, kh, colors.gray)
        local lbl = KEY_OF[p]
        ui.write(kx + math.floor((kw - 1 - #lbl) / 2), top + kh - 1, lbl, colors.gray, c)
        hb:add("key", kx, top, kw, kh, p)
    end
    local blacks = { { 0, -1 } }       -- { wysokosc, indeks bialego klawisza po lewej }
    for i = 1, #WHITE - 1 do
        if WHITE[i + 1] - WHITE[i] == 2 then blacks[#blacks + 1] = { WHITE[i] + 1, i - 1 } end
    end
    blacks[#blacks + 1] = { 24, #WHITE - 1 }
    for _, b in ipairs(blacks) do
        local p, li = b[1], b[2]
        local bx = x0 + (li + 1) * kw - math.ceil(bw / 2)
        local lit = pressed[p] and pressed[p] > now
        local c = lit and colors.blue or colors.black
        local cx, cw = bx, bw
        if cx < 1 then cw, cx = cw - (1 - cx), 1 end
        if cx + cw - 1 > W then cw = W - cx + 1 end
        if cw > 0 then
            ui.fill(cx, top, cw, blackH, c)
            ui.write(cx, top + blackH - 1, ui.pad(KEY_OF[p], cw, "center"):sub(1, cw), colors.lightGray, c)
            hb:add("key", cx, top, cw, blackH, p)
        end
    end

    -- ostatnie nuty i podpowiedz
    local y2 = top + kh + 1
    if y2 <= H then
        local text = #recent > 0 and ("Nuty: " .. table.concat(recent, " ")) or "Klikaj klawisze albo graj z klawiatury"
        ui.write(2, y2, ui.trunc(text, W - 2), th.mutedText, th.bg)
    end
    if status and y2 + 1 <= H then
        ui.write(2, y2 + 1, ui.trunc(status, W - 2), statusColor or th.mutedText, th.bg)
    end
end

local function draw()
    W, H = term.getSize()
    hb:clear()
    term.setCursorBlink(false)
    ui.fill(1, 1, W, H, th.bg)
    drawTabs()
    if tab == "player" then drawPlayer() else drawPiano() end
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function changeVolume(d)
    cfg.volume = math.max(0, math.min(100, cfg.volume + d))
    saveCfg()
end

local function changeInstrument(d)
    local idx = 1
    for i, n in ipairs(INSTRUMENTS) do if n == cfg.instrument then idx = i end end
    idx = (idx - 1 + d) % #INSTRUMENTS + 1
    cfg.instrument = INSTRUMENTS[idx]
    saveCfg()
    playNote(cfg.instrument, 12)
end

-- Okienka (menu, pytania) maja wlasna petle zdarzen i "zjadaja" timery
-- odtwarzania - po ich zamknieciu wznawiamy plan od biezacej pozycji.
resync = function()
    uiTimer = nil
    if player.state == "play" then
        if player.song then
            if player.noteTimer then os.cancelTimer(player.noteTimer) end
            local pos = position()
            local evs = player.song.events
            while evs[player.idx] and evs[player.idx].t < pos - 0.1 do player.idx = player.idx + 1 end
            scheduleNotes()
        elseif player.audio then
            feedAudio()
        end
    end
    startUiTimer()
end

local function onClick(btn, x, y)
    local id, data = hb:test(x, y)
    if not id then return end
    if id ~= "key" then setStatus(nil) end
    if id == "tab" then tab = data
    elseif id == "track" then
        if sel == data and btn == 1 then
            playTrack(data)
        else
            sel = data
        end
        if btn == 2 then
            local t = library[data]
            local items = { { label = "Odtworz", id = "play" } }
            if t and t.path then
                items[#items + 1] = { label = "Edytuj", id = "edit", disabled = t.kind ~= "mel" }
                items[#items + 1] = { label = "Pokaz w Plikach", id = "show" }
            end
            local c = ui.menu(x, y, items)
            c = c and items[c].id
            resync()
            if c == "play" then playTrack(data)
            elseif c == "edit" then gui.openFile("/" .. t.path, "code")
            elseif c == "show" then gui.openFile("/" .. fs.getDir(t.path))
            end
        end
    elseif id == "play" then pause()
    elseif id == "prev" then
        if player.state ~= "stop" and position() > 3 then
            seek(0)
        else
            local i = nextIndex(-1)
            if i then sel = i; playTrack(i) end
        end
    elseif id == "next" then
        local i = nextIndex(1)
        if i then sel = i; playTrack(i) end
    elseif id == "repeat" then
        cfg.repeatMode = ({ all = "one", one = "none", none = "all" })[cfg.repeatMode]
        saveCfg()
    elseif id == "shuffle" then
        cfg.shuffle = not cfg.shuffle
        saveCfg()
    elseif id == "vol-" then changeVolume(-10)
    elseif id == "vol+" then changeVolume(10)
    elseif id == "bar" then
        local len = player.state ~= "stop" and player.length or 0
        if len > 0 then
            seek((x - layout.bar.x) / math.max(1, layout.bar.w - 1) * len)
        elseif library[sel] then
            playTrack(sel, (x - layout.bar.x) / math.max(1, layout.bar.w - 1) * (library[sel].length or 0))
        end
    elseif id == "folder" then
        gui.openFile("/" .. MUSIC)
    elseif id == "url" then
        startDownload()
        resync()
    elseif id == "key" then pianoNote(data)
    elseif id == "inst-" then changeInstrument(-1)
    elseif id == "inst+" then changeInstrument(1)
    elseif id == "instmenu" then changeInstrument(1)
    elseif id == "rec" then toggleRecording()
    end
end

local heldKey = false

local function onChar(c)
    if tab == "piano" then
        local p = PITCH_OF[c] or PITCH_OF[c:lower()]
        if p and not heldKey then pianoNote(p) end
        return
    end
    if c == " " then pause()
    elseif c == "+" or c == "=" then changeVolume(10)
    elseif c == "-" then changeVolume(-10)
    end
end

local function onKey(k, held)
    heldKey = held
    if k == keys.tab then
        tab = tab == "player" and "piano" or "player"
        return
    end
    if tab == "piano" then
        if k == keys.left then changeInstrument(-1)
        elseif k == keys.right then changeInstrument(1)
        end
        return
    end
    if k == keys.up then sel = math.max(1, sel - 1)
    elseif k == keys.down then sel = math.min(#library, sel + 1)
    elseif k == keys.enter or k == keys.numPadEnter then playTrack(sel)
    elseif k == keys.left then seek(position() - 5)
    elseif k == keys.right then seek(position() + 5)
    elseif k == keys.home then sel = 1
    elseif k == keys["end"] then sel = #library
    end
end

-- ---------------------------------------------------------------------
-- Start
-- ---------------------------------------------------------------------
math.randomseed(os.epoch("utc"))
local startPath
if args[1] and fs.exists(args[1]) and not fs.isDir(args[1]) then
    startPath = fs.combine(args[1], "")
    if fs.getDir(startPath) ~= fs.combine(MUSIC, "") then extra[#extra + 1] = startPath end
end
scanLibrary(startPath)
if startPath then
    playTrack(sel)
    if not library[sel] or library[sel].path ~= startPath then
        setStatus("Nieobslugiwany plik: " .. fs.getName(startPath), th.error)
    end
elseif #speakers == 0 then
    setStatus("Brak glosnika - podlacz Speaker do komputera", th.warn)
end

local scanTimer = os.startTimer(5)

while true do
    draw()
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    if name == "terminate" then
        stopPlayback(false)
        return
    elseif name == "timer" then
        if ev[2] == player.noteTimer then
            player.noteTimer = nil
            if player.state == "play" and player.song then
                if noteTick() == "end" then trackEnded() end
            end
        elseif ev[2] == uiTimer then
            uiTimer = nil
            local now = os.clock()
            local busy = player.state == "play" or rec ~= nil
            for p, t in pairs(pressed) do
                if t > now then busy = true else pressed[p] = nil end
            end
            -- koniec pliku dfpwm: wszystko wyslane i odegrane
            local a = player.audio
            if player.state == "play" and a and a.eof and not a.buffer and os.clock() - player.base >= a.queued then
                trackEnded()
                busy = player.state == "play"
            end
            -- stare poziomy wizualizacji nie sa potrzebne
            local cut = math.floor((position() - 30) * 10)
            for k in pairs(levels) do if k < cut then levels[k] = nil end end
            if busy then startUiTimer() end
        elseif ev[2] == scanTimer then
            scanTimer = os.startTimer(5)
            if tab == "player" then scanLibrary() end
        end
    elseif name == "speaker_audio_empty" then
        if player.state == "play" and player.audio then
            local a = player.audio
            if a.waiting[ev[2]] ~= nil or not a.buffer then feedAudio() end
        end
    elseif name == "mouse_click" then
        onClick(ev[2], ev[3], ev[4])
    elseif name == "mouse_scroll" and tab == "player" then
        listScroll = listScroll + ev[2]
    elseif name == "key" then
        onKey(ev[2], ev[3])
        follow = true
    elseif name == "char" then
        onChar(ev[2])
    elseif name == "peripheral" or name == "peripheral_detach" then
        local before = #speakers
        findSpeakers()
        if #speakers > 0 and before == 0 then
            setStatus(nil)
            -- dfpwm: nowe glosniki dostaja dzwiek od nastepnej porcji
            if player.state == "play" and player.audio then feedAudio() end
        elseif #speakers == 0 then
            setStatus("Brak glosnika - podlacz Speaker do komputera", th.warn)
        end
    elseif name == "http_success" and download and ev[2] == download.url then
        finishDownload(ev[3])
    elseif name == "http_failure" and download and ev[2] == download.url then
        download = nil
        setStatus("Nie udalo sie pobrac: " .. tostring(ev[3]), th.error)
    elseif name == "term_resize" or name == "iskra_theme" then
        -- rysowanie na poczatku petli
    end
end
