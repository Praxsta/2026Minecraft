local M = {}
M.BASE = "https://praxsta.github.io/2026Minecraft"
M.manifest_protocol = 2
M.names = {"relay.lua", "navigation.lua", "survey.lua", "updater.lua", "sha256.lua", "launcher.lua"}
local allowed = {}
for _, name in ipairs(M.names) do allowed[name] = true end
local function fail(message) error(message, 0) end
function M.version(value)
    return type(value) == "string" and #value == 40 and value:match("^[0-9a-f]+$") ~= nil
end
local function timestamp(value)
    if type(value) ~= "string" then return false end
    return value:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$") ~= nil or
        value:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d+Z$") ~= nil
end
function M.validate(m, version)
    if type(m) ~= "table" or m.schema_version ~= 1 or not M.version(m.version) or
        (version and m.version ~= version) or not timestamp(m.published_at) or
        m.minimum_launcher ~= 1 or type(m.files) ~= "table" then fail("Invalid release manifest") end
    local count, total = 0, 0
    for name, metadata in pairs(m.files) do
        if not allowed[name] or type(metadata) ~= "table" or
            type(metadata.bytes) ~= "number" or metadata.bytes % 1 ~= 0 or
            metadata.bytes < 1 or metadata.bytes > 131072 or
            type(metadata.sha256) ~= "string" or #metadata.sha256 ~= 64 or
            not metadata.sha256:match("^[0-9a-f]+$") then fail("Invalid release file metadata") end
        count, total = count + 1, total + metadata.bytes
    end
    for _, name in ipairs({"relay.lua", "navigation.lua", "updater.lua", "sha256.lua", "launcher.lua"}) do
        if not m.files[name] then fail("Missing required release file") end
    end
    if (count ~= 5 and count ~= 6) or total > 524288 or
        (m.files["survey.lua"] and m.survey_protocol ~= 1) then fail("Invalid release size or file list") end
    -- Stable launchers use this exact verified list after validating the manifest.
    M.names = {"relay.lua", "navigation.lua", "updater.lua", "sha256.lua", "launcher.lua"}
    if m.files["survey.lua"] then M.names[#M.names + 1] = "survey.lua" end
    return m
end
local function read_handle(handle, limit)
    local chunks, length = {}, 0
    while true do
        local chunk = handle.read(math.min(4096, limit + 1 - length))
        if chunk == nil or chunk == "" then break end
        if type(chunk) ~= "string" then fail("Invalid download bytes") end
        length = length + #chunk
        if length > limit then fail("Download exceeds allowed size") end
        chunks[#chunks+1] = chunk
    end
    return table.concat(chunks)
end
function M.read(path, limit)
    local h = fs.open(path, "rb")
    if not h then fail("Cannot read release file") end
    local ok, data = pcall(read_handle, h, limit)
    h.close()
    if not ok then error(data, 0) end
    return data
end
local function fetch(url, limit)
    local h, _, failure = http.get({url = url, redirect = false, binary = true, timeout = 20})
    if not h then
        if failure then failure.close() end
        fail("Release download failed")
    end
    local ok, data = pcall(function()
        if h.getResponseCode() ~= 200 then fail("Release HTTP status rejected") end
        return read_handle(h, limit)
    end)
    h.close()
    if not ok then error(data, 0) end
    return data
end
function M.manifest(version)
    if version ~= nil and not M.version(version) then fail("Invalid release version") end
    local path = version and ("/releases/" .. version .. "/manifest.json") or "/release.json"
    local content = fetch(M.BASE .. path, 8192)
    local ok, value = pcall(textutils.unserializeJSON, content)
    if not ok then fail("Invalid release JSON") end
    return M.validate(value, version)
end
function M.verify(name, data, metadata, hash)
    if #data ~= metadata.bytes then fail("Release byte count mismatch: " .. name) end
    if hash.digest(data) ~= metadata.sha256 then fail("Release hash mismatch: " .. name) end
    if not load(data, "@" .. name, "t", {}) then fail("Release Lua syntax rejected: " .. name) end
end
function M.save(path, value)
    local h = fs.open(path .. ".tmp", "w")
    if not h then fail("Cannot write update checkpoint") end
    h.write(textutils.serializeJSON(value))
    h.close()
    if fs.exists(path .. ".bak") then fs.delete(path .. ".bak") end
    if fs.exists(path) then fs.move(path, path .. ".bak") end
    fs.move(path .. ".tmp", path)
    -- Retain the previous pointer as a boot fallback.
end
function M.prune(hash, incoming)
    if not fs.exists("/relay-releases") then return end
    local keep = {}
    if incoming then keep[incoming] = true end
    for _, path in ipairs({"/relay-active.json", "/relay-active.json.bak"}) do
        if fs.exists(path) then
            local ok, pointer = pcall(textutils.unserializeJSON, M.read(path, 8192))
            if not ok or type(pointer) ~= "table" or pointer.schema_version ~= 1 or not M.version(pointer.version) then
                fail("Invalid active/rollback pointer; refusing release cleanup")
            end
            keep[pointer.version] = true
        end
    end
    for _, version in ipairs(fs.list("/relay-releases")) do
        local directory = "/relay-releases/" .. version
        if M.version(version) and not keep[version] and fs.isDir(directory) then
            local ok = pcall(function()
                local manifest = textutils.unserializeJSON(M.read(directory .. "/manifest.json", 8192))
                if type(manifest) ~= "table" or manifest.schema_version ~= 1 or manifest.version ~= version or
                    type(manifest.files) ~= "table" then fail("Unverified old release") end
                local count = 0
                for name, metadata in pairs(manifest.files) do
                    if not allowed[name] or type(metadata) ~= "table" or type(metadata.bytes) ~= "number" or
                        metadata.bytes % 1 ~= 0 or metadata.bytes < 1 or metadata.bytes > 131072 or
                        type(metadata.sha256) ~= "string" or not metadata.sha256:match("^[0-9a-f]+$") or
                        #metadata.sha256 ~= 64 then fail("Unverified old release file") end
                    M.verify(name, M.read(directory .. "/" .. name, 131072), metadata, hash)
                    sleep(0)
                    count = count + 1
                end
                if count < 3 or count > 6 then fail("Unrecognized old release") end
                for _, name in ipairs(fs.list(directory)) do
                    if name ~= "manifest.json" and not manifest.files[name] then fail("Unmanaged files in old release") end
                end
            end)
            if ok then fs.delete(directory)
            else print("Release cleanup retained unverified directory: " .. version) end
        end
    end
end
function M.stage(m, hash)
    M.validate(m)
    fs.makeDir("/relay-releases")
    M.prune(hash, m.version)
    local directory = "/relay-releases/" .. m.version
    -- A release already on disk is immutable. Reverify instead of replacing running files.
    if fs.exists(directory) then
        for _, name in ipairs(M.names) do
            M.verify(name, M.read(directory .. "/" .. name, 131072), m.files[name], hash)
        end
        return directory
    end
    local staging = directory .. ".staging"
    if fs.exists(staging) then fs.delete(staging) end
    fs.makeDir(staging)
    for _, name in ipairs(M.names) do
        local data = fetch(M.BASE .. "/releases/" .. m.version .. "/" .. name, m.files[name].bytes)
        M.verify(name, data, m.files[name], hash)
        local h = fs.open(staging .. "/" .. name, "wb")
        if not h then fail("Cannot write staged release") end
        h.write(data)
        h.close()
        M.verify(name, M.read(staging .. "/" .. name, 131072), m.files[name], hash)
    end
    local h = fs.open(staging .. "/manifest.json", "w")
    if not h then fail("Cannot save release manifest") end
    h.write(textutils.serializeJSON(m)); h.close()
    fs.move(staging, directory)
    return directory
end
function M.activate(m)
    M.validate(m)
    M.save("/relay-active.json", {schema_version = 1, version = m.version, published_at = m.published_at})
end
function M.identity(directory, hash)
    local version = directory:match("^/?relay%-releases/([0-9a-f]+)$")
    if not M.version(version) then return nil end
    local ok, m = pcall(function()
        local value = textutils.unserializeJSON(M.read(directory .. "/manifest.json", 8192))
        M.validate(value, version)
        local pointer = textutils.unserializeJSON(M.read("/relay-active.json", 1024))
        if type(pointer) ~= "table" or pointer.schema_version ~= 1 or pointer.version ~= version or
            pointer.published_at ~= value.published_at then fail("Active release mismatch") end
        for _, name in ipairs(M.names) do
            M.verify(name, M.read(directory .. "/" .. name, 131072), value.files[name], hash)
        end
        if hash.digest(M.read("/relay.lua", 131072)) ~= value.files["launcher.lua"].sha256 then
            fail("Unmanaged launcher")
        end
        return value
    end)
    return ok and m or nil
end
function M.new(deps)
    local journal = deps.read("relay-update.json")
    local phases = {prepared = true, committed = true, resumed = true, failed = true, confirmed = true}
    local function uuid(s)
        if type(s) ~= "string" then return false end
        local a,b,c,d,e = s:match("^(%x+)%-(%x+)%-(%x+)%-(%x+)%-(%x+)$")
        return a and #a == 8 and #b == 4 and #c == 4 and #d == 4 and #e == 12
    end
    local function origin(s)
        return type(s) == "string" and #s >= 1 and #s <= 128 and s:match("^[%w_%-]+$")
    end
    if journal and (not uuid(journal.id) or not M.version(journal.version) or
        not origin(journal.origin_boot_id) or not phases[journal.phase] or
        type(journal.history) ~= "table" or type(journal.detail) ~= "string" or #journal.detail > 256) then
        fail("Invalid relay-update.json; inspect update checkpoint")
    end
    if journal then
        if #journal.history > 32 then fail("Invalid update history") end
        for _, id in ipairs(journal.history) do if not uuid(id) then fail("Invalid update history") end end
    end
    local function save() deps.save("relay-update.json", journal) end
    local dirty = false
    local function failed(message)
        journal.phase, journal.detail = "failed", message
        dirty = not pcall(save)
    end
    -- Activation may have completed immediately before a power loss, even without the commit checkpoint.
    if journal and deps.identity and journal.version == deps.identity.version and
        journal.origin_boot_id ~= deps.boot_id and
        (journal.phase == "prepared" or journal.phase == "committed" or journal.phase == "resumed") then
        journal.phase, journal.detail = "resumed", "Verified target runtime started"
        save()
    elseif journal and journal.phase == "committed" then
        failed("Activated runtime did not start; inspect active release")
    end
    local client = {}
    function client.ack()
        if dirty then dirty = not pcall(save) end
        if not journal or journal.phase == "confirmed" then return nil end
        return {id = journal.id, origin_boot_id = journal.origin_boot_id,
            state = journal.phase == "failed" and "failed" or
                (journal.phase == "resumed" and "resumed" or "prepared"), detail = journal.detail}
    end
    function client.pending()
        return journal and (journal.phase == "prepared" or journal.phase == "committed")
    end
    function client.recovery()
        if not journal or journal.phase ~= "resumed" or not deps.identity or
            journal.version ~= deps.identity.version or journal.origin_boot_id == deps.boot_id then return end
        local checkpoint = journal.maintenance
        if checkpoint then
            -- A clean-update exception is consumed once, never reused by a later ordinary reboot.
            journal.maintenance = nil
            save()
        end
        return checkpoint
    end
    local function confirm()
        if journal.phase == "confirmed" and not dirty then return end
        journal.phase, dirty = "confirmed", true
        save()
        dirty = false
    end
    function client.apply(remote, status, now, busy, maintenance)
        if status == "superseded" and journal and
            (journal.phase == "failed" or journal.phase == "resumed" or journal.phase == "confirmed") then
            confirm()
        end
        if remote == nil or remote == textutils.json_null then return false end
        if type(remote) ~= "table" or not uuid(remote.id) or not M.version(remote.version) or
            not origin(remote.origin_boot_id) or
            not ({queued = true, accepted = true, completed = true, failed = true, expired = true})[remote.state] or
            type(remote.expires_at_ms) ~= "number" or remote.expires_at_ms ~= remote.expires_at_ms then
            fail("Invalid update request; refusing it")
        end
        if journal and remote.id == journal.id then
            if journal.version ~= remote.version or journal.origin_boot_id ~= remote.origin_boot_id then
                fail("Update identity changed; refusing it")
            end
            if remote.state == "completed" or remote.state == "failed" or remote.state == "expired" then
                if remote.state == "completed" and journal.phase == "resumed" then M.prune(deps.hash) end
                confirm(); return false
            end
            if journal.phase ~= "prepared" then return false end
        else
            if journal then
                for _, id in ipairs(journal.history) do if remote.id == id then return false end end
                if journal.phase ~= "confirmed" then fail("Relay replaced an unacknowledged update; refusing it") end
            end
            if remote.state ~= "queued" then return false end
            local history = journal and journal.history or {}
            if journal then history[#history+1] = journal.id end
            if #history > 32 then table.remove(history, 1) end
            journal = {id = remote.id, version = remote.version, origin_boot_id = remote.origin_boot_id,
                phase = "prepared", detail = "Prepared; awaiting acceptance", history = history}
            if not pcall(save) then
                failed("Update refused: cannot save preparation checkpoint")
                return true
            end
            if remote.origin_boot_id ~= deps.boot_id or remote.expires_at_ms <= now then
                failed("Queued update expired or belongs to an earlier startup"); return true
            end
        end
        if deps.once then failed("Update refused in --once mode"); return true end
        if not deps.identity then failed("Verified managed installation required"); return true end
        if busy then failed("Update refused: turtle is not idle"); return true end
        if remote.state ~= "accepted" then return true end
        journal.maintenance = maintenance
        if not pcall(save) then failed("Update refused: cannot save maintenance checkpoint"); return true end
        local step = "manifest download/validation"
        local ok = pcall(function()
            local manifest = M.manifest(journal.version)
            if maintenance and maintenance.building and manifest.building_protocol ~= 1 then
                fail("Target release cannot retain building journal")
            end
            if maintenance and maintenance.inspections and manifest.support_protocol ~= 1 then
                fail("Target release cannot retain support inspection journal")
            end
            if maintenance and maintenance.factory and manifest.factory_protocol ~= 1 then
                fail("Target release cannot retain factory journal")
            end
            if maintenance and maintenance.direct and manifest.direct_protocol ~= 1 then
                fail("Target release cannot retain direct transfer journal")
            end
            if maintenance and maintenance.central and manifest.central_protocol ~= 1 then
                fail("Target release cannot retain central storage journal")
            end
            if maintenance and maintenance.storage and manifest.storage_protocol ~= 1 then
                fail("Target release cannot retain storage machine or export journal")
            end
            if maintenance and maintenance.bay and manifest.bay_protocol ~= 1 then
                fail("Target release cannot retain warehouse installation journal")
            end
            if maintenance and maintenance.fitting and manifest.fitting_protocol ~= 1 then
                fail("Target release cannot retain fitted turtle journal")
            end
            if maintenance and maintenance.equipment and manifest.equipment_protocol ~= 1 then
                fail("Target release cannot retain equipment journal")
            end
            if maintenance and maintenance.crop and manifest.crop_protocol ~= 1 then
                fail("Target release cannot retain mature crop collection journal")
            end
            if maintenance and maintenance.rice and manifest.rice_protocol ~= 1 then
                fail("Target release cannot retain rice production journal")
            end
            if maintenance and maintenance.slime and manifest.slime_protocol ~= 1 then
                fail("Target release cannot retain slime conversion journal")
            end
            if maintenance and maintenance.portal and manifest.portal_protocol ~= 1 then
                fail("Target release cannot retain portal probe journal")
            end
            if maintenance and maintenance.casting and manifest.casting_protocol ~= 1 then
                fail("Target release cannot retain obsidian casting journal")
            end
            if maintenance and maintenance.ignition and manifest.ignition_protocol ~= 1 then
                fail("Target release cannot retain portal ignition journal")
            end
            if maintenance and maintenance.nether and manifest.mining_nether_protocol ~= 1 then
                fail("Target release cannot retain Nether mining journal")
            end
            if maintenance and maintenance.agriculture and manifest.agriculture_protocol ~= 1 then
                fail("Target release cannot retain agriculture journal")
            end
            if maintenance and maintenance.field and manifest.field_protocol ~= 1 then
                fail("Target release cannot retain field journal")
            end
            if maintenance and maintenance.peat and manifest.peat_protocol ~= 1 then
                fail("Target release cannot retain peat journal")
            end
            if maintenance and maintenance.bed and manifest.bed_protocol ~= 1 then
                fail("Target release cannot retain farm bed journal")
            end
            if maintenance and maintenance.empty_depot and manifest.empty_depot_protocol ~= 1 then
                fail("Target release cannot retain empty exchange journal")
            end
            if maintenance and maintenance.depot_topup and manifest.depot_topup_protocol ~= 1 then
                fail("Target release cannot retain depot top-up journal")
            end
            if maintenance and maintenance.depot_merge and manifest.depot_merge_protocol ~= 1 then
                fail("Target release cannot retain depot merge journal")
            end
            if maintenance and maintenance.warehouse and manifest.warehouse_protocol ~= 1 then
                fail("Target release cannot retain warehouse material journal")
            end
            if maintenance and maintenance.workbench_freight and manifest.workbench_freight_protocol ~= 1 then
                fail("Target release cannot retain workbench freight journal")
            end
            if maintenance and maintenance.demolition and manifest.demolition_protocol ~= 1 then
                fail("Target release cannot retain demolition journal")
            end
            if maintenance and maintenance.module == "survey" and
                (manifest.survey_protocol ~= 1 or not manifest.files["survey.lua"]) then
                fail("Target release cannot retain survey journal schema 1")
            end
            -- Stable launchers are never replaced remotely, including by future releases.
            step = "stable launcher compatibility"
            M.verify("launcher.lua", M.read("/relay.lua", 131072), manifest.files["launcher.lua"], deps.hash)
            step = "release download/hash/compile/disk verification"
            M.stage(manifest, deps.hash)
            step = "active pointer checkpoint"
            M.activate(manifest)
        end)
        if not ok then
            failed("Update failed during " .. step .. "; inspect installation before retry")
            return true
        end
        journal.phase, journal.detail = "committed", "Verified release activated; restarting"
        local committed = pcall(save)
        if not committed then
            -- The pointer is already durable: never overwrite it or attempt an install loop.
            failed("Release activated but commit checkpoint failed; restart manually to reconcile")
            return true
        end
        deps.reboot()
        fail("os.reboot returned unexpectedly; refusing repeated attempts")
    end
    return client
end
return M
