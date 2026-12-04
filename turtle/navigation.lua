-- No world action is performed except while processing a fresh relay response.
local M = {}
local headings = {north = {0, -1}, east = {1, 0}, south = {0, 1}, west = {-1, 0}}
local active = {running = true, returning = true}
local terminal = {completed = true, cancelled = true, blocked = true, failed = true}
local remote_states = {queued = true, running = true, returning = true, cancelling = true,
    completed = true, cancelled = true, blocked = true, failed = true, expired = true}
local safe = {}
for name in string.gmatch("stone deepslate dirt gravel sand tuff granite diorite andesite netherrack " ..
    "coal_ore iron_ore copper_ore gold_ore redstone_ore emerald_ore lapis_ore diamond_ore " ..
    "deepslate_coal_ore deepslate_iron_ore deepslate_copper_ore deepslate_gold_ore " ..
    "deepslate_redstone_ore deepslate_emerald_ore deepslate_lapis_ore deepslate_diamond_ore " ..
    "nether_gold_ore nether_quartz_ore", "%S+") do safe["minecraft:" .. name] = true end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = copy(v) end
    return result
end
local function integer(value, low, high)
    return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
end
local function finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end
local function uuid(value)
    if type(value) ~= "string" then return false end
    local a, b, c, d, e = value:match("^(%x+)%-(%x+)%-(%x+)%-(%x+)%-(%x+)$")
    return a and #a == 8 and #b == 4 and #c == 4 and #d == 4 and #e == 12
end
local function location(value)
    if type(value) ~= "table" or type(value.world_id) ~= "string" or
        #value.world_id < 1 or #value.world_id > 64 or not value.world_id:match("^[%w_%-]+$") or
        type(value.dimension) ~= "string" or #value.dimension > 128 or
        not value.dimension:match("^[a-z0-9_.%-]+:[a-z0-9_./%-]+$") or
        not headings[value.heading] or type(value.position) ~= "table" then return false end
    local p = value.position
    return integer(p.x, -30000000, 30000000) and integer(p.z, -30000000, 30000000) and
        integer(p.y, -2048, 2048)
end
local function parameters(kind, value)
    return type(value) == "table" and ((kind == "calibrate" and location(value)) or
        (kind == "mine" and integer(value.length, 1, 16)))
end
local function trusted(value)
    return location(value) and ({manual = true, tracked = true, gps = true})[value.confidence]
end
local function same(a, b)
    return a and b and a.world_id == b.world_id and a.dimension == b.dimension and
        a.heading == b.heading and a.position.x == b.position.x and
        a.position.y == b.position.y and a.position.z == b.position.z
end

