--[[
  Iskra OS - katalog aplikacji z repozytorium

  Lista aplikacji, ktore mozna zainstalowac z repozytorium systemu
  (Ustawienia > Aplikacje, instalator). system = true: aplikacja
  systemowa - nie mozna jej odinstalowac (tylko zainstalowac ponownie,
  gdyby jej brakowalo). Aplikacje spoza katalogu to aplikacje zewnetrzne.
  Nowa aplikacja w iskra/apps powinna miec tu swoj wpis.
]]
return {
    { id = "settings", name = "Ustawienia", desc = "Wygląd, ekran, konta i system", system = true },
    { id = "about", name = "O systemie", desc = "Wersja systemu i informacje o komputerze", system = true },
    { id = "taskmgr", name = "Menedżer zadań", desc = "Procesy, obciążenie i pamięć", system = true },
    { id = "files", name = "Pliki", desc = "Menedżer plików z koszem", system = true },
    { id = "terminal", name = "Terminal", desc = "Wiersz poleceń CraftOS", system = true },
    { id = "code", name = "Code", desc = "Edytor kodu z podświetlaniem składni" },
    { id = "editor", name = "Edytor", desc = "Prosty edytor tekstu" },
    { id = "paint", name = "Paint", desc = "Rysowanie obrazków .nfp" },
    { id = "lua", name = "Lua", desc = "Interaktywna konsola Lua" },
    { id = "scena3d", name = "Scena 3D", desc = "Grafika 3D w czasie rzeczywistym (tryb graficzny)" },
    { id = "worm", name = "Worm", desc = "Gra w węża" },
}
