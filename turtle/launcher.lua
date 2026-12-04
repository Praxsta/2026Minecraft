-- Stable entry point: dashboard updates change only the private active pointer.
local function pointer(path)
    local ok, value = pcall(function()
        local h = assert(fs.open(path, "r"))
        local content = h.readAll(); h.close()
        local p = textutils.unserializeJSON(content)
        assert(type(p) == "table" and p.schema_version == 1 and type(p.version) == "string" and
            #p.version == 40 and p.version:match("^[0-9a-f]+$") and
            type(p.published_at) == "string" and #p.published_at <= 40)
        local directory = "/relay-releases/" .. p.version
        for _, name in ipairs({"relay.lua", "navigation.lua", "updater.lua", "sha256.lua", "launcher.lua"}) do
            assert(fs.exists(directory .. "/" .. name))
            assert(loadfile(directory .. "/" .. name))
        end
        local updater = assert(loadfile(directory .. "/updater.lua"))()
        local hash = assert(loadfile(directory .. "/sha256.lua"))()
        local manifest = textutils.unserializeJSON(updater.read(directory .. "/manifest.json", 8192))
        updater.validate(manifest, p.version)
        assert(manifest.published_at == p.published_at)
        for _, name in ipairs(updater.names) do
            updater.verify(name, updater.read(directory .. "/" .. name, 131072), manifest.files[name], hash)
        end
        updater.verify("launcher.lua", updater.read("/relay.lua", 131072), manifest.files["launcher.lua"], hash)
        return p
    end)
    return ok and value or nil
end
local selected, source
for _, suffix in ipairs({"", ".tmp", ".bak"}) do
    selected = pointer("/relay-active.json" .. suffix)
    if selected then source = "/relay-active.json" .. suffix; break end
end
if not selected then error("No bootable relay release. Restore relay.lua from your printed relay-legacy backup.", 0) end
if source ~= "/relay-active.json" then
    if fs.exists("/relay-active.json") then fs.delete("/relay-active.json") end
    fs.move(source, "/relay-active.json")
end
local old = shell.dir()
shell.setDir("/")
local ok, reason = pcall(shell.run, "/relay-releases/" .. selected.version .. "/relay.lua", ...)
shell.setDir(old)
if not ok then error(reason, 0) end
if reason == false then error("Managed relay stopped with an error", 0) end