function M.new(deps)
    local turtle, peripheral = deps.turtle, deps.peripheral
    local filename = "relay-navigation.json"
    local s = deps.read(filename)
    local function invalid() error("Invalid relay-navigation.json; inspect durable navigation state", 0) end
    if s == nil then s = {version = 1, history = {}} end
    if type(s) ~= "table" or s.version ~= 1 or type(s.history) ~= "table" then invalid() end
    if s.location ~= nil and (not location(s.location) or not
        ({manual = true, tracked = true, gps = true, uncertain = true})[s.location.confidence]) then invalid() end
    for id, state in pairs(s.history) do
        if not uuid(id) or not terminal[state] then invalid() end
    end
    local m = s.mission
    if m ~= nil then
        if type(m) ~= "table" or not uuid(m.id) or not parameters(m.kind, m.parameters) or
            not (active[m.state] or terminal[m.state]) or not integer(m.steps, 0, 2048) or
            type(m.detail) ~= "string" or #m.detail > 256 then invalid() end
        if m.kind == "mine" and (m.home or active[m.state]) then
            if not location(m.home) or not integer(m.distance, 0, m.parameters.length) or
                not integer(m.outbound, m.distance, m.parameters.length) or
                not integer(m.actions, 0, 256) or
                m.actions ~= m.steps or m.steps < 2 * m.outbound - m.distance or
                not ({outbound = true, returning = true, unloading = true})[m.phase] or
                (m.cancel ~= nil and type(m.cancel) ~= "boolean") then invalid() end
            if not s.location then invalid() end
            -- The straight route is stored as distance from home; heading never changes.
            local expected = copy(m.home)
            local vector = headings[expected.heading]
            expected.position.x = expected.position.x + vector[1] * m.distance
            expected.position.z = expected.position.z + vector[2] * m.distance
            if s.location.confidence ~= "uncertain" and not same(expected, s.location) then invalid() end
        elseif m.kind == "mine" and m.state ~= "blocked" and m.state ~= "failed" then
            invalid()
        elseif m.kind == "calibrate" and (active[m.state] or not s.location or
            not same(m.parameters, s.location)) then
            invalid()
        end
    end
    local function save() deps.save(filename, s) end
    local function stop(detail)
        if s.mission then
            s.mission.state, s.mission.detail = "blocked", string.sub(detail, 1, 256)
        end
        save()
    end
    if s.intent ~= nil then
        if type(s.intent) ~= "table" or not m or not uuid(s.intent.id) or
            not ({forward = true, back = true, dig = true, dropDown = true})[s.intent.action] then invalid() end
        if s.location then s.location.confidence = "uncertain" end
        stop("Interrupted action; position/inventory uncertain. Operator calibration required")
    end
    local self = {}
    function self.invalidate(reason)
        if s.location then
            local changed = s.location.confidence ~= "uncertain" or s.safety_reason ~= reason
            s.location.confidence, s.safety_reason = "uncertain", reason
            if s.mission and active[s.mission.state] then stop(reason)
            elseif changed then save() end
        end
    end
    if not s.intent then self.invalidate("Startup/reconnect: verify coordinates and recalibrate facing") end
    function self.report()
        return copy(s.location)
    end
    function self.progress()
        local task = s.mission
        if task then return {id = task.id, state = task.state, steps = task.steps, detail = task.detail} end
    end
    function self.observe_gps(x, y, z)
        if x ~= nil and trusted(s.location) then
            local p = s.location.position
            if x ~= p.x or y ~= p.y or z ~= p.z then
                self.invalidate("GPS mismatch; operator must verify position, world and heading then calibrate")
            end
        end
    end
    local function chest()
        if not peripheral then return false end
        if peripheral.hasType and peripheral.hasType("bottom", "inventory") then return true end
        local value = peripheral.wrap and peripheral.wrap("bottom")
        return type(value) == "table" and type(value.list) == "function" and
            type(value.size) == "function" and
            (type(value.pushItems) == "function" or type(value.pullItems) == "function")
    end
    local function inventory()
        local occupied, first = 0, nil
        for slot = 1, 16 do
            if turtle.getItemCount(slot) > 0 then
                occupied = occupied + 1
                first = first or slot
            end
        end
        return occupied, first
    end
    local function equipment()
        if type(turtle.getEquippedLeft) ~= "function" or type(turtle.getEquippedRight) ~= "function" then
            return {left = "unknown", right = "unknown"}
        end
        local left, right = turtle.getEquippedLeft(), turtle.getEquippedRight()
        return {left = left and left.name or "empty", right = right and right.name or "empty"}
    end
    function self.preflight(length)
        local reasons, equipped = {}, equipment()
        if not trusted(s.location) or s.intent then
            reasons[#reasons + 1] = s.safety_reason or "Verified coordinates and facing calibration required"
        end
        if equipped.left ~= "minecraft:diamond_pickaxe" and equipped.right ~= "minecraft:diamond_pickaxe" then
            local detail = "Equipped diamond pickaxe required; upgrades: " .. equipped.left .. ", " .. equipped.right
            for slot = 1, 16 do
                local item = turtle.getItemDetail(slot)
                if item and item.name == "minecraft:diamond_pickaxe" then
                    detail = "Diamond pickaxe in inventory slot " .. slot .. "; equip it before mining (no automatic swapping)"
                    break
                end
            end
            reasons[#reasons + 1] = detail
        end
        if inventory() ~= 0 then reasons[#reasons + 1] = "Inventory must be empty before mining" end
        if not chest() then reasons[#reasons + 1] = "Inventory peripheral required directly below home" end
        local fuel = turtle.getFuelLevel()
        if fuel ~= "unlimited" and (not finite(fuel) or fuel < 2 * (length or 1)) then
            reasons[#reasons + 1] = "Insufficient fuel for outbound and return"
        end
        return {mine = {ready = #reasons == 0, detail = string.sub(table.concat(reasons, "; "), 1, 512)},
            equipment = equipped}
    end
    local function action(name, on_success)
        local task = s.mission
        if task.actions >= 256 then stop("Total action budget exhausted; operator assistance required"); return end
        s.intent = {id = task.id, action = name}
        save() -- Failure here must escape, before touching the world.
        local ok, success, reason = pcall(turtle[name])
        if not ok then
            s.location.confidence = "uncertain"
            stop("Action raised an error; outcome uncertain; calibration required")
            error("Navigation action outcome uncertain: " .. tostring(success), 0)
        end
        task.actions = task.actions + 1
        task.steps = task.steps + 1
        if success then on_success()
        else task.state, task.detail = "blocked", string.sub(name .. " failed: " .. tostring(reason), 1, 256) end
        s.intent = nil
        save() -- A crash before this commit leaves the durable intent, never a replay.
    end
    local function returning(reason, cancel)
        local task = s.mission
        task.state, task.phase, task.detail = "returning", "returning", reason
        task.cancel = cancel or task.cancel
        save()
    end
    local function advance()
        local task = s.mission
        if not active[task.state] then return end
        if not trusted(s.location) or s.intent then stop("Location uncertain; calibration required"); return end
        if task.phase == "outbound" then
            local equipped = equipment()
            if equipped.left ~= "minecraft:diamond_pickaxe" and equipped.right ~= "minecraft:diamond_pickaxe" then
                stop("Required diamond pickaxe is no longer equipped"); return
            end
            if inventory() == 16 then returning("Inventory capacity reached; returning early")
            elseif task.actions >= 128 then returning("Dig/action budget reached; returning early")
            elseif task.distance == task.parameters.length then returning("Requested tunnel length reached")
            else
                local found, block = turtle.inspect()
                if found then
                    if type(block) ~= "table" or not safe[block.name] then
                        stop("Unsafe/unknown block: " .. tostring(type(block) == "table" and block.name or block))
                        return
                    end
                    action("dig", function() end)
                else
                    -- Refuse inspection errors rather than interpreting them as air.
                    if block ~= "No block to inspect" then stop("Cannot verify block ahead"); return end
                    local next_location = copy(s.location)
                    local v = headings[next_location.heading]
                    next_location.position.x = next_location.position.x + v[1]
                    next_location.position.z = next_location.position.z + v[2]
                    if not location(next_location) then stop("Coordinate boundary reached"); return end
                    action("forward", function()
                        s.location = next_location
                        s.location.confidence = "tracked"
                        task.distance = task.distance + 1
                        task.outbound = task.outbound + 1
                        task.detail = "Mining tunnel " .. task.outbound .. "/" .. task.parameters.length
                    end)
                end
                return
            end
        end
        if task.phase == "returning" then
            if task.distance > 0 then
                action("back", function()
                    local v = headings[s.location.heading]
                    s.location.position.x = s.location.position.x - v[1]
                    s.location.position.z = s.location.position.z - v[2]
                    s.location.confidence = "tracked"
                    task.distance = task.distance - 1
                end)
                return
            end
            task.phase = "unloading"
            save()
        end
        if not same(s.location, task.home) then stop("Not at verified home; refusing unload"); return end
        if not chest() then stop("Home inventory below missing; items retained"); return end
        local _, slot = inventory()
        if slot then
            turtle.select(slot)
            if not chest() then stop("Home inventory below missing; items retained"); return end
            local before = turtle.getItemCount(slot)
            action("dropDown", function()
                if turtle.getItemCount(slot) >= before then
                    task.state, task.detail = "blocked", "Home inventory full; items retained"
                end
            end)
            if task.state == "blocked" then
                task.detail = "Home inventory full or unload failed; items retained"
                save()
            end
            return
        end
        task.state = task.cancel and "cancelled" or "completed"
        task.detail = string.sub(task.detail .. "; home, unloaded; tunnel " ..
            task.outbound .. "/" .. task.parameters.length, 1, 256)
        save()
    end
    function self.apply(remote, server_time, status)
        if remote == nil or remote == deps.null then return end
        if type(remote) ~= "table" or not uuid(remote.id) or not parameters(remote.kind, remote.parameters) or
            not remote_states[remote.state] or not integer(remote.steps, 0, 2048) or
            type(remote.detail) ~= "string" or #remote.detail > 256 or
            not finite(remote.expires_at_ms) or not finite(server_time) then
            error("Invalid automation response; refusing it", 0)
        end
        local task = s.mission
        if not task or task.id ~= remote.id then
            if s.history[remote.id] then return end
            if remote.state ~= "queued" or remote.expires_at_ms <= server_time then return end
            if task and active[task.state] then
                stop("Relay replaced active automation; refusing movement"); return
            end
            if task then
                if not terminal[task.state] then task.state = "blocked" end
                s.history[task.id] = task.state
            end
            task = {id = remote.id, kind = remote.kind, parameters = copy(remote.parameters),
                state = "running", steps = 0, detail = ""}
            s.mission = task
            if task.kind == "calibrate" then
                s.location = copy(task.parameters)
                s.location.confidence = "manual"
                s.safety_reason = nil
                s.intent = nil
                task.state, task.detail = "completed", "Manual calibration saved"
                save()
                return
            end
            if not trusted(s.location) or s.intent then stop("Manual calibration required"); return end
            task.home, task.distance, task.outbound, task.actions = copy(s.location), 0, 0, 0
            task.phase = "outbound"
            task.detail = "Mining tunnel 0/" .. task.parameters.length
            local checks = self.preflight(task.parameters.length)
            if not checks.mine.ready then stop(checks.mine.detail); return end
            save()
        else
            -- Never replace durable local progress with a stale running response.
            if not active[task.state] then return end
            if task.kind ~= remote.kind or task.parameters.length ~= remote.parameters.length or
                remote.steps > task.steps then stop("Automation progress disagrees with relay"); return end
        end
        if remote.state == "cancelling" then returning("Cancellation requested", true)
        elseif remote.state ~= "queued" and remote.state ~= "running" and remote.state ~= "returning" then
            stop("Relay no longer authorizes active automation"); return
        end
        advance()
    end
    return self
end
return M
