local once = ... == "--once"
local program = shell and shell.getRunningProgram and shell.getRunningProgram() or "relay.lua"
local directory = fs.getDir and fs.getDir(program) or ""
if directory ~= "" and directory:sub(1, 1) ~= "/" then directory = "/" .. directory end
if shell and shell.setDir then shell.setDir("/") end
local function sibling(name) return directory == "" and name or directory .. "/" .. name end

local function read_json(filename)
    local handle, reason = fs.open(filename, "r")
    if not handle then error("Cannot open " .. filename .. ": " .. tostring(reason), 0) end
    local content = handle.readAll()
    handle.close()
    local value = textutils.unserializeJSON(content)
    if type(value) ~= "table" then error("Invalid JSON in " .. filename, 0) end
    return value
end

local function write_json(filename, value)
    local handle, reason = fs.open(filename .. ".tmp", "w")
    if not handle then error("Cannot save relay state: " .. tostring(reason), 0) end
    handle.write(textutils.serializeJSON(value))
    handle.close()
    if fs.exists(filename .. ".bak") then fs.delete(filename .. ".bak") end
    if fs.exists(filename) then fs.move(filename, filename .. ".bak") end
    fs.move(filename .. ".tmp", filename)
    if fs.exists(filename .. ".bak") then fs.delete(filename .. ".bak") end
end

local function restore_json(filename)
    if fs.exists(filename) then return read_json(filename) end
    for _, suffix in ipairs({".tmp", ".bak"}) do
        if fs.exists(filename .. suffix) then
            local value = read_json(filename .. suffix)
            fs.move(filename .. suffix, filename)
            return value
        end
    end
end

local function valid_job(job)
    return type(job) == "table" and type(job.id) == "string" and
        job.id:match("^[%x%-]+$") and #job.id == 36 and job.kind == "wait_report" and
        type(job.duration_seconds) == "number" and job.duration_seconds % 1 == 0 and
        job.duration_seconds >= 1 and job.duration_seconds <= 300 and
        type(job.elapsed_seconds) == "number" and job.elapsed_seconds % 1 == 0 and
        job.elapsed_seconds >= 0 and job.elapsed_seconds <= job.duration_seconds
end

local config = read_json("relay-config.json")
if type(config.endpoint) ~= "string" or
    not config.endpoint:match("^https://[%w%-%.]+%.azurewebsites%.net$") or
    type(config.token) ~= "string" or #config.token < 32 or #config.token > 512 or
    type(config.device_id) ~= "string" or #config.device_id > 64 or
    not config.device_id:match("^[%w_%-]+$") then
    error("Invalid relay-config.json: expected Azure HTTPS origin, device token and device_id", 0)
end
if not http then error("HTTP is disabled; ask the server owner to enable the approved relay host", 0) end

