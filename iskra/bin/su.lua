-- Iskra OS - su: powloka innego uzytkownika (domyslnie roota)
--   su [uzytkownik]    "exit" wraca do poprzedniej powloki
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local kernel, users = iskra.kernel, iskra.users
local target = ... or "root"
if not users.exists(target) then
    printError("Nie ma konta " .. target)
    return
end

local password
if kernel.whoami() ~= "root" and not (target == "root" and kernel.sudoValid()) then
    term.setTextColor(colors.yellow)
    write("Haslo (" .. target .. "): ")
    term.setTextColor(colors.white)
    password = read("*")
end

local home = users.home(target)
local ok, err = kernel.runAs(target, password, function()
    term.setTextColor(colors.yellow)
    print("Powloka uzytkownika " .. target .. " - \"exit\" konczy")
    term.setTextColor(colors.white)
    local parent = setmetatable({ dir = function() return fs.combine(home, "") end }, { __index = shell })
    local withJobs = dofile(fs.combine(iskra.root, "lib/jobs.lua"))
    os.run({ shell = parent, multishell = multishell, read = withJobs(read) }, "/rom/programs/shell.lua")
end)
if ok == nil then printError(err) end
