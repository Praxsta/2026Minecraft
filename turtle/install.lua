-- The publisher prefixes the bundled SHA256, updater, and stable launcher sources.
local function install()
    print("Fetching the official release manifest (no movement or calibration).")
    local manifest = release_updater.manifest()
    release_updater.verify("launcher.lua", launcher_source, manifest.files["launcher.lua"], release_sha256)
    print("Downloading and verifying all release files.")
    release_updater.stage(manifest, release_sha256)
    local root = "/relay.lua"
    local previous = fs.exists(root) and release_updater.read(root, 131072) or nil
    if previous ~= launcher_source then
        local h = assert(fs.open("/relay-launcher.new", "w"), "Cannot stage stable launcher")
        h.write(launcher_source); h.close()
        release_updater.verify("launcher.lua", release_updater.read("/relay-launcher.new", 131072),
            manifest.files["launcher.lua"], release_sha256)
        if previous then
            local n, backup = 1, "/relay-legacy-1.lua"
            while fs.exists(backup) do n = n + 1; backup = "/relay-legacy-" .. n .. ".lua" end
            local b = assert(fs.open(backup, "w"), "Cannot back up existing relay")
            b.write(previous); b.close()
            assert(release_updater.read(backup, 131072) == previous, "Legacy backup verification failed")
            print("Existing relay saved: " .. backup)
            print("If power fails during first launcher replacement, recover with:")
            print("copy " .. backup .. " /relay.lua")
        end
        -- Establish a recoverable pointer before replacing the initial entry point.
        release_updater.activate(manifest)
        if previous then fs.delete(root) end
        fs.move("/relay-launcher.new", root)
    else
        release_updater.activate(manifest)
    end
    if not fs.exists("/startup.lua") and not fs.exists("/startup") then
        local h = assert(fs.open("/startup.lua", "w"), "Cannot create startup.lua")
        h.write("shell.run('relay.lua')\n"); h.close()
        print("Created startup.lua to run relay.lua.")
    else
        print("Preserved existing startup unchanged; it must run relay.lua to start the relay.")
    end
    print("Installed verified release " .. manifest.version .. ".")
    print("Credentials, jobs, navigation and other files preserved. Restarting now.")
    os.reboot()
end
local ok = pcall(install)
if not ok then
    error("Install stopped safely. Check disk/HTTP access and retry. If relay.lua is missing, use the printed backup recovery command.", 0)
end