local saved = restore_json("relay-ack.json")
if saved and (type(saved.id) ~= "string" or #saved.id > 128 or saved.reply ~= "pong") then
    error("Invalid relay-ack.json; inspect the saved acknowledgement", 0)
end
local job = restore_json("relay-job.json")
if job and (not valid_job(job) or
    (job.state ~= "running" and job.state ~= "completed" and job.state ~= "cancelled")) then
    error("Invalid relay-job.json; inspect saved progress", 0)
end
local verified_job = false
local function valid_name(value)
    return type(value) == "string" and #value >= 1 and #value <= 32 and
        not value:find("[^ -~]") and not value:match("^%s") and not value:match("%s$")
end
local rename_ack = restore_json("relay-name.json")
if rename_ack and (type(rename_ack.id) ~= "string" or #rename_ack.id ~= 36 or not valid_name(rename_ack.label)) then
    error("Invalid relay-name.json; inspect saved name acknowledgement", 0)
end
local function valid_request_id(value)
    if type(value) ~= "string" then return false end
    local a, b, c, d, e = value:match("^(%x+)%-(%x+)%-(%x+)%-(%x+)%-(%x+)$")
    return a and #a == 8 and #b == 4 and #c == 4 and #d == 4 and #e == 12
end
local boot_id = string.format("%.0f", os.epoch("utc")) .. "-" .. os.getComputerID() .. "-" .. math.random(1, 2147483647)
local reboot_state = restore_json("relay-reboot.json")
if reboot_state and (not valid_request_id(reboot_state.id) or
    type(reboot_state.origin_boot_id) ~= "string" or #reboot_state.origin_boot_id > 128 or
    not reboot_state.origin_boot_id:match("^[%w_%-]+$") or
    not ({prepared = true, committed = true, confirmed = true})[reboot_state.phase]) then
    error("Invalid relay-reboot.json; inspect saved reboot state", 0)
end
local delay = 1
local navigation
local mining_wire_parameters
local execution
local update
local runtime_identity
local runtime_hash
if fs.exists(sibling("updater.lua")) and fs.exists(sibling("sha256.lua")) then
    local updater = assert(loadfile(sibling("updater.lua")))()
    local hash = assert(loadfile(sibling("sha256.lua")))()
    runtime_hash = hash
    runtime_identity = updater.identity(directory, hash)
    update = updater.new({read = restore_json, save = write_json, identity = runtime_identity,
        boot_id = boot_id, once = once, hash = hash, reboot = function() os.reboot() end})
end
if turtle then
    -- Local, explicitly installed code only; old deployments retain the harmless relay.
    if fs.exists(sibling("navigation.lua")) then
        local chunk, reason = loadfile(sibling("navigation.lua"))
        if not chunk then error("Cannot load navigation.lua: " .. tostring(reason), 0) end
        local factory = chunk()
        if not once and parallel and parallel.waitForAny and factory.execution then
            execution = factory.execution({now = function() return os.epoch("utc") end, sleep = sleep})
        end
        navigation = factory.new({read = function(filename)
                local value = restore_json(filename)
                mining_wire_parameters = value and value.managed and value.managed.parameters
                return value
            end, save = function(filename, value)
                write_json(filename, value)
                mining_wire_parameters = value.managed and value.managed.parameters
            end,
            turtle = turtle, peripheral = peripheral, null = textutils.json_null, execution = execution, sleep = sleep,
            survey_factory = execution and runtime_hash and fs.exists(sibling("survey.lua")) and
                assert(loadfile(sibling("survey.lua")))() or nil,
            hash = runtime_hash, encode = textutils.serializeJSON, now = function() return os.epoch("utc") end,
            update_recovery = update and update.recovery and update.recovery()})
    else
        print("WARNING: navigation.lua not installed; navigation capability disabled")
    end
end
print("Relay: " .. config.device_id .. " (ping + wait/report jobs)")
print("Name: " .. (os.getComputerLabel() or ("Computer " .. os.getComputerID())))
print(navigation and "Movement only by explicit bounded automation. Ctrl+T to stop." or
    "No movement or arbitrary code execution. Ctrl+T to stop.")

local function mining_wire()
    local progress = navigation and navigation.mining_progress and navigation.mining_progress()
    if not progress then return end
    if navigation.mining_terminal_acknowledged and navigation.mining_terminal_acknowledged() and
        ({completed = true, partial = true, cancelled = true, failed = true})[progress.state] then return end
    local parameters = mining_wire_parameters
    if progress.scan_candidates or progress.discarded or (parameters and parameters.overall_area) then
        local inventory = {}
        for _, item in ipairs(progress.inventory) do inventory[#inventory + 1] = {item.slot, item.item, item.count} end
        progress.inventory = inventory
    end
    if progress.scan_candidates and #progress.scan_candidates > 0 then
        local indexes, candidates = {}, {}
        for index, target in ipairs(assert(parameters).targets) do indexes[target.item] = index end
        local origin = assert(progress.scan_origin)
        for _, candidate in ipairs(progress.scan_candidates) do
            candidates[#candidates + 1] = {assert(indexes[candidate.item]),
                candidate.x - origin.x, candidate.y - origin.y, candidate.z - origin.z}
        end
        progress.scan_candidates = candidates
    end
    if progress.discarded then
        local discarded, indexes = {}, {}
        for index, item in ipairs(assert(parameters).discard_items) do indexes[item] = index end
        for item in pairs(progress.discarded) do assert(indexes[item], "Unknown canonical discard item") end
        for index, item in ipairs(assert(parameters).discard_items) do
            local count = progress.discarded[item]
            if count and count > 0 then discarded[#discarded + 1] = {index, count} end
        end
        progress.discarded = discarded
    end
    return progress
end

local function survey_wire()
    local progress = navigation and navigation.survey_progress and navigation.survey_progress()
    if not progress then return end
    if (progress.state == "completed" or progress.state == "cancelled") and
        navigation.survey_terminal_acknowledged and navigation.survey_terminal_acknowledged() then return end
    return progress
end

local rs_query
local function stock_snapshot(side)
    local chest = peripheral.wrap(side)
    if not chest or not chest.list or not chest.size or not peripheral.hasType(side, "inventory") then return end
    local size, used, items, kinds, tag = chest.size(), 0, {}, 0, nil
    if size > 4096 then return end
    local stacks, tagged = chest.list(), false
    for _, item in pairs(stacks) do
        used = used + 1
        if item.nbt then tagged = true end
        local child = item.name == "computercraft:turtle_normal" and item.nbt and side ~= "back"
        if child then
            if tag or item.count ~= 1 then return end
            tag = item.nbt
        end
        if not item.nbt or child then
            if not items[item.name] then kinds = kinds + 1 end
            if kinds > 64 then return end
            items[item.name] = (items[item.name] or 0) + item.count
        end
    end
    local accessible
    if side == "bottom" and size == 27 and not tagged and (used > 16 or used > kinds) then
        accessible = {}
        local seen = 0
        for slot = 1, size do
            local stack = stacks[slot]
            if stack then
                seen = seen + 1
                -- A crowded home can guarantee just the first reachable stack of each kind.
                if not accessible[stack.name] then accessible[stack.name] = stack.count end
                if seen == 16 then break end
            end
        end
    end
    return {side = side, size = size, free = size - used, items = items, turtle_tag = tag, accessible = accessible}
end
local function snapshot()
    local x, y, z = gps.locate(2, false)
    if navigation then navigation.observe_gps(x, y, z) end
    local report = {
        schema_version = 1, computer_id = os.getComputerID(),
        label = os.getComputerLabel() or ("Computer " .. os.getComputerID()),
        role = turtle and "turtle" or "computer", timestamp_ms = os.epoch("utc"),
        gps_status = x and "available" or "unavailable",
        activity = job and ("Wait/report: " .. job.state) or "HTTPS relay idle",
        job_protocol = 1, rename_protocol = 1, reboot_protocol = 1, boot_id = boot_id,
        exchange_protocol = 2
    }
    if execution then report.execution_protocol = 1 end
    if x then report.position = {x = x, y = y, z = z} end
    if runtime_identity then
        report.update_protocol = 1
        report.runtime_version = runtime_identity.version
        report.runtime_published_at = runtime_identity.published_at
    end
    if navigation then
        report.navigation_protocol = 1
        report.location = navigation.report()
        report.preflight_protocol = 1
        report.preflight = navigation.preflight()
        if execution and runtime_identity and navigation.update_ready and navigation.update_checkpoint then
            report.maintenance_protocol = 1
        end
        if navigation.mining_progress then
            report.mining_protocol = 1
            report.mining_search_protocol = 1
            report.mining_survey_protocol = 1
            if execution then
                report.mining_region_protocol = 1
                if report.location and report.location.dimension == "minecraft:the_nether" then
                    report.mining_nether_protocol = 1
                end
                report.mining_geo_protocol = 1
                report.mining_discard_protocol = 2
            end
            if execution and navigation.survey_progress then report.survey_protocol = 1 end
            if execution and navigation.survey_progress and not navigation.mining_unfinished() then
                report.smart_pathing_protocol = 1
                report.approach_protocol = 1
                report.demolition_protocol = 1
                report.harvest_protocol = 1
                report.crop_protocol = 1
                report.building_protocol = 1
                report.support_protocol = 1
                report.factory_protocol = 1
                report.equipment_protocol = 1
                report.rice_protocol = 1
                report.slime_protocol = 1
                report.portal_protocol = 1
                report.casting_protocol = 1
                report.ignition_protocol = 1
                report.agriculture_protocol = 1
                report.field_protocol = 1
                report.peat_protocol = 1
                report.bed_protocol = 1
                report.empty_depot_protocol = 1
                report.depot_topup_protocol = 1
                report.depot_merge_protocol = 1
                report.warehouse_protocol = 1
                report.workbench_freight_protocol = 1
                if navigation.central_snapshot then
                    report.central_protocol, report.storage_protocol, report.bay_protocol, report.fitting_protocol = 1, 1, 1, 1
                end
                report.delivery_protocol = 1
                report.building_cargo_protocol = 1
                report.depot_slice_protocol = 1
                report.pickup_protocol = 1
                report.furnace_protocol = 1
                report.restock_protocol = 1
                local tools = report.preflight.equipment
                if type(turtle.craft) == "function" and tools and
                    (tools.left == "minecraft:crafting_table" or tools.right == "minecraft:crafting_table") then
                    report.crafting_protocol = 1
                    report.shaped_crafting_protocol = 1
                    report.mixed_crafting_protocol = 1
                    report.resource_protocol = 1
                    report.direct_protocol = 1
                end
            end
        end
    end
    if turtle then
        report.fuel = turtle.getFuelLevel()
        report.occupied_slots = 0
        for slot = 1, 16 do
            if turtle.getItemCount(slot) > 0 then report.occupied_slots = report.occupied_slots + 1 end
        end
    end
    local request = {
        url = config.endpoint .. "/api/exchange", redirect = false, timeout = 15,
        headers = {["Authorization"] = "Bearer " .. config.token, ["Content-Type"] = "application/json"}
    }
    local payload = {device_id = config.device_id, report = report, ack = saved,
            automation = navigation and navigation.progress() or nil,
            mining = mining_wire(),
            survey = survey_wire(),
            update = update and update.ack() or nil,
            rename_ack = rename_ack and rename_ack.label == report.label and rename_ack or nil,
            reboot_ack = reboot_state and reboot_state.phase ~= "confirmed" and {
                id = reboot_state.id, origin_boot_id = reboot_state.origin_boot_id,
                stage = reboot_state.origin_boot_id == boot_id and "prepared" or "resumed"} or nil,
            job = job and {id = job.id, state = job.state, elapsed_seconds = job.elapsed_seconds} or nil}
    if report.building_protocol and report.location and report.location.confidence ~= "uncertain" and
        peripheral and peripheral.wrap and peripheral.hasType and not navigation.survey_unfinished() then
        if report.crafting_protocol then
            local read, home = pcall(stock_snapshot, "bottom")
            if not read then print("Home inventory unavailable: " .. tostring(home))
            elseif home then report.home_stock = home end
        elseif peripheral.hasType("front", "minecraft:chest") then
            local read, front = pcall(stock_snapshot, "front")
            if not read then print("Tool chest unavailable: " .. tostring(front))
            elseif front and front.size == 27 and (front.items["minecraft:crafting_table"] or
                front.items["minecraft:diamond_pickaxe"] or front.items["advancedperipherals:geo_scanner"]) then
                report.tool_stock = front
            end
        end
        if report.occupied_slots == 1 then
            for slot = 1, 16 do
                local item = turtle.getItemDetail(slot)
                if item and not item.nbt and item.count == 1 and
                    (item.name == "minecraft:diamond_pickaxe" or item.name == "minecraft:crafting_table" or
                    item.name == "advancedperipherals:geo_scanner" or item.name == "advancedperipherals:chunk_controller") then
                    report.carried_tool = {slot = slot, item = item.name}
                end
            end
        end
        local ok, stock = pcall(stock_snapshot, report.crafting_protocol and "front" or "bottom")
        if not ok then print("Inventory unavailable: " .. tostring(stock))
        elseif stock then
            payload.report.stock = stock
            if report.central_protocol and report.direct_protocol and stock.size == 27 and peripheral.hasType("front", "minecraft:chest") and
                peripheral.hasType("top", "rs_bridge") then
                local read, status = pcall(navigation.central_snapshot, stock, rs_query)
                if read then report.rs_network = status
                else print("RS Bridge unavailable: " .. tostring(status)) end
            end
            if report.direct_protocol and stock.size == 27 and peripheral.hasType("front", "minecraft:chest") and
                peripheral.hasType("back", "minecraft:chest") then
                local read, rear = pcall(stock_snapshot, "back")
                if not read then print("Rear inventory unavailable: " .. tostring(rear))
                elseif rear and rear.size == 27 then report.rear_stock = rear end
            end
            if report.resource_protocol and peripheral.hasType("top", "modem") then
                local modem = peripheral.wrap("top")
                if modem and modem.getNamesRemote then
                    local connected, names = pcall(modem.getNamesRemote)
                    if not connected then print("Wired network unavailable: " .. tostring(names))
                    else
                        local chests, bridges = {}, {}
                        for _, name in ipairs(names) do
                            if name:match("^minecraft:chest_%d+$") and #name <= 26 then chests[#chests + 1] = name end
                            if name:match("^rs_bridge_%d+$") and #name <= 20 then bridges[#bridges + 1] = name end
                        end
                        table.sort(chests)
                        table.sort(bridges)
                        if #bridges > 0 and #bridges <= 4 then report.rs_bridges = bridges end
                        if #chests > 16 then print("Use a dedicated resource network of at most 16 chests")
                        elseif #chests > 0 then report.wired_chests = chests end
                    end
                end
            end
            local body = textutils.serializeJSON(payload)
            if stock.accessible and #body + #config.token + #request.url + 512 > 4096 then
                stock.accessible = nil
                body = textutils.serializeJSON(payload)
            end
            if (report.home_stock or report.tool_stock) and #body + #config.token + #request.url + 512 > 4096 then
                report.home_stock, report.tool_stock = nil, nil
                print("Additional inventory exceeds exchange budget")
                body = textutils.serializeJSON(payload)
            end
            if report.rear_stock and #body + #config.token + #request.url + 512 > 4096 then
                report.rear_stock = nil
                print("Rear inventory exceeds exchange budget")
                body = textutils.serializeJSON(payload)
            end
            if (report.wired_chests or report.rs_bridges) and #body + #config.token + #request.url + 512 > 4096 then
                report.wired_chests, report.rs_bridges = nil, nil
                print("Wired inventory names exceed exchange budget")
                body = textutils.serializeJSON(payload)
            end
            if report.rs_network and #body + #config.token + #request.url + 512 > 4096 then
                report.rs_network = nil
                print("RS Bridge exceeds exchange budget")
                body = textutils.serializeJSON(payload)
            end
            if #body + #config.token + #request.url + 512 <= 4096 then request.body = body
            else report.stock = nil; print("Inventory snapshot exceeds exchange budget") end
        end
    end
    request.body = request.body or textutils.serializeJSON(payload)
    return request
end
local function exchange()
    -- Snapshot and command processing share the executor lock; HTTP never holds it.
    local request = execution and execution.exclusive(snapshot) or snapshot()
    if navigation and navigation.survey_progress and navigation.survey_progress() and
        (navigation.survey_unfinished() or not navigation.survey_terminal_acknowledged()) then
        if #request.body + #config.token + #request.url + 512 > 4096 then
            error("Relay exchange exceeds 4096-byte request budget; stopped with all journals retained", 0)
        end
    end
    local started = os.epoch("utc")
    local response, reason, failure = http.post(request)
    if not response then
        local status = failure and failure.getResponseCode()
        if failure then failure.close() end
        return nil, status and ("HTTP " .. status) or tostring(reason), started
    end
    local content = response.readAll()
    response.close()
    local ok, result = pcall(textutils.unserializeJSON, content)
    if not ok or type(result) ~= "table" or type(result.server_time_ms) ~= "number" then
        return nil, "Invalid relay response", started
    end
    if result.exchange_protocol ~= nil or result.exchange_status ~= nil then
        if result.exchange_protocol ~= 2 or
            (result.exchange_status ~= "accepted" and result.exchange_status ~= "rejected") then
            return nil, "Invalid exchange acceptance status", started
        end
        if result.exchange_status == "rejected" then
            local issue = result.exchange_error
            if type(issue) ~= "table" or (issue.status ~= 400 and issue.status ~= 409) or
                type(issue.detail) ~= "string" or #issue.detail > 256 or
                issue.detail:find("[%z\1-\31\127]") then
                return nil, "Invalid checkpoint rejection detail", started
            end
        end
    end
    return result, nil, started
end

local function apply_job(remote)
    if remote == nil or remote == textutils.json_null then
        if job then error("Relay lost the saved job; refusing to discard progress", 0) end
        return false
    end
    if not valid_job(remote) or not ({queued = true, running = true, cancelling = true,
        completed = true, cancelled = true, expired = true})[remote.state] then
        error("Unsupported/invalid job; refusing it", 0)
    end
    if remote.state == "expired" then
        if job then
            if job.id ~= remote.id and job.state == "running" then
                error("Relay replaced an active job; refusing it", 0)
            end
            print("Queued job expired; clearing superseded local state")
            job = nil
            for _, suffix in ipairs({"", ".tmp", ".bak"}) do
                if fs.exists("relay-job.json" .. suffix) then fs.delete("relay-job.json" .. suffix) end
            end
        end
        verified_job = false
        return false
    end
    if job and job.id ~= remote.id and job.state == "running" then
        error("Relay replaced an active job; refusing it", 0)
    end
    local changed = not job or job.id ~= remote.id
    if changed then
        job = {id = remote.id, kind = remote.kind, duration_seconds = remote.duration_seconds,
            elapsed_seconds = remote.elapsed_seconds, state = "running"}
    elseif remote.elapsed_seconds > job.elapsed_seconds or remote.duration_seconds ~= job.duration_seconds then
        error("Local job progress disagrees with relay; inspect saved state", 0)
    end
    if remote.state == "cancelling" and job.state ~= "completed" then
        changed = changed or job.state ~= "cancelled"
        job.state = "cancelled"
    elseif remote.state == "completed" or remote.state == "cancelled" then
        changed = changed or job.state ~= remote.state
        job.state = remote.state
    end
    verified_job = true
    if changed then
        write_json("relay-job.json", job)
        print("Job " .. job.id .. ": " .. job.state .. " " .. job.elapsed_seconds .. "/" .. job.duration_seconds)
    end
    return changed
end

local function wait_with_progress(seconds)
    for _ = 1, seconds do
        local deadline = os.epoch("utc") + 1000
        repeat
            sleep(math.max(0.05, (deadline - os.epoch("utc")) / 1000))
        until os.epoch("utc") >= deadline
        if verified_job and job and job.state == "running" then
            job.elapsed_seconds = math.min(job.duration_seconds, job.elapsed_seconds + 1)
            if job.elapsed_seconds == job.duration_seconds then job.state = "completed" end
            write_json("relay-job.json", job)
            if job.state == "completed" then
                print("Job complete; report pending")
                return
            end
        end
    end
end

local function relay_loop()
local idle_wait = 1
repeat
    local result, reason, started = exchange()
    local acknowledge_now = false
    local wait = delay
    local function accept()
    if execution then execution.stop() end
    if result and result.exchange_status == "rejected" then
        local reason = string.sub("Command checkpoint rejected: " .. result.exchange_error.detail, 1, 256)
        print(os.date("!%H:%M:%S") .. " relay connected; " .. reason)
        verified_job = false
        if navigation then
            navigation.invalidate(reason)
            if navigation.reject_mining_checkpoint then navigation.reject_mining_checkpoint(reason) end
            if navigation.survey_pause then navigation.survey_pause(reason, true) end
        end
        delay, wait = 10, 10
    elseif result then
        rs_query = result.rs_query
        delay = 1
        wait = delay
        print(os.date("!%H:%M:%S") .. " relay connected")
        local function nonterminal(value)
            return type(value) == "table" and
                ({queued = true, accepted = true, running = true, returning = true, cancelling = true,
                    preparing = true, working = true, scanning = true, uploading = true,
                    unloading = true, at_home = true, paused = true})[value.state]
        end
        local mining_status = navigation and (navigation.mining_status or navigation.mining_progress)
        local survey_status = navigation and navigation.survey_status
        local survey_busy = nonterminal(survey_status and survey_status()) or nonterminal(result.survey)
        local physical_busy = nonterminal(job) or nonterminal(result.job) or
            nonterminal(navigation and navigation.progress()) or nonterminal(result.automation) or
            nonterminal(mining_status and mining_status()) or nonterminal(result.mining) or survey_busy
        -- All computers share the server upload budget. Yield bandwidth only while idle.
        if physical_busy or nonterminal(result.update) or result.movement_calibration_required then
            idle_wait = 1
        elseif execution then
            if os.epoch("utc") - started >= 500 then idle_wait = 4 end
            wait = idle_wait
        end
        if survey_busy and (nonterminal(job) or nonterminal(result.job) or
            nonterminal(mining_status and mining_status()) or nonterminal(result.mining) or
            (type(result.automation) == "table" and result.automation.kind ~= "calibrate" and nonterminal(result.automation))) then
            error("Survey conflicts with other unfinished work; refusing physical execution", 0)
        end
        if update then
            local retained_remote = survey_busy and result.survey or result.mining
            local retained = navigation and navigation.update_ready and
                type(retained_remote) == "table" and navigation.update_ready(retained_remote)
            local busy = nonterminal(job) or nonterminal(result.job) or
                nonterminal(navigation and navigation.progress()) or nonterminal(result.automation) or
                (not retained and (nonterminal(mining_status and mining_status()) or nonterminal(result.mining) or survey_busy)) or
                (reboot_state and reboot_state.phase ~= "confirmed") or
                (result.reboot ~= nil and result.reboot ~= textutils.json_null) or result.reboot_status == "accepted"
            local maintenance = not busy and retained and type(result.update) == "table" and
                (result.update.state == "queued" or result.update.state == "accepted") and
                navigation.update_checkpoint and navigation.update_checkpoint(retained_remote) or nil
            acknowledge_now = update.apply(result.update, result.update_status, result.server_time_ms, busy, maintenance) or acknowledge_now
        end
        local rename = result.rename
        if rename ~= nil and rename ~= textutils.json_null then
            if type(rename) ~= "table" or type(rename.id) ~= "string" or #rename.id ~= 36 or
                not valid_name(rename.label) then error("Invalid rename request; refusing it", 0) end
            os.setComputerLabel(rename.label)
            if os.getComputerLabel() ~= rename.label then error("Computer label did not change", 0) end
            rename_ack = {id = rename.id, label = rename.label}
            write_json("relay-name.json", rename_ack)
            print("Name: " .. rename.label)
            acknowledge_now = true
        end
        if result.job_status == "superseded" then print("Previous terminal job superseded by current relay state") end
        apply_job(result.job)
        if result.ack_status == "expired" then print("Saved ping acknowledgement expired") end
        local command = result.command
        if command ~= nil and command ~= textutils.json_null then
            if type(command) ~= "table" or command.kind ~= "ping" or
                type(command.id) ~= "string" or #command.id > 128 or
                type(command.message) ~= "string" or #command.message > 160 or
                type(command.expires_at_ms) ~= "number" then
                error("Relay returned an unsupported/invalid command; refusing it", 0)
            end
            if command.expires_at_ms > result.server_time_ms then
                if not saved or saved.id ~= command.id then
                    saved = {id = command.id, reply = "pong"}
                    write_json("relay-ack.json", saved)
                    print("PING: " .. command.message)
                    print("PONG queued")
                    acknowledge_now = true
                end
            else
                print("Expired ping ignored")
            end
        end
        if result.reboot_status then
            if not ({accepted = true, completed = true, superseded = true, expired = true, duplicate = true})[result.reboot_status] then
                error("Invalid reboot status; refusing it", 0)
            end
            if result.reboot_status == "accepted" then
                if not once and reboot_state and reboot_state.origin_boot_id == boot_id and reboot_state.phase == "prepared" then
                    if physical_busy then error("Reboot refused: turtle has unfinished work", 0) end
                    reboot_state.phase = "committed"
                    write_json("relay-reboot.json", reboot_state)
                    print("Remote reboot accepted; restarting")
                    os.reboot()
                    error("os.reboot returned unexpectedly; refusing repeated attempts", 0)
                end
            elseif reboot_state and reboot_state.phase ~= "confirmed" then
                reboot_state.phase = "confirmed"
                write_json("relay-reboot.json", reboot_state)
                print("Reboot status: " .. result.reboot_status)
            end
        end
        local reboot = result.reboot
        if reboot ~= nil and reboot ~= textutils.json_null then
            if type(reboot) ~= "table" or not valid_request_id(reboot.id) or reboot.boot_id ~= boot_id or
                type(reboot.expires_at_ms) ~= "number" or reboot.expires_at_ms ~= reboot.expires_at_ms then
                error("Invalid reboot request; refusing it", 0)
            end
            if reboot.expires_at_ms > result.server_time_ms then
                if physical_busy then error("Reboot refused: turtle has unfinished work", 0) end
                if reboot_state and reboot_state.id == reboot.id and reboot_state.phase ~= "prepared" then
                    error("Reboot already committed; refusing repeated execution", 0)
                end
                reboot_state = {id = reboot.id, origin_boot_id = boot_id, phase = "prepared"}
                write_json("relay-reboot.json", reboot_state)
                acknowledge_now = true
                print("Reboot prepared; awaiting relay acceptance")
            else print("Expired reboot ignored") end
        end
        if navigation then
            if execution then
                local active_remote = survey_busy and result.survey or result.mining
                execution.receive(active_remote, started, result.server_time_ms)
            end
            if navigation.acknowledge_mining then navigation.acknowledge_mining(result.mining) end
            if navigation.acknowledge_survey then navigation.acknowledge_survey(result.survey) end
            if result.movement_calibration_required then
                navigation.invalidate("Offline/restart detected; verify coordinates and recalibrate facing")
            end
            navigation.apply(result.automation, result.server_time_ms, result.automation_status)
            if navigation.apply_mining then navigation.apply_mining(result.mining, result.server_time_ms) end
            if navigation.apply_survey then navigation.apply_survey(result.survey, result.server_time_ms) end
        end
    else
        print("Relay unavailable: " .. tostring(reason))
        wait = math.max(10, delay)
        print("Retry in " .. wait .. " seconds")
        delay = math.min(wait * 2, 120)
    end
    end
    if execution then execution.exclusive(accept) else accept() end
    if result and result.exchange_status ~= "rejected" and navigation and navigation.survey_upload_request then
        local fragment = execution.exclusive(navigation.survey_upload_request)
        if fragment then
            fragment.device_id = config.device_id
            local body = textutils.serializeJSON(fragment)
            local url = config.endpoint .. "/api/survey/data"
            -- Includes the credential, URL and headroom for CC's generated HTTP headers.
            if #body + #config.token + #url + 512 > 4096 then
                execution.exclusive(function() navigation.survey_pause("Survey HTTP fragment exceeds 4096-byte request budget") end)
            else
                local handle, _, failure = http.post({url = url, redirect = false, timeout = 15,
                    headers = {["Authorization"] = "Bearer " .. config.token, ["Content-Type"] = "application/json"},
                    body = body})
                if handle then
                    local content = handle.readAll()
                    handle.close()
                    local ok, response = pcall(textutils.unserializeJSON, content)
                    if ok then execution.exclusive(function() navigation.survey_upload_ack(fragment, response) end) end
                elseif failure then failure.close() end
            end
        end
    end
    if not once and not acknowledge_now then wait_with_progress(wait) end
until once
end
if execution then
    parallel.waitForAny(relay_loop, function()
        execution.worker(function(remote)
            if navigation.survey_unfinished and navigation.survey_unfinished() then
                local before = navigation.survey_status()
                navigation.apply_survey(remote, os.epoch("utc"))
                local after = navigation.survey_status()
                return navigation.survey_can_continue() and before and after and after.revision > before.revision
            end
            local before = navigation.mining_status()
            navigation.apply_mining(remote, os.epoch("utc"))
            local after = navigation.mining_status()
            return navigation.mining_can_continue() and before and after and after.revision > before.revision
        end)
    end)
else
    relay_loop()
end
