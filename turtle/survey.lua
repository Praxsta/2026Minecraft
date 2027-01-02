-- Survey, demolition and building share a single physical journal and leased executor.
local M = {}
local vectors = {N = {0, 0, -1}, E = {1, 0, 0}, S = {0, 0, 1},
    W = {-1, 0, 0}, U = {0, 1, 0}, D = {0, -1, 0}}
local headings = {north = 0, east = 1, south = 2, west = 3}
local names = {"north", "east", "south", "west"}
local facing = {N = "north", E = "east", S = "south", W = "west"}
local inverse = {N = "S", E = "W", S = "N", W = "E", U = "D", D = "U"}
local states = {running = true, scanning = true, uploading = true, returning = true,
    paused = true, completed = true, cancelled = true}
local events = {[""] = true, prepared = true, scan_ready = true, scanned = true,
    uploaded = true, arrived = true, blocked = true, verification_required = true}
local function copy(t)
    if type(t) ~= "table" then return t end
    local r = {}; for k, v in pairs(t) do r[k] = copy(v) end; return r
end
local function int(n, a, b) return type(n) == "number" and n % 1 == 0 and n >= a and n <= b end
local function uuid(s)
    return type(s) == "string" and #s == 36 and s:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end
local function point(p)
    return type(p) == "table" and int(p.x, -30000000, 30000000) and
        int(p.y, -64, 319) and int(p.z, -30000000, 30000000)
end
local function equal(a, b) return a and b and a.x == b.x and a.y == b.y and a.z == b.z end
local function inside(p, b)
    return point(p) and p.x >= b.min.x and p.x <= b.max.x and
        p.y >= b.min.y and p.y <= b.max.y and p.z >= b.min.z and p.z <= b.max.z
end
local function box(b, maximum)
    if type(b) ~= "table" or not point(b.min) or not point(b.max) then return false end
    local volume = 1
    for _, k in ipairs({"x", "y", "z"}) do
        local n = b.max[k] - b.min[k] + 1
        if n < 1 or n > maximum then return false end
        volume = volume * n
    end
    return volume
end
local function axis(a, b)
    if b - a <= 16 then return {math.floor((a + b) / 2)} end
    local r = {a + 8}
    while r[#r] + 8 < b do r[#r + 1] = math.min(r[#r] + 16, b - 8) end
    return r
end
function M.centres(parameters)
    local b = parameters.bounds
    local xs, ys, zs = axis(b.min.x, b.max.x), axis(b.min.y, b.max.y), axis(b.min.z, b.max.z)
    local r = {}
    for yi, y in ipairs(ys) do
        local layer = {}
        for zi = 1, #zs do
            for xi = 1, #xs do
                layer[#layer + 1] = {x = xs[zi % 2 == 1 and xi or #xs - xi + 1], y = y, z = zs[zi]}
            end
        end
        for i = 1, #layer do r[#r + 1] = layer[yi % 2 == 1 and i or #layer - i + 1] end
    end
    return r
end
local function viewpoints(m) return m.coverage_plan and m.coverage_plan.points or M.centres(m.parameters) end
local function valid_plan(plan, bounds)
    if type(plan) ~= "table" or not int(plan.revision, 1, 256) or type(plan.points) ~= "table" or
        #plan.points < 1 or #plan.points > 256 then return false end
    local count = 0
    for k, p in pairs(plan.points) do
        if not int(k, 1, #plan.points) or not inside(p, bounds) then return false end
        count = count + 1
    end
    return count == #plan.points
end
local cubes = {}
for name in ("stone cobblestone stone_bricks mossy_stone_bricks cracked_stone_bricks " ..
    "bricks glass tuff tuff_bricks andesite polished_andesite granite polished_granite diorite polished_diorite " ..
    "deepslate_bricks cobbled_deepslate dirt moss_block obsidian oxidized_cut_copper oxidized_chiseled_copper " ..
    "oak_planks spruce_planks birch_planks jungle_planks acacia_planks dark_oak_planks cherry_planks " ..
    "mangrove_planks bamboo_planks crimson_planks warped_planks"):gmatch("%S+") do cubes["minecraft:" .. name] = true end

local placements = {}
-- CC looks down onto the bench. AP uses the opposite (up) as front and the turtle heading as top.
local machines = {
    ["computercraft:turtle_normal"] = {state = "[facing=north,waterlogged=false]", heading = "north", home = true},
    ["advancedperipherals:rs_bridge"] = {state = "[orientation=up_north]", heading = "north", floor = true, bench = true},
    ["refinedstorage:controller"] = {state = "[energy_type=off]"},
    ["refinedstorage:1k_storage_block"] = {state = ""},
    ["generatorgalore:copper_generator"] = {state = "[facing=north,lit=false]", heading = "south"}
}
for item, method in pairs(machines) do
    method.item = item
    placements[item .. method.state] = method
end
local factory
local function protected_machine(stack, d)
    return machines[stack.name] and (not factory.matches_item(d or {}, stack.name, stack.nbt) or stack.components ~= nil and
        (type(stack.components) ~= "table" or next(stack.components) ~= nil))
end
for state in pairs(cubes) do placements[state] = {item = state, solid = true} end
for _, wood in ipairs({"oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "cherry", "mangrove"}) do
    for _, prefix in ipairs({"", "stripped_"}) do
        local item = "minecraft:" .. prefix .. wood .. "_log"
        placements[item .. "[axis=y]"] = {item = item, solid = true}
    end
end
placements["minecraft:chain[axis=y,waterlogged=false]"] = {item = "minecraft:chain"}
placements["minecraft:lantern[hanging=false,waterlogged=false]"] = {item = "minecraft:lantern", floor = true}
placements["minecraft:lantern[hanging=true,waterlogged=false]"] = {item = "minecraft:lantern", suffix = "Up"}
placements["minecraft:blue_orchid"] = {item = "minecraft:blue_orchid", floor = true}
placements["minecraft:flowering_azalea_leaves[distance=7,persistent=true,waterlogged=false]"] =
    {item = "minecraft:flowering_azalea_leaves"}
for i, face in ipairs(names) do
    placements["minecraft:furnace[facing=" .. face .. ",lit=false]"] =
        {item = "minecraft:furnace", heading = names[(i + 1) % 4 + 1]}
    placements["minecraft:chest[facing=" .. face .. ",type=single,waterlogged=false]"] =
        {item = "minecraft:chest", heading = names[(i + 1) % 4 + 1]}
    placements["minecraft:wall_torch[facing=" .. face .. "]"] =
        {item = "minecraft:torch", suffix = "", heading = names[(i + 1) % 4 + 1]}
end
for mask = 0, 15 do
    local faces, count, attachment = {}, 0, nil
    for i, face in ipairs({"east", "north", "south", "west"}) do
        local connected = math.floor(mask / 2 ^ (i - 1)) % 2 == 1
        if connected then attachment, count = face, count + 1 end
        faces[i] = face .. "=" .. tostring(connected)
    end
    for _, item in ipairs({"minecraft:dark_oak_fence", "minecraft:glass_pane"}) do
        placements[item .. "[" .. table.concat(faces, ",", 1, 3) .. ",waterlogged=false," .. faces[4] .. "]"] =
            {item = item, connected = true}
    end
    if count == 1 then
        placements["minecraft:vine[" .. table.concat(faces, ",", 1, 3) .. ",up=false," .. faces[4] .. "]"] =
            {item = "minecraft:vine", suffix = "", heading = attachment}
    end
end
for _, material in ipairs({"stone_brick", "dark_oak", "spruce", "oak", "oxidized_cut_copper"}) do
    local slab, stair = "minecraft:" .. material .. "_slab", "minecraft:" .. material .. "_stairs"
    placements[slab .. "[type=bottom,waterlogged=false]"] = {item = slab, floor = true}
    placements[slab .. "[type=top,waterlogged=false]"] = {item = slab, top = true}
    for _, heading in ipairs(names) do
        placements[stair .. "[facing=" .. heading .. ",half=bottom,shape=straight,waterlogged=false]"] =
            {item = stair, floor = true, heading = heading}
        placements[stair .. "[facing=" .. heading .. ",half=top,shape=straight,waterlogged=false]"] =
            {item = stair, top = true, heading = heading}
    end
end

local function stance(target, method)
    local p = {x = target.x, y = target.y, z = target.z}
    if method.service then return p end
    if method.suffix == "" then
        local v = vectors[method.heading:sub(1, 1):upper()]
        p.x, p.z = p.x - v[1], p.z - v[3]
    else p.y = p.y + (method.suffix == "Up" and -1 or 1) end
    return p
end
local square = {1, 2, 5, 6}
local recipes = {
    wired_transfer = {},
    wired_modem = {components = {
        {item = "minecraft:stone", slots = {1,2,3,5,7,9,10,11}},
        {item = "minecraft:redstone", slots = {6}}},
        {output = "computercraft:wired_modem", count = 1}},
    network_cable = {components = {
        {item = "minecraft:stone", slots = {2,5,7,10}},
        {item = "minecraft:redstone", slots = {6}}},
        {output = "computercraft:cable", count = 6}},
    copper_generator = {components = {
        {item = "minecraft:copper_ingot", slots = {1,2,3,9,10,11}},
        {item = "minecraft:glass", slots = {5,7}}},
        {output = "cobblegengalore:block_gen_copper", count = 1}},
    chain = {components = {
        {item = "minecraft:iron_nugget", slots = {1,9}},
        {item = "minecraft:iron_ingot", slots = {5}}},
        {output = "minecraft:chain", count = 1}},
    lantern = {components = {
        {item = "minecraft:iron_nugget", slots = {1,2,3,5,7,9,10,11}},
        {item = "minecraft:torch", slots = {6}}},
        {output = "minecraft:lantern", count = 1}},
    dark_oak_fence = {components = {
        {item = "minecraft:dark_oak_planks", slots = {1,3,5,7}},
        {item = "minecraft:stick", slots = {2,6}}},
        {output = "minecraft:dark_oak_fence", count = 3}},
    torch = {components = {
        {item = "minecraft:charcoal", slots = {1}},
        {item = "minecraft:stick", slots = {5}}},
        {output = "minecraft:torch", count = 4}},
    buckets = {input = "minecraft:iron_ingot", amount = 3,
        {slots = {1,3,6}, output = "minecraft:bucket", count = 1}},
    flower_pot = {input = "minecraft:brick", amount = 3,
        {slots = {1,3,6}, output = "minecraft:flower_pot", count = 1}},
    iron_nuggets = {input = "minecraft:iron_ingot", amount = 1,
        {slots = {1}, output = "minecraft:iron_nugget", count = 9}},
    copper_block = {input = "minecraft:copper_ingot", amount = 9,
        {slots = {1,2,3,5,6,7,9,10,11}, output = "minecraft:copper_block", count = 1}},
    clay = {input = "minecraft:clay_ball", amount = 20,
        {slots = square, output = "minecraft:clay", count = 5}},
    blackwood_planks = {input = "regions_unexplored:blackwood_log", amount = 16,
        {slots = {1}, output = "regions_unexplored:blackwood_planks", count = 64}},
    furnaces = {input = "minecraft:cobblestone", amount = 64,
        {slots = {1,2,3,5,7,9,10,11}, output = "minecraft:furnace", count = 8}},
    stage_supply = {},
    chests = {input = "regions_unexplored:blackwood_log", amount = 16,
        {slots = {1}, output = "regions_unexplored:blackwood_planks", count = 64},
        {slots = {1,2,3,5,7,9,10,11}, output = "minecraft:chest", count = 8}},
    dark_oak_planks = {input = "minecraft:dark_oak_log", amount = 16,
        {slots = {1}, output = "minecraft:dark_oak_planks", count = 64}},
    spruce_planks = {input = "minecraft:spruce_log", amount = 16,
        {slots = {1}, output = "minecraft:spruce_planks", count = 64}},
    stone_bricks = {input = "minecraft:stone", amount = 64,
        {slots = square, output = "minecraft:stone_bricks", count = 64}},
    polished_andesite = {input = "minecraft:andesite", amount = 64,
        {slots = square, output = "minecraft:polished_andesite", count = 64}},
    tuff_bricks = {input = "minecraft:tuff", amount = 64,
        {slots = square, output = "minecraft:polished_tuff", count = 64},
        {slots = square, output = "minecraft:tuff_bricks", count = 64}},
    glass_pane = {input = "minecraft:glass", amount = 24,
        {slots = {1,2,3,5,6,7}, output = "minecraft:glass_pane", count = 64}}
}
for _, wood in ipairs({"dark_oak", "spruce", "stone_brick"}) do
    local base = "minecraft:" .. wood
    local input = wood == "stone_brick" and "minecraft:stone_bricks" or base .. "_planks"
    recipes[wood .. "_stairs"] = {input = input, amount = 6,
        {slots = {1,5,6,9,10,11}, output = base .. "_stairs", count = 4}}
    if wood ~= "spruce" then
        recipes[wood .. "_slab"] = {input = input, amount = 3,
            {slots = {1,2,3}, output = base .. "_slab", count = 6}}
    end
end
local cargo = {}
local building_cargo = {}
for _, method in pairs(placements) do if not method.home then building_cargo[method.item] = true end end
local soils = {["minecraft:dirt"] = true, ["minecraft:podzol[snowy=false]"] = true,
    ["minecraft:grass_block[snowy=false]"] = true}
for _, item in ipairs({"minecraft:spruce_sapling", "minecraft:dark_oak_sapling"}) do
    placements[item .. "[stage=0]"] = {item = item, floor = true, plant = true}
end
for _, name in ipairs({"dark_oak_log", "spruce_log", "coal", "raw_iron", "raw_copper", "sand", "clay_ball"}) do
    cargo["minecraft:" .. name] = true
end
local ports = {
    restock = {side = "front", suffix = "", heading = "west", service = true},
    input = {side = "bottom", suffix = "Down", slot = 1,
        items = {"cobblestone","stone","sand","raw_copper","raw_iron","clay_ball","stone_bricks"}},
    fuel = {side = "front", suffix = "", heading = "south", slot = 2, items = {"coal","charcoal"}},
    output = {side = "top", suffix = "Up", slot = 3,
        items = {"stone","smooth_stone","glass","copper_ingot","iron_ingot","brick","cracked_stone_bricks","charcoal"}}
}
local function valid_cargo(v, storage)
    if v.warehouse ~= nil and (v.warehouse ~= true or not factory.warehouse[v.item] or
        v.initial == nil or v.port or v.bench or storage) then return false end
    if v.merge ~= nil and (v.merge ~= true or not v.pickup or not v.initial or v.port or v.bench or storage or
        not int(v.quantity, 2, 64)) then return false end
    if v.item == "minecraft:flint_and_steel" and v.pickup then return false end
    if v.item == "minecraft:crafting_table" or v.item == "minecraft:flint_and_steel" then
        return not storage and not v.port and not v.bench and v.quantity == 1 and
            v.initial == (v.pickup and 1 or 0) and point(v.target) and
            placements[v.target.state] and placements[v.target.state].item == "minecraft:chest"
    end
    local machine = machines[v.item]
    if v.bench ~= nil then
        if type(v.bench) ~= "table" or v.port or v.pickup or not int(v.quantity, 1, 64) then return false end
        local n = 0
        for item, count in pairs(v.bench) do
            machine = machine or machines[item]
            if item == v.item or not (cargo[item] or building_cargo[item] or factory.cargo[item]) or
                not int(count, 1, 64) then return false end
            n = n + 1
        end
        if n == 0 or n > 8 then return false end
    end
    if (storage == true) ~= (not not machine) then return false end
    if v.initial ~= nil and v.port ~= "restock" then
        if v.port or v.bench or not int(v.quantity, 1, 1728) then return false end
        if v.pickup then
            if v.quantity > 64 or not int(v.initial, v.quantity, 1728) then return false end
        elseif not int(v.initial, math.max(0, v.quantity - 64), v.quantity - 1) then return false end
    end
    if v.port == "restock" then
        return point(v.target) and v.target.state == "sophisticatedstorage:diamond_chest" and
            not v.pickup and (cubes[v.item] or cargo[v.item]) and int(v.quantity, 1, 64) and
            int(v.initial, 0, v.quantity - 1) and int(v.vacant, 2, 108)
    end
    if not point(v.target) or not placements[v.target.state] then return false end
    local item = placements[v.target.state].item
    if not v.port then return item == "minecraft:chest" and (v.warehouse or building_cargo[v.item] or cargo[v.item] or factory.cargo[v.item]) end
    if item ~= "minecraft:furnace" or not ports[v.port] or not int(v.quantity, 1, 64) or
        (v.port == "output") ~= (v.pickup == true) then return false end
    if factory.firing[v.port] and factory.firing[v.port][v.item] then return true end
    for _, name in ipairs(ports[v.port].items) do if v.item == "minecraft:" .. name then return true end end
    return not v.pickup and v.item == "regions_unexplored:blackwood_log"
end
local lava = "minecraft:lava[level=0]"
local samples = {[lava]=true, ["minecraft:sand"]=true, ["minecraft:tuff"]=true, ["minecraft:andesite"]=true,
    ["minecraft:moss_block"]=true, ["minecraft:blue_orchid"]=true}
local soil = {["minecraft:farmland[moisture=7]"]=true, ["regions_unexplored:peat_farmland[moisture=7]"]=true}
local ma = "mysticalagriculture:"
local bed = ma.."inferium_farmland[moisture=0]"
soil[bed] = true
-- Install from below: occupying the planting cell would invalidate farmland.
placements[bed] = {item = ma.."inferium_farmland", suffix = "Up", bed = true}
placements[ma.."inferium_growth_accelerator"] = {item = ma.."inferium_growth_accelerator", suffix = "Up", bed = true}
local hoe = "minecraft:stone_hoe"
local till = {["minecraft:dirt"]=true, ["minecraft:grass_block[snowy=false]"]=true,
    ["regions_unexplored:peat_grass_block[snowy=false]"]=true}
local crops = {
    ["minecraft:short_grass"] = {"minecraft:wheat_seeds", 0, 1},
    ["actuallyadditions:flax[age=7,persistent=true]"] = {"minecraft:string", 2, 6},
    ["actuallyadditions:rice[age=7,persistent=true]"] = {"actuallyadditions:rice", 1, 3}
}
for state in pairs(soil) do crops[state] = {seed = ma.."inferium_seeds", plant = ma.."inferium_crop"} end
for state in pairs(till) do crops[state] = {tool = hoe} end
for _, name in ipairs({"inferium", "enderman", "blaze", "nether_quartz", "glowstone"}) do
    local plant = ma..name.."_crop"
    crops[plant.."[age=7]"] = {ma..name.."_essence", 1, name == "inferium" and 4 or 1,
        seed = ma..name.."_seeds", plant = plant}
end
local function field(d)
    local crop = d and crops[d.harvest]
    return crop and (crop.seed or crop.tool) and crop
end
local function hoe_at(turtle, slot, damage)
    local item = turtle.getItemDetail(slot, true)
    return item and item.name == hoe and item.count == 1 and item.damage == damage and (damage > 0 or not item.nbt)
end
local function planted(block, crop)
    return block and block.name == crop.plant and block.state and int(block.state.age, 0, 7)
end
-- Sushi replaces the wheat roll; other installed grass modifiers roll independently.
local grass_rolls = {["minecraft:wheat_seeds"]="wheat", ["immersiveengineering:seed"]="hemp",
    ["occultism:datura_seeds"]="datura"}
for name in ("rice sesame wasabi soy cucumber"):gmatch("%S+") do
    grass_rolls["sushigocrafting:"..name.."_seeds"] = "wheat"
end
for name in ("bell_pepper chickpea durum eggplant garlic onion soybean tomato corn nether_pepper peas mint butternut_squash"):gmatch("%S+") do
    grass_rolls["minecolonies:"..name] = name
end
for name in ("grapes asparagus_seeds barley_seeds blackberry_seeds blueberry_seeds broccoli_seeds cabbage_seeds " ..
    "cauliflower_seeds celery_seeds corn_kernels cucumber_seeds eggplant_seeds garlic_clove green_bean_seeds " ..
    "green_pepper_seeds lettuce_seeds oats peanuts pineapple_seeds radish_seeds raspberry_seeds rice rye_seeds " ..
    "squash_seeds strawberry_seeds tomato_seeds turnip_seeds zucchini_seeds ginger_root onion peas pinto_beans " ..
    "sweet_potato turmeric_root basil_seeds bay_leaf_seeds chive_seeds cilantro_seeds dill_seeds lemongrass_seeds " ..
    "mint_seeds mustard_seeds oregano_seeds parsley_seeds peppercorn_seeds rosemary_seeds sage_seeds thyme_seeds"):gmatch("%S+") do
    grass_rolls["herbsandharvest:"..name] = "herbs"
end
local function crop_drops(state, before, _, after, occupied, empty, reserved, fingerprints)
    local crop, seeds = crops[state], state:match("^[^%[]+") .. "_seeds"
    for item, count in pairs(before) do after[item] = (after[item] or 0) - count end
    if crop.seed then
        for item, n in pairs(after) do
            if n ~= 0 and item ~= crop[1] and item ~= crop.seed and
                not (item == ma.."fertilized_essence" and n == 1 and state ~= ma.."inferium_crop[age=7]") then return false end
        end
        return after[crop.seed] == 1 and int(after[crop[1]], crop[2], crop[3])
    end
    if state == "minecraft:short_grass" then
        if next(fingerprints) then return false end
        local seen = {}
        for item, n in pairs(after) do
            if n ~= 0 then
                local roll = grass_rolls[item]
                if n ~= 1 or not roll or seen[roll] then return false end
                seen[roll] = true
            end
        end
        return true
    end
    for item, count in pairs(after) do
        if item ~= crop[1] and item ~= seeds and count ~= 0 then return false end
    end
    return int(after[crop[1]], crop[2], crop[3]) and int(after[seeds], 1, 2)
end
local function same_contents(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same_contents(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function same_wire(a,b)
    if a and a.moves or b and b.moves then return same_contents(a, b) end
    return not a and not b or a and b and a.from == b.from and a.to == b.to and
        a.sourceSlot == b.sourceSlot and a.destinationSlot == b.destinationSlot and
        a.initial == b.initial and a.quantity == b.quantity and a.item == b.item
end
local function demolition_valid(d)
    if type(d) == "table" and d.delivery ~= nil then
        local v = d.delivery
        if not d.building or d.count ~= 1 or type(v) ~= "table" or not valid_cargo(v, d.storage) or
            (v.pickup ~= nil and (v.pickup ~= true or not int(v.quantity, 1, 64))) or
            not int(v.quantity, 1, 1728) then return false end
    end
    if type(d) ~= "table" or not int(d.count, 1, 16384) or not uuid(d.survey_id) or
        type(d.digest) ~= "string" or #d.digest ~= 64 or not d.digest:match("^[a-f0-9]+$") or
        type(d.reserved_slots) ~= "table" or #d.reserved_slots > 8 or
        (d.harvest ~= nil and (not (samples[d.harvest] or crops[d.harvest] or d.harvest == factory.water) or d.count > 64 or d.building or d.recipe)) or
        (d.harvest == factory.water and (d.count ~= 1 or #d.reserved_slots > 0)) or
        (d.harvest == lava and (not int(d.count, 2, 5) or #d.reserved_slots > 0)) or
        (crops[d.harvest] and (d.count > 8 or #d.reserved_slots > 0)) or
        (field(d) and d.count ~= 1) or
        (d.recipe == "farm_bed" and d.count ~= 1) or
        (d.recipe == "firesteel" and d.count ~= 1) or
        (d.bed ~= nil and (d.bed ~= true or not d.building or d.delivery or d.count ~= 1 or d.inspections)) or
        (d.recipe ~= nil and (not recipes[d.recipe] or d.building or #d.reserved_slots > 0 or d.count > 128)) or
        (d.recipe and recipes[d.recipe].portal and (not d.below or d.count ~= 1)) or
        (d.recipe == "wired_transfer" and not factory.valid_wire(d.wire, d.count, int)) or
        not factory.valid_gear(d, int) or not factory.valid_fit(d) or
        (d.below ~= nil and (d.below ~= true or not d.recipe or d.wire or recipes[d.recipe].tool)) or
        (d.wire ~= nil and d.recipe ~= "wired_transfer") or
        (d.inspections ~= nil and (not d.building or d.delivery or not int(d.inspections, 1, d.count))) or
        (d.storage ~= nil and (not d.building or d.storage ~= true)) or
        (d.bay ~= nil and (d.bay ~= true or not d.storage or d.count ~= 2 or d.inspections or d.delivery)) or
        (d.building ~= nil and (d.building ~= true or #d.reserved_slots ~= 0)) then return false end
    local needs_factory = factory.recipes[d.recipe] or d.wire and d.wire.moves or
        d.delivery and (d.delivery.bench or factory.cargo[d.delivery.item])
    -- Ingot pickups predate factory cargo. Their furnace port already pins the item and direction.
    local legacy_output = d.delivery and d.delivery.port == "output" and d.factory == nil and
        not factory.firing.output[d.delivery.item]
    if not legacy_output and (d.factory == true) ~= (not not needs_factory) then return false end
    local last = 0
    for _, slot in ipairs(d.reserved_slots) do
        if not int(slot, last + 1, 16) then return false end
        last = slot
    end
    return true
end
local function valid_approach(p)
    local a = p.approach
    if a == nil then return true end
    if type(a) ~= "table" or (a.axis ~= "x" and a.axis ~= "z") or
        not int(a.low, p.travel_bounds.min.y, p.travel_bounds.max.y) or
        not int(a.high, a.low, p.travel_bounds.max.y) or type(a.shafts) ~= "table" or
        #a.shafts < 1 or #a.shafts > 7 or not (p.smart_pathing or p.demolition) then return false end
    for _, shaft in ipairs(a.shafts) do if not point(shaft) then return false end end
    return true
end
local function same_approach(a, b)
    if not a or not b then return a == b end
    if a.axis ~= b.axis or a.low ~= b.low or a.high ~= b.high or #a.shafts ~= #b.shafts then return false end
    for i, shaft in ipairs(a.shafts) do if not equal(shaft, b.shafts[i]) then return false end end
    return true
end
local function approaching(p, params)
    local cross = params.approach.axis == "x" and "z" or "x"
    return p[cross] < params.bounds.min[cross] or p[cross] > params.bounds.max[cross]
end
local function permitted(p, params, home)
    if not inside(p, params.travel_bounds) then return false end
    local a = params.approach
    if not a then return true end
    if not approaching(p, params) then
        return p[a.axis] >= params.bounds.min[a.axis] and p[a.axis] <= params.bounds.max[a.axis]
    end
    if p.x == home.x and p.z == home.z then return p.y >= home.y end
    for _, shaft in ipairs(a.shafts) do if p.x == shaft.x and p.z == shaft.z then return false end end
    return p.y >= a.low and p.y <= a.high
end
local function parameters(p)
    local volume = type(p) == "table" and box(p.bounds, 128)
    return volume and volume <= 524288 and p.radius == 8 and box(p.travel_bounds, 160) and
        (p.smart_pathing == nil or p.smart_pathing == true) and
        (p.demolition == nil or (not p.smart_pathing and demolition_valid(p.demolition) and
            p.bounds.max.y < p.travel_bounds.max.y)) and
        inside(p.bounds.min, p.travel_bounds) and inside(p.bounds.max, p.travel_bounds) and
        valid_approach(p) and #M.centres(p) <= 256
end
local function same_slots(a, b)
    if #a ~= #b then return false end
    for i, slot in ipairs(a) do if b[i] ~= slot then return false end end
    return true
end
local function same_parameters(a, b)
    return parameters(a) and parameters(b) and a.radius == b.radius and
        ((not a.demolition and not b.demolition) or (a.demolition and b.demolition and
            a.demolition.building == b.demolition.building and a.demolition.recipe == b.demolition.recipe and
            a.demolition.inspections == b.demolition.inspections and
            a.demolition.factory == b.demolition.factory and a.demolition.below == b.demolition.below and
            same_contents(a.demolition.gear, b.demolition.gear) and
            a.demolition.central == b.demolition.central and
            a.demolition.storage == b.demolition.storage and a.demolition.bed == b.demolition.bed and
            a.demolition.bay == b.demolition.bay and a.demolition.fitted == b.demolition.fitted and
            same_wire(a.demolition.wire, b.demolition.wire) and
            a.demolition.harvest == b.demolition.harvest and
            ((not a.demolition.delivery and not b.demolition.delivery) or
                (a.demolition.delivery and b.demolition.delivery and a.demolition.delivery.item == b.demolition.delivery.item and
                a.demolition.delivery.quantity == b.demolition.delivery.quantity and
                a.demolition.delivery.pickup == b.demolition.delivery.pickup and
                a.demolition.delivery.merge == b.demolition.delivery.merge and
                a.demolition.delivery.warehouse == b.demolition.delivery.warehouse and
                a.demolition.delivery.port == b.demolition.delivery.port and
                a.demolition.delivery.initial == b.demolition.delivery.initial and
                a.demolition.delivery.vacant == b.demolition.delivery.vacant and
                same_contents(a.demolition.delivery.bench, b.demolition.delivery.bench) and
                equal(a.demolition.delivery.target, b.demolition.delivery.target) and
                a.demolition.delivery.target.state == b.demolition.delivery.target.state)) and
            a.demolition.digest == b.demolition.digest and a.demolition.count == b.demolition.count and
            a.demolition.survey_id == b.demolition.survey_id and
            same_slots(a.demolition.reserved_slots, b.demolition.reserved_slots))) and
        a.smart_pathing == b.smart_pathing and same_approach(a.approach, b.approach) and
        equal(a.bounds.min, b.bounds.min) and equal(a.bounds.max, b.bounds.max) and
        equal(a.travel_bounds.min, b.travel_bounds.min) and equal(a.travel_bounds.max, b.travel_bounds.max)
end
local function same_home(a, b)
    return a and b and equal(a.position, b.position) and a.heading == b.heading and
        a.world_id == b.world_id and a.dimension == b.dimension
end
local function location(l)
    return type(l) == "table" and point(l.position) and headings[l.heading] ~= nil and
        type(l.world_id) == "string" and #l.world_id > 0 and #l.world_id <= 64 and
        l.world_id:match("^[%w_%-]+$") and type(l.dimension) == "string" and
        #l.dimension <= 128 and l.dimension:match("^[a-z0-9_.%-]+:[a-z0-9_./%-]+$")
end
local function trusted(l)
    return location(l) and ({manual = true, gps = true, tracked = true})[l.confidence]
end
local function canonical(block)
    if type(block) ~= "table" or type(block.name) ~= "string" or #block.name > 128 or
        not block.name:match("^[a-z0-9_.%-]+:[a-z0-9_./%-]+$") then error("Invalid scanner block name", 0) end
    local keys, values = {}, {}
    if block.state ~= nil then
        if type(block.state) ~= "table" then error("Invalid scanner block state", 0) end
        for k, v in pairs(block.state) do
            if type(k) ~= "string" or not k:match("^[a-z0-9_]+$") or #k > 64 or
                (type(v) ~= "string" and type(v) ~= "boolean" and type(v) ~= "number") then
                error("Invalid scanner block state property", 0)
            end
            if type(v) == "number" and not int(v, -2147483648, 2147483647) then
                error("Invalid numeric scanner state value", 0)
            end
            local value = type(v) == "number" and string.format("%.0f", v) or tostring(v)
            if #value > 64 or not value:match("^[a-z0-9_.%-]+$") then error("Invalid scanner state value", 0) end
            keys[#keys + 1], values[k] = k, value
        end
    end
    table.sort(keys)
    local properties = {}
    for _, k in ipairs(keys) do properties[#properties + 1] = k .. "=" .. values[k] end
    local name = block.name .. (#keys > 0 and ("[" .. table.concat(properties, ",") .. "]") or "")
    if #name > 256 then error("Scanner block state exceeds 256 bytes", 0) end
    return name
end
function M.encode(blocks, encode)
    if type(blocks) ~= "table" then error("Scanner did not return a block list", 0) end
    local grid, palette, ids, count = {}, {"minecraft:air"}, {["minecraft:air"] = 0}, 0
    for k, b in pairs(blocks) do
        count = count + 1
        if not int(k, 1, 4913) or type(b) ~= "table" or
            not int(b.x, -8, 8) or not int(b.y, -8, 8) or not int(b.z, -8, 8) then
            error("Invalid scanner coordinate/list", 0)
        end
        local index = (b.y + 8) * 289 + (b.z + 8) * 17 + b.x + 9
        if grid[index] ~= nil then error("Duplicate scanner coordinate", 0) end
        grid[index] = canonical(b)
    end
    if count ~= #blocks then error("Sparse scanner block list", 0) end
    local runs, previous, length = {}, nil, 0
    for i = 1, 4913 do
        local name = grid[i] or "minecraft:air"
        local id = ids[name]
        if id == nil then
            if #palette >= 512 then error("Scan palette exceeds 512 states", 0) end
            id = #palette; ids[name] = id; palette[#palette + 1] = name
        end
        if id == previous then length = length + 1
        else
            if previous ~= nil then runs[#runs + 1], runs[#runs + 2] = length, previous end
            previous, length = id, 1
        end
    end
    runs[#runs + 1], runs[#runs + 2] = length, previous
    local data = encode({palette = palette, runs = runs})
    if type(data) ~= "string" or #data > 131072 then error("Scan exceeds bounded payload limit", 0) end
    return data
end
function M.new(s, deps, save, inventory_snapshot, next_stack, catalogue)
    factory = catalogue
    for name, recipe in pairs(factory.recipes) do recipes[name] = recipe end
    local self, m, remote = {}, s.survey, nil
    local detour, detour_attempts = nil, 0
    local home_request, shortcut, shortcut_blocked
    local checked_floor, inspected_cursor, gap
    local runner, turtle = deps.execution, deps.turtle
    local function invalid() error("Invalid survey journal; inspect relay-navigation.json", 0) end
    local function route_end(home, route, avoid)
        local p = copy(home.position)
        for c in route:gmatch(".") do
            local v = vectors[c]; p.x, p.y, p.z = p.x + v[1], p.y + v[2], p.z + v[3]
            if not permitted(p, m.parameters, home.position) then invalid() end
            if avoid and equal(p, avoid) then return nil end
        end
        return p
    end
    if m ~= nil then
        if type(m) ~= "table" or m.version ~= 1 or not uuid(m.id) or not parameters(m.parameters) or
            (m.plan_protocol ~= nil and m.plan_protocol ~= 1) or
            not location(m.home) or not inside(m.home.position, m.parameters.travel_bounds) or not states[m.state] or
            not events[m.event] or type(m.detail) ~= "string" or #m.detail > 256 or
            not int(m.revision, 1, 2000000000) or not int(m.steps, 0, 1000000) or
            not int(m.directive_revision, 1, 2000000000) or
            (m.coverage_plan ~= nil and not valid_plan(m.coverage_plan, m.parameters.travel_bounds)) or
            (m.obstruction ~= nil and (not m.parameters.demolition or not inside(m.obstruction, m.parameters.travel_bounds))) or
            not int(m.cursor, 0, m.parameters.demolition and m.parameters.demolition.count or #viewpoints(m)) or
            (m.parameters.demolition and (m.payload or m.navigation or m.coverage_plan or
                not int(m.delivered, 0, 1000000000) or type(m.unloaded) ~= "boolean" or
                type(m.prepared) ~= "boolean" or type(m.unloading) ~= "boolean" or
                (m.loading ~= nil and (not (m.parameters.demolition.building or m.parameters.demolition.harvest == lava or m.parameters.demolition.harvest == factory.water or
                    soil[m.parameters.demolition.harvest] or till[m.parameters.demolition.harvest] or m.sow)
                    or m.loading ~= true or m.route ~= "")))) or
            (m.filled ~= nil and not (m.parameters.demolition and m.parameters.demolition.harvest == factory.water and int(m.filled, 1, 16))) or
            (m.poured ~= nil and not (m.parameters.demolition and m.parameters.demolition.harvest == lava and
                int(m.poured, 1, 16) and m.cursor >= 2 and inside(s.location.position, m.parameters.bounds))) or
            (m.sow ~= nil and not (field(m.parameters.demolition) and not till[m.parameters.demolition.harvest] and
                equal(m.sow, m.parameters.bounds.max) and m.cursor == 0)) or
            (m.fitted ~= nil and not (m.parameters.demolition and m.parameters.demolition.recipe == "fit_controller" and
                type(m.fitted) == "string" and #m.fitted == 32 and m.fitted:match("^%x+$"))) or
            type(m.route) ~= "string" or
            #m.route > 16384 or m.route:find("[^NESWUD]") or
            type(m.cancel_requested) ~= "boolean" or type(m.last_scan_ms) ~= "number" then invalid() end
        if not location(s.location) or ((m.state ~= "completed" and m.state ~= "cancelled") and s.location.confidence ~= "uncertain" and
            not equal(route_end(m.home, m.route), s.location.position)) then invalid() end
        if m.payload then
            if type(m.payload) ~= "table" or type(m.payload.data) ~= "string" or #m.payload.data > 131072 or
                type(m.payload.digest) ~= "string" or not m.payload.digest:match("^[0-9a-f]+$") or
                #m.payload.digest ~= 64 or deps.hash.digest(m.payload.data) ~= m.payload.digest or
                not inside(m.payload.origin, m.parameters.travel_bounds) or
                not equal(m.payload.origin, viewpoints(m)[m.cursor + 1]) or
                (m.payload.upload_revision ~= nil and not int(m.payload.upload_revision, 1, m.revision)) or
                not int(m.payload.part, 1, math.ceil(#m.payload.data / 1024)) then invalid() end
        end
        if m.parameters.smart_pathing then
            local n = m.navigation
            if type(n) ~= "table" or not int(n.index, 0, 256) or
                (n.index > 0 and not int(n.plan_revision, 1, m.revision)) or
                (n.awaiting_plan ~= nil and type(n.awaiting_plan) ~= "boolean") or
                (n.last_route ~= nil and (type(n.last_route) ~= "table" or
                    not int(n.last_route.scan_index, 0, n.index - 1) or
                    not int(n.last_route.revision, 1, m.revision))) or
                (n.scanning ~= nil and type(n.scanning) ~= "boolean") or
                (n.scanning and not inside(n.origin, m.parameters.travel_bounds)) or
                (n.route ~= nil and (n.index == 0 or type(n.route) ~= "string" or #n.route > 16384 or n.route:find("[^NESWUD]") or
                    not int(n.offset, 0, #n.route) or not point(n.origin) or not point(n.goal))) or
                (n.blocked ~= nil and not inside(n.blocked, m.parameters.travel_bounds)) then invalid() end
            if n.route then
                if not n.last_route then n.last_route = {scan_index = n.index - 1, revision = n.plan_revision} end
                local p = copy(n.origin)
                for i = 1, #n.route do
                    local v = vectors[n.route:sub(i, i)]
                    p.x, p.y, p.z = p.x + v[1], p.y + v[2], p.z + v[3]
                    if not permitted(p, m.parameters, m.home.position) then invalid() end
                    if i == n.offset and not s.intent and not equal(p, s.location.position) then invalid() end
                end
                if not equal(p, n.goal) then invalid() end
            end
            if n.payload then
                local p = n.payload
                if type(p) ~= "table" or type(p.data) ~= "string" or #p.data < 1 or #p.data > 131072 or
                    type(p.digest) ~= "string" or deps.hash.digest(p.data) ~= p.digest or
                    not inside(p.origin, m.parameters.travel_bounds) or not point(n.origin) or
                    not equal(p.origin, n.origin) or not int(p.part, 1, math.ceil(#p.data / 1024)) or
                    (p.upload_revision ~= nil and not int(p.upload_revision, 1, m.revision)) then invalid() end
            end
        end
    end
    s.survey_history = s.survey_history or {}
    if type(s.survey_history) ~= "table" or #s.survey_history > 32 then invalid() end
    for _, id in ipairs(s.survey_history) do if not uuid(id) then invalid() end end
    local function flush(defer_save)
        m.revision = m.revision + 1
        if m.revision > 2000000000 then error("Survey checkpoint counter exhausted", 0) end
        if not defer_save then save() end
    end
    local function phase(state, event, detail, defer_save)
        checked_floor = nil
        if state ~= "returning" then home_request, shortcut, shortcut_blocked = nil, nil, nil end
        m.state, m.event, m.detail = state, event, string.sub(detail or "", 1, 256)
        flush(defer_save)
    end
    function self.unfinished() return m and m.state ~= "completed" and m.state ~= "cancelled" end
    if self.unfinished() and m.plan_protocol == nil then
        m.plan_protocol = 1
        flush()
    end
    function self.pause(detail, uncertain)
        if not self.unfinished() then return end
        detour, m.obstruction = nil, nil
        if runner then runner.stop() end
        local event = uncertain and "verification_required" or "blocked"
        if m.state == "paused" and m.event == event and m.detail == detail then return end
        phase("paused", event, detail)
    end
    local function transfer_valid(t)
        if not m.parameters.demolition or not int(t.slot, 1, 16) or not int(t.destination, 1, 16) or
            t.slot <= t.destination or not int(t.count, 1, 64) or not int(t.amount, 1, t.count) or
            not int(t.before_count, 1, 64 - t.amount) or type(t.item) ~= "string" or
            (t.nbt ~= nil and type(t.nbt) ~= "string") then return false end
        for _, slot in ipairs(m.parameters.demolition.reserved_slots) do
            if slot == t.slot or slot == t.destination then return false end
        end
        return true
    end
    local function transfer_matches(t, moved)
        local source, destination = turtle.getItemDetail(t.slot), turtle.getItemDetail(t.destination)
        return destination and destination.name == t.item and destination.nbt == t.nbt and
            destination.count == t.before_count + moved and
            ((not source and t.count == moved) or (source and source.name == t.item and
                source.nbt == t.nbt and source.count == t.count - moved))
    end
    local function matches_build(block, expected)
        local actual, method = canonical(block), placements[expected]
        if actual == expected then return true end
        if not method then return false end
        -- These properties are recomputed by Minecraft as neighbours change.
        if method.connected then return block.name == method.item and placements[actual] ~= nil end
        if expected:find("_stairs%[") then
            return actual:gsub("shape=[a-z_]+", "shape=straight") == expected
        end
        if method.item == "minecraft:flowering_azalea_leaves" then
            return actual:gsub("distance=[1-7]", "distance=7") == expected
        end
        return false
    end
    local function valid_placement(intent)
        local target = intent.target
        local method = target and placements[target.state]
        return method and m.parameters.demolition and m.parameters.demolition.building and
            method.bed == m.parameters.demolition.bed and
            (not method.home or m.parameters.demolition.bay) and
            (not machines[method.item] or m.parameters.demolition.storage and intent.scan_index == m.cursor) and
            not target.inspect and m.cursor >= (m.parameters.demolition.inspections or 0) and
            (not method.plant or (m.parameters.demolition.inspections == 4 and soils[target.floor])) and
            inside(target, m.parameters.bounds) and int(intent.slot, 1, 16) and int(intent.count, 1, 64) and
            intent.action == "place" .. (method.suffix or "Down") and equal(s.location.position, stance(target, method)) and
            (not method.heading or method.heading == s.location.heading)
    end
    local function workbench_slots()
        return factory.workbench_slots(turtle)
    end
    local function slots_match(slots)
        if m.parameters.demolition.recipe == "portal_ignite" then
            return same_contents(slots, factory.ignition_state(turtle, deps.peripheral))
        end
        if recipes[m.parameters.demolition.recipe].portal then
            return same_contents(slots, factory.portal_state(turtle, deps.peripheral, m.parameters.demolition.recipe))
        end
        if recipes[m.parameters.demolition.recipe].tool then
            return same_contents(slots, factory.gear(turtle, deps.peripheral, workbench_slots(), m.parameters.demolition))
        end
        local v = m.parameters.demolition.wire
        if v then
            local step = v.moves and v.moves[m.cursor + 1] or v
            if type(slots) ~= "table" or (slots.moved ~= 0 and slots.moved ~= step.quantity) then return false end
            local ok, matches = pcall(factory.wire_matches, deps.peripheral, v, m.cursor, slots.moved)
            if not ok then return false end
            return matches
        end
        local actual = workbench_slots()
        local r = recipes[m.parameters.demolition.recipe].remainder
        if r and r.damage and slots[r.slot] and slots[r.slot][3] == r.damage then
            if not hoe_at(turtle, r.slot, r.damage) then return false end
            actual[r.slot][3] = r.damage
        end
        return same_contents(slots, actual)
    end
    local function finish_station(intent)
        if m.parameters.demolition.gear then m.gear = intent.expected end
        if m.parameters.demolition.recipe == "fit_controller" and intent.next_stage == 2 and m.stage ~= 2 then
            m.fitted = intent.expected[1][3]
        end
        m.stage = intent.next_stage
        if intent.finished then m.cursor = m.cursor + 1 end
        m.unloaded = true
        for i = 1, 16 do if turtle.getItemCount(i) > 0 then m.unloaded = false end end
        m.event, m.detail = "", intent.description
    end
    local function staged_slot(intent, moved)
        local chest = deps.peripheral.wrap("bottom")
        if not chest or not chest.list then return false end
        local slots = chest.list()
        local item = slots[moved and 1 or intent.source]
        return not slots[moved and intent.source or 1] and item and item.name == intent.item and
            item.count == intent.count and not item.nbt
    end
    local function depot_count(v)
        local p, target = s.location.position, v.target
        local port = ports[v.port]
        if port then
            if not equal(p, stance(target, port)) or port.heading and s.location.heading ~= port.heading then return nil end
            local found, block = turtle["inspect" .. port.suffix]()
            if port.service then
                if not found or block.name ~= target.state then return nil end
                local chest = deps.peripheral.wrap(port.side)
                if not chest or not chest.list or not chest.size or chest.size() ~= 108 then return nil end
                local stacks = chest.list()
                if stacks[v.vacant] then return nil end
                local first = stacks[1]
                if not first then return 0 end
                if first.name == v.item and not first.nbt then return first.count end
                return nil
            end
            if not found or canonical(block):gsub("lit=true", "lit=false") ~= target.state then return nil end
            local machine = deps.peripheral.wrap(port.side)
            if not machine or not machine.list or not machine.size then return nil end
            local size = machine.size()
            if size ~= 3 and size ~= 1 and not (size == 2 and v.port == "output") then return nil end
            local stack = machine.list()[size == 3 and port.slot or 1]
            if not stack then return 0, block.state.lit end
            if stack.nbt or stack.name ~= v.item then return nil end
            return stack.count, block.state.lit
        end
        if p.x ~= target.x or p.y ~= target.y + 1 or p.z ~= target.z then return nil end
        local found, block = turtle.inspectDown()
        if not found or canonical(block) ~= target.state then return nil end
        local chest = deps.peripheral.wrap("bottom")
        if not chest or not chest.list or not chest.size or chest.size() ~= 27 then return nil end
        local count, first, stacks, other = 0, nil, chest.list(), {}
        local counts = v.merge and {}
        for index = 1, 27 do
            local item = stacks[index]
            if counts then counts[index] = item and item.count or 0 end
            if item then
                if item.nbt or protected_machine(item) then return nil end
                if item.name == v.item then
                    first = first or item.count
                    count = count + item.count
                elseif v.bench then other[item.name] = (other[item.name] or 0) + item.count
                else return nil end
            end
        end
        if v.bench and not same_contents(other, v.bench) then return nil end
        return count, nil, first, counts
    end
    -- Consolidate inside the bay before the single pickup. Cancellation cannot strand a partial withdrawal.
    local function merge_plan(v, counts)
        if not v or not v.merge or type(counts) ~= "table" then return end
        local total, first, source = 0
        for i = 1, 27 do
            if not int(counts[i], 0, 64) then return end
            total = total + counts[i]
            if counts[i] > 0 then
                if not first then first = i elseif not source then source = i end
            end
        end
        if total ~= v.initial or not source or counts[first] >= v.quantity then return end
        local amount = math.min(counts[source], v.quantity - counts[first])
        local after = copy(counts)
        after[first], after[source] = counts[first] + amount, counts[source] - amount
        return after, source, first, amount
    end
    local function merge_matches(intent, moved)
        local v = m.parameters.demolition.delivery
        local total, _, _, counts = depot_count(v)
        for i = 1, 16 do if turtle.getItemCount(i) ~= 0 then return false end end
        return total == v.initial and same_contents(counts, moved and merge_plan(v, intent.counts) or intent.counts)
    end
    local function delivered(intent, moved)
        local v = m.parameters.demolition.delivery
        local item = turtle.getItemDetail(intent.slot)
        if v.pickup then
            return depot_count(v) == (v.initial or v.quantity) - moved and
                ((not item and moved == 0) or (item and item.name == v.item and not item.nbt and item.count == moved))
        end
        local count, lit = depot_count(v)
        -- An idle furnace may consume one fuel immediately after insertion.
        local consumed = v.port == "fuel" and moved > 0 and lit == true and count == intent.stock + moved - 1
        return (count == intent.stock + moved or consumed) and
            ((not item and intent.count == moved) or (item and item.name == v.item and
            not item.nbt and item.count == intent.count - moved))
    end
    function self.intent_valid(intent)
        local d = m and m.parameters.demolition
        if not (m and type(intent) == "table" and intent.module == "survey" and intent.id == m.id and
            ({forward = true, up = true, down = true, turnLeft = true, turnRight = true, scan = not m.parameters.demolition,
                collect = d and d.delivery and d.delivery.pickup and intent.slot == 1 and intent.amount == d.delivery.quantity,
                mergeBay = d and merge_plan(d.delivery, intent.counts) and m.cursor == 0 and
                    equal(s.location.position, stance(d.delivery.target, {})),
                deliver = d and d.delivery and not d.delivery.pickup and int(intent.slot, 1, 16) and int(intent.count, 1, 64) and
                    int(intent.amount, 1, intent.count) and int(intent.stock, 0, d.delivery.quantity - intent.amount),
                stageSlot = d and (d.building or m.sow or till[d.harvest]) and same_home(s.location, m.home) and int(intent.source, 2, 4096) and
                    int(intent.count, 1, 64) and type(intent.item) == "string",
                station = d and d.recipe and same_home(s.location, m.home) and intent.route_after == "" and
                    type(intent.initial) == "table" and type(intent.expected) == "table" and
                    int(intent.next_stage, 0, #recipes[d.recipe] + 1) and type(intent.description) == "string",
                fill = d and d.harvest == factory.water and not m.filled and m.cursor == 0 and int(intent.slot, 1, 16) and
                    intent.target and intent.target.state == factory.water and inside(intent.target, m.parameters.bounds) and
                    equal(s.location.position, stance(intent.target, {})),
                pour = d and d.harvest == lava and not m.poured and int(m.cursor, 1, d.count - 1) and
                    int(intent.slot, 1, 16) and intent.target and intent.target.state == lava and not intent.target.access and
                    inside(intent.target, m.parameters.bounds) and equal(intent.target, s.location.position),
                reclaim = d and d.harvest == lava and int(m.poured, 1, 16) and intent.slot == m.poured and
                    inside(s.location.position, m.parameters.bounds),
                sow = field(d) and m.sow and equal(intent.target, m.sow) and int(intent.slot, 1, 16) and
                    equal(s.location.position, stance(m.sow, {})),
                till = d and till[d.harvest] and m.cursor == 0 and int(intent.slot, 1, 16) and
                    equal(intent.target, m.parameters.bounds.min) and equal(s.location.position, stance(m.parameters.bounds.max, {})),
                digDown = d and not till[d.harvest] and d.harvest ~= factory.water and d.harvest ~= lava and not soil[d.harvest] and not d.recipe and not d.building and intent.target and inside(intent.target, m.parameters.bounds),
                placeDown = intent.action == "placeDown" and valid_placement(intent),
                placeUp = intent.action == "placeUp" and valid_placement(intent),
                place = intent.action == "place" and valid_placement(intent),
                suckDown = d and (d.building or d.harvest == lava or d.harvest == factory.water or m.sow or till[d.harvest]) and int(intent.slot, 1, 16) and same_home(s.location, m.home) and
                    type(intent.item) == "string" and int(intent.count, 1, 64),
                transferTo = intent.action == "transferTo" and transfer_valid(intent),
                dropDown = m.parameters.demolition and int(intent.slot, 1, 16) and int(intent.count, 1, 64)})[intent.action] and
            location(intent.before) and location(intent.after) and
            type(intent.route_before) == "string" and type(intent.route_after) == "string" and
            #intent.route_before <= 16384 and #intent.route_after <= 16384 and
            not intent.route_before:find("[^NESWUD]") and not intent.route_after:find("[^NESWUD]") and
            intent.steps == m.steps and intent.route_before == m.route and same_home(intent.before, s.location)) then return false end
        return equal(route_end(m.home, intent.route_before), intent.before.position) and
            equal(route_end(m.home, intent.route_after), intent.after.position)
    end
    local function cast_state(slot)
        local found, block = turtle.inspectDown()
        if found and canonical(block) == factory.water and factory.bucket(turtle, slot, "minecraft:bucket") then return "water" end
        if factory.bucket(turtle, slot, "minecraft:water_bucket") then
            if found and canonical(block) == lava then return "lava" end
            if found == false and block == "No block to inspect" then return "recovered" end
        end
    end
    local function cast_result(intent, result)
        local state = cast_state(intent.slot)
        if intent.action == "pour" then
            if state == "water" then
                m.poured, m.cursor = intent.slot, m.cursor + 1
                return true
            end
            if state == "lava" and not result then return false end
        else
            if state == "recovered" then m.poured = nil; return true end
            if state == "water" and not result then return false end
        end
    end
    function self.recalibrate(value)
        if not self.unfinished() then return true end
        if not same_home({position = value.position, heading = value.heading,
            world_id = value.world_id, dimension = value.dimension},
            {position = s.location.position, heading = s.location.heading,
                world_id = m.home.world_id, dimension = m.home.dimension}) and not s.intent then
            return false, "Survey calibration must match retained physical journal"
        end
        if s.intent then
            local intent = s.intent
            if not self.intent_valid(intent) then
                return false, "Interrupted survey action does not match the retained journal"
            end
            if m.parameters.demolition then m.unloaded = false end
            if intent.action == "mergeBay" then
                if not same_home(value, intent.before) or not (merge_matches(intent, true) or merge_matches(intent, false)) then
                    return false, "Reconcile public chest slots and empty cargo"
                end
                s.location, s.intent = copy(value), nil
                phase("paused", "", "Verified public chest slots; explicit Resume required", true)
                return true
            end
            if intent.action == "deliver" or intent.action == "collect" then
                if not same_home(value, intent.before) or not (delivered(intent, 0) or delivered(intent, intent.amount)) then
                    return false, "Reconcile delivery chest and cargo before recovery"
                end
                s.location, s.intent = copy(value), nil
                phase("paused", "", "Delivery reconciled; Resume to verify stock", true)
                return true
            end
            if intent.action == "stageSlot" then
                if not same_home(value, m.home) or not (staged_slot(intent, true) or staged_slot(intent, false)) then
                    return false, "Reconcile the recorded chest slots at home"
                end
                s.location, s.intent = copy(value), nil
                phase("paused", "", "Verified staging slots; explicit Resume required", true)
                return true
            end
            if intent.action == "station" then
                if not same_home(value, m.home) then return false, "Verify the original crafting station" end
                if slots_match(intent.expected) then
                    finish_station(intent)
                    m.steps, m.execution_lease_id = m.steps + 1, intent.execution_lease_id
                elseif not slots_match(intent.initial) then
                    return false, "Interrupted workbench inventory differs from both checkpoints"
                end
                s.location, s.intent = copy(value), nil
                phase("paused", "", "Verified workbench slots; explicit Resume required", true)
                return true
            end
            if intent.action == "scan" then
                if not same_home(value, intent.before) or not same_home(intent.before, intent.after) or
                    intent.route_before ~= intent.route_after or
                    not equal(value.position, intent.navigation_index ~= nil and m.navigation and m.navigation.origin or
                        M.centres(m.parameters)[m.cursor + 1]) then
                    return false, "Read-only scan recovery requires fresh calibration at the exact retained origin and facing"
                end
                local lease_mission, directive
                if type(intent.execution_lease_id) == "string" then
                    lease_mission, directive = intent.execution_lease_id:match("^([%x%-]+):(%d+):%d+$")
                    directive = tonumber(directive)
                end
                if lease_mission ~= m.id or not int(directive, 1, 2000000000) or
                    (intent.directive_revision ~= nil and intent.directive_revision ~= directive) or
                    (intent.scan_index ~= nil and intent.scan_index ~= m.cursor) or m.steps >= 1000000 then
                    return false, "Interrupted scan lacks its original bounded execution evidence"
                end
                m.scan_recoveries = m.scan_recoveries or {}
                m.scan_recoveries[#m.scan_recoveries + 1] = {
                    intent = copy(intent), outcome = "abandoned_unconfirmed", verified_at_ms = deps.now(),
                    checkpoint = self.progress(), retained_payload_digest = m.payload and m.payload.digest}
                if #m.scan_recoveries > 32 then table.remove(m.scan_recoveries, 1) end
                m.abandoned_scan_attempts = (m.abandoned_scan_attempts or 0) + 1
                m.route, m.steps = intent.route_before, intent.steps + 1
                m.directive_revision, m.execution_lease_id = directive, intent.execution_lease_id
                m.last_scan_ms = deps.now()
                s.location, s.intent = copy(value), nil
                if m.navigation then m.navigation.route, m.navigation.offset = nil, nil end
                if runner then runner.stop() end
                -- Navigation commits the completed calibration and reconciliation atomically.
                phase("paused", "", "Read-only scan attempt abandoned at verified origin; explicit Resume or Cancel required", true)
                return true
            end
            if intent.action == "pour" or intent.action == "reclaim" or intent.action == "fill" or intent.action == "till" or intent.action == "sow" or intent.action == "digDown" or intent.action == "dropDown" or intent.action == "transferTo" or
                intent.action:match("^place") or intent.action == "suckDown" then
                if not same_home(value, intent.before) then return false, "Verify the exact demolition action position" end
                local crop = field(m.parameters.demolition)
                if intent.action == "pour" or intent.action == "reclaim" then
                    if cast_result(intent) == nil then return false, "Reconcile casting cell and bucket" end
                elseif intent.action == "till" then
                    if hoe_at(turtle, intent.slot, 1) then m.cursor = 1
                    elseif not hoe_at(turtle, intent.slot, 0) then return false, "Reconcile interrupted hoe use" end
                elseif intent.action == "sow" then
                    local found, block = turtle.inspectDown()
                    local seed = turtle.getItemDetail(intent.slot)
                    if found and planted(block, crop) and not seed then
                        m.cursor, m.sow = 1, nil
                    elseif not (found == false and block == "No block to inspect" and seed and seed.name == crop.seed and
                        seed.count == 1 and not seed.nbt) then return false, "Verify crop and retained seed" end
                elseif intent.action == "digDown" and crop then
                    local found, block = turtle.inspectDown()
                    if found == false and block == "No block to inspect" and
                        crop_drops(m.parameters.demolition.harvest, intent.counts, inventory_snapshot(turtle, m.parameters.demolition)) then
                        m.sow = copy(intent.target)
                    elseif not (found and canonical(block) == m.parameters.demolition.harvest and
                        same_contents(intent.counts, select(2, inventory_snapshot(turtle, m.parameters.demolition)))) then
                        return false, "Verify harvest and retained seed"
                    end
                elseif intent.action == "fill" then
                    if factory.bucket(turtle, intent.slot, "minecraft:water_bucket") then m.filled = intent.slot
                    elseif not factory.bucket(turtle, intent.slot, "minecraft:bucket") then
                        return false, "Reconcile the interrupted bucket and water source"
                    end
                elseif intent.action:match("^place") then
                    local found, block = turtle["inspect" .. intent.action:sub(6)]()
                    local remaining = turtle.getItemCount(intent.slot)
                    if not ((found and matches_build(block, intent.target.state) and remaining == intent.count - 1) or
                        (found == false and block == "No block to inspect" and remaining == intent.count)) then
                        return false, "Reconcile interrupted placement and material slot before recovery"
                    end
                    -- A normal retry must never adopt an existing machine, even one in the expected state.
                    if found and (machines[block.name] or m.parameters.demolition.bay) then m.cursor = m.cursor + 1 end
                elseif intent.action == "suckDown" then
                    local item = turtle.getItemDetail(intent.slot)
                    if item and (item.name ~= intent.item or item.nbt ~= intent.nbt or not int(item.count, 1, intent.count)) then
                        return false, "Reconcile interrupted material withdrawal before recovery"
                    end
                elseif intent.action == "transferTo" then
                    if not transfer_matches(intent, 0) and not transfer_matches(intent, intent.amount) then
                        return false, "Reconcile interrupted inventory stacks before recovery"
                    end
                elseif intent.action == "dropDown" then
                    local item = turtle.getItemDetail(intent.slot)
                    if item and (item.name ~= intent.item or item.count > intent.count) then
                        return false, "Reconcile interrupted deposit slot before recovery"
                    end
                    m.delivered = m.delivered + intent.count - (item and item.count or 0)
                end
                -- A dig with uncertain outcome never silently clears its target.
                m.steps, m.execution_lease_id = intent.steps + 1, intent.execution_lease_id
                m.directive_revision = intent.directive_revision
            elseif same_home(value, intent.before) then
                m.route = intent.route_before
            elseif same_home(value, intent.after) then
                m.route, m.steps = intent.route_after, intent.steps + 1
                m.execution_lease_id = intent.execution_lease_id
            else return false, "Calibration does not match interrupted survey action endpoints" end
            s.location, s.intent = copy(value), nil
            phase("paused", "blocked", "Physical outcome reconciled; explicit Resume required", true)
        else
            if runner then runner.stop() end
            phase("paused", "", "Survey position verified; explicit Resume or Cancel required", true)
        end
        return true
    end
    local function inventory()
        local items, _, _, empty, reserved, fingerprints, first, free = inventory_snapshot(turtle, m.parameters.demolition)
        return first, empty, free, items, reserved, fingerprints
    end
    function self.progress()
        if not m then return end
        local observed = self.unfinished() and s.location or m.home
        local path = shortcut or detour or m.navigation
        local remaining = #m.route
        if path and path.route and path.goal and equal(path.goal, m.home.position) then
            remaining = #path.route - path.offset
        end
        return {id = m.id, revision = m.revision, steps = m.steps,
            request_home = m.state == "returning" and home_request and true or nil,
            return_remaining = m.state == "returning" and remaining or nil,
            demolition = m.parameters.demolition and m.parameters.demolition.digest,
            delivered = m.delivered, unloaded = m.unloaded, fitted = m.fitted, poured = m.poured and true or nil,
            placement = copy(m.placement),
            plan_revision = m.plan_protocol == 1 and (m.coverage_plan and m.coverage_plan.revision or 0) or nil,
            navigation_index = m.navigation and m.navigation.scanning and m.navigation.index or nil,
            navigation_blocked = copy(m.navigation and m.navigation.blocked or m.obstruction),
            navigation_route = m.navigation and copy(m.navigation.last_route) or nil,
            directive_revision = m.directive_revision, execution_lease_id = m.execution_lease_id,
            state = m.state, event = m.event, detail = m.detail, position = copy(observed.position),
            heading = observed.heading, cursor = m.cursor, scan_index = m.cursor}
    end
    self.status = self.progress
    function self.acknowledge(control)
        if m and not self.unfinished() and type(control) == "table" and control.id == m.id and
            control.state == m.state and control.ack_revision == m.revision and m.terminal_ack_revision ~= m.revision then
            m.terminal_ack_revision = m.revision
            save()
        end
    end
    function self.terminal_acknowledged()
        return m and not self.unfinished() and m.terminal_ack_revision == m.revision
    end
    local function equipped()
        if type(turtle.getEquippedLeft) ~= "function" or type(turtle.getEquippedRight) ~= "function" then return false end
        local a, b = turtle.getEquippedLeft(), turtle.getEquippedRight()
        a, b = a and a.name, b and b.name
        local recipe = m.parameters.demolition and recipes[m.parameters.demolition.recipe]
        if m.parameters.demolition and m.parameters.demolition.harvest == lava and m.home.dimension ~= "minecraft:overworld" then return false end
        if recipe and recipe.portal then
            if m.parameters.demolition.recipe == "portal_ignite" and
                a ~= "advancedperipherals:geo_scanner" and b ~= "advancedperipherals:geo_scanner" then return false end
            return m.home.dimension == recipe.portal and (a == "advancedperipherals:chunk_controller" or
                b == "advancedperipherals:chunk_controller")
        end
        if recipe and recipe.tool then return factory.side(a or "empty", b or "empty", recipe.tool) ~= nil end
        local tool = m.parameters.demolition and (m.parameters.demolition.recipe and "minecraft:crafting_table" or
            "minecraft:diamond_pickaxe") or "advancedperipherals:geo_scanner"
        return (a == tool and b == "advancedperipherals:chunk_controller") or
            (b == tool and a == "advancedperipherals:chunk_controller")
    end
    function self.update_ready(control)
        return self.unfinished() and m.state == "paused" and not m.cancel_requested and not s.intent and
            not m.payload and not (m.navigation and m.navigation.payload) and
            m.route == "" and trusted(s.location) and same_home(s.location, m.home) and
            m.event ~= "verification_required" and equipped() and
            (not m.parameters.demolition or (m.unloaded and not inventory())) and
            (control == nil or (type(control) == "table" and control.id == m.id and control.command == "pause" and
                control.state == "paused" and not control.cancel_requested and control.ack_revision == m.revision and
                same_parameters(control.parameters, m.parameters) and same_home(control.home, m.home)))
    end
    function self.update_checkpoint(control)
        if self.update_ready(control) then
            return {module = "survey", id = m.id, revision = m.revision, location = copy(s.location),
                demolition = m.parameters.demolition and true or nil,
                crop = m.parameters.demolition and crops[m.parameters.demolition.harvest] ~= nil,
                rice = factory.needs_rice(m.parameters.demolition),
                casting = m.parameters.demolition and m.parameters.demolition.harvest == lava,
                ignition = factory.ignition(m.parameters.demolition),
                portal = m.parameters.demolition and (m.parameters.demolition.recipe == "portal_send" or
                    m.parameters.demolition.recipe == "portal_collect"),
                slime = m.parameters.demolition and (m.parameters.demolition.recipe == "rice_block" or
                    m.parameters.demolition.recipe == "rice_unpack"),
                agriculture = factory.agriculture(m.parameters.demolition),
                field = field(m.parameters.demolition) ~= nil or (m.parameters.demolition and m.parameters.demolition.recipe == "farm_hoe"),
                peat = field(m.parameters.demolition) and m.parameters.demolition.harvest:match("^regions_unexplored:peat_") ~= nil,
                bed = m.parameters.demolition and (m.parameters.demolition.bed or
                    m.parameters.demolition.harvest == bed or m.parameters.demolition.recipe == "farm_bed"),
                empty_depot = m.parameters.demolition and m.parameters.demolition.delivery and
                    not m.parameters.demolition.delivery.port and m.parameters.demolition.delivery.initial == 0,
                depot_topup = m.parameters.demolition and m.parameters.demolition.delivery and
                    not m.parameters.demolition.delivery.port and not m.parameters.demolition.delivery.pickup and
                    (m.parameters.demolition.delivery.initial or 0) > 0,
                workbench_freight = m.parameters.demolition and m.parameters.demolition.delivery and
                    m.parameters.demolition.delivery.item == "minecraft:crafting_table",
                depot_merge = m.parameters.demolition and m.parameters.demolition.delivery and m.parameters.demolition.delivery.merge,
                warehouse = m.parameters.demolition and m.parameters.demolition.delivery and m.parameters.demolition.delivery.warehouse,
                bay = m.parameters.demolition and m.parameters.demolition.bay,
                fitting = factory.fitting(m.parameters.demolition),
                equipment = factory.needs_equipment(m.parameters.demolition),
                inspections = m.parameters.demolition and m.parameters.demolition.inspections,
                storage = m.parameters.demolition and (m.parameters.demolition.storage or
                    m.parameters.demolition.recipe == "pane_set" or m.parameters.demolition.recipe == "pack_iron" or
                    m.parameters.demolition.wire and m.parameters.demolition.wire.central and
                    m.parameters.demolition.wire.moves[1].from == "top"),
                factory = m.parameters.demolition and m.parameters.demolition.factory,
                direct = m.parameters.demolition and m.parameters.demolition.wire and m.parameters.demolition.wire.direct,
                central = m.parameters.demolition and (m.parameters.demolition.central or
                    m.parameters.demolition.wire and m.parameters.demolition.wire.central),
                building = m.parameters.demolition and m.parameters.demolition.building}
        end
    end
    local function safe()
        if not trusted(s.location) or s.intent then self.pause("Verify survey position and heading before Resume", true); return end
        if m.parameters.demolition then
            if not equipped() then self.pause(m.parameters.demolition.recipe and "Workbench and chunk controller required" or
                "Equipped diamond pickaxe and chunk controller required"); return end
            if not inside(s.location.position, m.parameters.travel_bounds) then self.pause("Outside claimed zone", true); return end
            return true
        end
        if not equipped() then self.pause("Equipped Geo Scanner and chunk controller required; no equipment swapping"); return end
        local scanner = deps.peripheral and deps.peripheral.find and deps.peripheral.find("geo_scanner")
        if not scanner or type(scanner.scanBlocks) ~= "function" then self.pause("Geo Scanner scanBlocks API unavailable"); return end
        if not inside(s.location.position, m.parameters.travel_bounds) then self.pause("Outside approved travel bounds", true); return end
        return true
    end
    local function confirmed_air(found, reason, side)
        return found == false and reason == "No block to inspect" and
            not (deps.peripheral and deps.peripheral.isPresent and deps.peripheral.isPresent(side or "bottom"))
    end
    local function cleared(detail)
        if remote.retry_index ~= nil then
            m.placement = {index = remote.retry_index, step = m.steps, result = "fixed", reason = ""}
            if m.open_targets then m.open_targets[tostring(remote.retry_index)] = nil end
            checked_floor = nil
            runner.stop()
        else m.cursor = m.cursor + 1 end
        m.event, m.detail, m.streak = "", detail, nil
        detour_attempts = 0
    end
    local function missed(reason)
        m.placement = {index = remote.retry_index or m.cursor, step = m.steps, result = "miss",
            reason = string.sub(reason, 1, 80)}
        if not remote.retry_index then
            m.open_targets = m.open_targets or {}
            m.open_targets[tostring(m.cursor)] = copy(s.intent.target)
            m.cursor = m.cursor + 1
        end
        m.streak = (m.streak or 0) + 1
        checked_floor = nil
        m.detail = "Placement missed: " .. m.placement.reason
        if m.streak >= 3 then
            m.state, m.event, m.detail = "paused", "blocked", "Three consecutive misses. " .. m.detail
        end
        runner.stop()
    end
    local function action(name, after, route, execute, evidence)
        if m.steps >= 1000000 then self.pause("Survey total action budget exhausted"); return end
        local fuel = turtle.getFuelLevel()
        if fuel ~= "unlimited" and (type(fuel) ~= "number" or fuel < #m.route) then
            self.pause("Insufficient fuel for retained safe return"); return
        end
        if not runner.ready(remote, m.steps) then return end
        s.intent = {module = "survey", id = m.id, action = name, before = copy(s.location), after = copy(after),
            route_before = m.route, route_after = route, steps = m.steps,
            directive_revision = remote.directive_revision, scan_index = m.cursor,
            navigation_index = m.navigation and m.navigation.scanning and m.navigation.index or nil,
            execution_lease_id = remote.execution_lease and remote.execution_lease.id}
        if evidence then for k, v in pairs(evidence) do s.intent[k] = v end end
        save()
        local lease = runner.take(remote, m.steps)
        if not lease then s.intent = nil; save(); return end
        local ok, result, detail = pcall(execute)
        if not ok then
            s.location.confidence = "uncertain"
            self.pause("Survey action outcome uncertain: " .. tostring(result), true)
            error("Survey action outcome uncertain; retained intent", 0)
        end
        if name == "deliver" or name == "collect" then
            local intent = s.intent
            if not result or not delivered(intent, intent.amount) then
                self.pause("Delivery uncertain; verify cargo and destination", true); return
            end
            m.steps, m.execution_lease_id, s.intent = m.steps + 1, lease, nil
            if name == "collect" or intent.stock + intent.amount == m.parameters.demolition.delivery.quantity then
                cleared("Verified depot stock")
            else
                m.detail = "Delivered " .. intent.amount .. " items; restocking"
            end
            runner.stop()
            flush()
            return
        end
        if name == "mergeBay" then
            local _, _, _, amount = merge_plan(m.parameters.demolition.delivery, s.intent.counts)
            if result == amount and merge_matches(s.intent, true) then
                m.steps, m.execution_lease_id, s.intent = m.steps + 1, lease, nil
                runner.stop()
                phase("running", "", "Combined public stacks; verifying before pickup")
            elseif result == 0 and merge_matches(s.intent, false) then
                s.intent = nil
                self.pause("Chest refused consolidation; collect a smaller stack")
            else self.pause("Public chest merge uncertain; verify slots", true) end
            return
        end
        if name == "stageSlot" then
            if result == s.intent.count and staged_slot(s.intent, true) then
                m.steps, m.execution_lease_id, s.intent = m.steps + 1, lease, nil
                phase("running", "", "Moved required stack to front of home inventory")
            elseif result == 0 and staged_slot(s.intent, false) then
                s.intent = nil
                self.pause("Inventory refused internal transfer; move required stack to front")
            else self.pause("Inventory staging uncertain; reconcile chest slots", true) end
            return
        end
        if name == "station" then
            if result and slots_match(s.intent.expected) then
                finish_station(s.intent)
            elseif not result and slots_match(s.intent.initial) then
                s.intent = nil
                self.pause("Workbench action refused: " .. tostring(detail))
                return
            else
                self.pause("Workbench outcome differs from expected inventory; inspect before recovery", true)
                return
            end
            m.steps, m.execution_lease_id, s.intent = m.steps + 1, lease, nil
            flush()
            return
        end
        if name == "transferTo" and not transfer_matches(s.intent, result and s.intent.amount or 0) then
            self.pause("Inventory transfer inconsistent; reconcile stacks before recovery", true)
            return
        end
        m.steps, m.execution_lease_id = m.steps + 1, lease
        if m.parameters.demolition then m.unloaded = false end
        if name == "pour" or name == "reclaim" then
            local changed = cast_result(s.intent, result)
            if changed == nil then
                m.steps = s.intent.steps
                self.pause("Casting uncertain; verify cell and bucket", true); return
            elseif not changed then
                s.intent = nil
                self.pause("Bucket action refused; check casting cell"); return
            end
            m.event, m.detail = "", m.poured and "Water placed; recovering bucket" or "Water recovered; resurvey before mining"
            runner.stop()
        elseif name == "till" then
            if not result or not hoe_at(turtle, s.intent.slot, 1) then
                m.steps = s.intent.steps
                self.pause("Hoe use uncertain; verify damage and resurvey soil", true); return
            end
            cleared("Verified one hoe use; resurvey for hydrated farmland")
            runner.stop()
        elseif name == "sow" then
            local found, block = turtle.inspectDown()
            if not result or not found or not planted(block, field(m.parameters.demolition)) or
                turtle.getItemCount(s.intent.slot) ~= 0 then
                m.steps = s.intent.steps
                self.pause("Planting uncertain; reconcile seed and crop", true); return
            end
            m.sow = nil
            cleared("Verified planted crop")
            runner.stop()
        elseif name == "fill" then
            if result and factory.bucket(turtle, s.intent.slot, "minecraft:water_bucket") then
                m.filled, m.detail = s.intent.slot, "Bucket filled; checking source regeneration"
            else
                m.steps = s.intent.steps
                self.pause("Water withdrawal uncertain; reconcile bucket before recovery", true); return
            end
            runner.stop()
        elseif name:match("^place") then
            local found, block = turtle["inspect" .. name:sub(6)]()
            if result and found and matches_build(block, s.intent.target.state) and
                turtle.getItemCount(s.intent.slot) == s.intent.count - 1 then
                cleared("Verified placement")
            elseif result == false and detail == "Cannot place block here" and not m.parameters.demolition.bay and not machines[placements[s.intent.target.state].item] and
                confirmed_air(found, block, name == "place" and "front" or name == "placeUp" and "top" or "bottom") and
                turtle.getItemCount(s.intent.slot) == s.intent.count then
                missed(detail)
            else
                m.state, m.event, m.detail = "paused", "blocked", "Placement not confirmed: " .. s.intent.target.state
                runner.stop()
            end
        elseif name == "suckDown" and result then
            local item = turtle.getItemDetail(s.intent.slot)
            if not item or item.name ~= s.intent.item or item.nbt ~= s.intent.nbt or not int(item.count, 1, s.intent.count) then
                m.state, m.event, m.detail = "paused", "blocked", "Cannot verify material withdrawal"
            else
                m.event, m.detail = "", "Withdrew " .. item.count .. " " .. item.name
            end
            runner.stop()
        elseif name == "digDown" and (result or (result == false and detail == "Nothing to dig here")) then
            local d = m.parameters.demolition
            if crops[d.harvest] and (not result or not crop_drops(d.harvest, s.intent.counts, inventory_snapshot(turtle, d))) then
                m.state, m.event, m.detail = "paused", "blocked", "Crop yield changed; verify drops and return home"
                runner.stop()
            elseif field(d) and confirmed_air(turtle.inspectDown()) then
                m.sow, m.detail = copy(s.intent.target), "Harvested; replanting retained seed"
                runner.stop()
            elseif confirmed_air(turtle.inspectDown()) then
                cleared(result and "Verified removal" or "Target already clear")
            else
                m.state, m.event, m.detail = "paused", "blocked", "Removal not confirmed; review target"
                runner.stop()
            end
        elseif result then
            s.location, m.route = after, route
            s.location.confidence = "tracked"
            if name == "dropDown" then
                local moved = s.intent.count - turtle.getItemCount(s.intent.slot)
                if moved <= 0 then
                    m.state, m.event, m.detail = "paused", "blocked", "No transfer measured; check home inventory"
                else
                    m.delivered, m.event, m.detail = m.delivered + moved, "", "Deposited " .. moved .. " items"
                end
                runner.stop()
            elseif name == "scan" then
                local encoded, data = pcall(M.encode, result, deps.encode)
                if not encoded then
                    s.intent = nil
                    m.last_scan_ms = deps.now()
                    self.pause("Invalid scanner result: " .. tostring(data)); return
                end
                local payload = {data = data, digest = deps.hash.digest(data), origin = copy(s.location.position), part = 1}
                if m.navigation and m.navigation.scanning then m.navigation.payload = payload
                else m.payload = payload end
                m.last_scan_ms, m.state, m.event = deps.now(), "uploading", "scanned"
                runner.stop()
            else
                local path = shortcut or m.navigation or detour
                if path and path.route and vectors[path.route:sub(path.offset + 1, path.offset + 1)] and
                    not equal(s.intent.before.position, after.position) then
                    path.offset = path.offset + 1
                end
                m.event, m.detail = "", ""
            end
        else
            m.state, m.event, m.detail = "paused", "blocked", string.sub(name .. " failed: " .. tostring(detail), 1, 256)
            runner.stop()
        end
        s.intent = nil
        flush()
    end
    local function turn(heading)
        if s.location.heading == heading then return false end
        local right = (headings[heading] - headings[s.location.heading]) % 4
        local name = right == 3 and "turnLeft" or "turnRight"
        local after = copy(s.location)
        after.heading = names[(headings[after.heading] + (name == "turnLeft" and 3 or 1)) % 4 + 1]
        action(name, after, m.route, turtle[name])
        return true
    end
    local function move(direction, returning, climb_if_blocked, checking_floor)
        gap = nil
        if facing[direction] and turn(facing[direction]) then return end
        local suffix = direction == "U" and "Up" or direction == "D" and "Down" or ""
        local name = suffix == "" and "forward" or suffix:lower()
        local after, v = copy(s.location), vectors[direction]
        local p = after.position
        p.x, p.y, p.z = p.x + v[1], p.y + v[2], p.z + v[3]
        if not inside(p, m.parameters.travel_bounds) then self.pause("Movement exceeds approved travel bounds"); return end
        local found, block
        local page = remote.work_page
        local target = m.parameters.demolition and m.parameters.demolition.building and m.state ~= "returning" and
            page and page.targets[(remote.retry_index or m.cursor) - page.offset + 1]
        local delivery = m.parameters.demolition and m.parameters.demolition.delivery
        -- A turtle occupying the crop cell can turn the farmland back into dirt.
        local crop = field(m.parameters.demolition)
        if crop and crop.seed and equal(p, m.parameters.bounds.max) then
            self.pause("Route crosses the protected crop cell"); return
        end
        if permitted(p, m.parameters, m.home.position) and
            (checking_floor or not equal(p, target) or delivery and delivery.port == "restock") then
            found, block = turtle["inspect" .. suffix]()
        else
            -- Use the same bounded reroute as a physical obstruction, without entering a reserved cell.
            found, block = true, {name = "reserved team corridor"}
        end
        if type(found) ~= "boolean" or (found and (type(block) ~= "table" or type(block.name) ~= "string")) or
            (not found and block ~= "No block to inspect") then self.pause("Cannot verify non-destructive destination"); return end
        if found then
            if shortcut then
                shortcut = nil
                shortcut_blocked = m.parameters.demolition ~= nil
                if not m.navigation and not m.parameters.demolition then
                    phase("returning", "", "Shortcut obstructed; retracing recorded route")
                    return
                end
            end
            if m.navigation then
                m.navigation.blocked = copy(p)
                m.navigation.route, m.navigation.offset = nil, nil
                phase("running", "", "Observed obstruction; requesting a new CMS route")
            elseif m.parameters.demolition and remote.detour_protocol == 1 then
                if detour_attempts >= 64 then self.pause("CMS detour limit reached; review travel obstacles"); return end
                detour_attempts = detour_attempts + 1
                detour, m.obstruction = nil, copy(p)
                phase(m.state, "", string.format("Requesting CMS route around %s at %d,%d,%d", block.name, p.x, p.y, p.z))
                runner.stop()
            elseif climb_if_blocked then move("U", false)
            elseif m.parameters.demolition then self.pause("Travel blocked by " .. block.name .. " at " ..
                p.x .. "," .. p.y .. "," .. p.z .. "; review before resuming")
            else self.pause("Blocked/inaccessible survey viewpoint; no digging permitted") end
            return
        end
        local fuel = turtle.getFuelLevel()
        if not m.navigation and fuel ~= "unlimited" and
            (type(fuel) ~= "number" or fuel < (returning and #m.route or #m.route + 2)) then
            self.pause("Insufficient fuel for exact safe return"); return
        end
        local route = returning and m.route:sub(1, -2) or m.route .. direction
        if m.navigation or (m.parameters.demolition or shortcut) and not returning then
            if equal(p, m.home.position) then route = ""
            elseif m.route:sub(-1) == inverse[direction] then route = m.route:sub(1, -2) end
        end
        if #route > 16384 then self.pause("Survey return-route budget reached"); return end
        if m.navigation and fuel ~= "unlimited" and (type(fuel) ~= "number" or fuel < 1 + #route) then
            self.pause("Insufficient fuel for this move and recorded safe return"); return
        end
        action(name, after, route, turtle[name])
    end
    local function accept_route(path, plan, goal)
        if type(plan.route) ~= "string" or #plan.route > 16384 or plan.route:find("[^NESWUD]") then
            error("Invalid CMS navigation route", 0)
        end
        local p = copy(s.location.position)
        for direction in plan.route:gmatch(".") do
            local v = vectors[direction]
            p.x, p.y, p.z = p.x + v[1], p.y + v[2], p.z + v[3]
            if not permitted(p, m.parameters, m.home.position) then error("CMS route leaves approved travel bounds", 0) end
        end
        if not equal(p, goal) then error("CMS route does not reach module destination", 0) end
        local fuel = turtle.getFuelLevel()
        if equal(goal, m.home.position) and fuel ~= "unlimited" and
            (type(fuel) ~= "number" or fuel < #plan.route) then
            self.pause("Insufficient fuel for CMS return route"); return false
        end
        path.route, path.offset, path.awaiting_plan = plan.route, 0, nil
        return true
    end
    local function follow_route(path)
        local direction = path.route:sub(path.offset + 1, path.offset + 1)
        if not vectors[direction] then error("CMS route exhausted away from destination", 0) end
        move(direction, false)
    end
    local function begin_return(reason)
        detour, m.obstruction, shortcut, home_request, shortcut_blocked = nil, nil, nil, nil, nil
        local p, home = s.location.position, m.home.position
        local distance = math.abs(p.x - home.x) + math.abs(p.y - home.y) + math.abs(p.z - home.z)
        if distance > 0 and #m.route > distance then
            home_request = m.revision + 1
            runner.stop()
        end
        phase("returning", "", reason)
    end
    local function shortcut_home()
        if home_request then
            if remote.ack_revision < home_request then runner.stop(); return true end
            home_request = nil
            local plan, fuel = remote.home_plan, turtle.getFuelLevel()
            -- Reserve enough to reverse every new move and still retrace the original path.
            if type(plan) == "table" and plan.revision == remote.ack_revision and
                point(plan.origin) and equal(plan.origin, s.location.position) and
                point(plan.goal) and equal(plan.goal, m.home.position) and type(plan.route) == "string" and
                #plan.route > 0 and #plan.route <= 1024 and #plan.route < #m.route and #m.route + #plan.route <= 16384 and
                m.steps + 3 * (#m.route + 2 * #plan.route) + 64 < 1000000 and
                (fuel == "unlimited" or type(fuel) == "number" and fuel >= #m.route + 2 * #plan.route) then
                shortcut = {goal = copy(m.home.position)}
                if not accept_route(shortcut, plan, m.home.position) then return true end
                if m.navigation then
                    m.navigation.goal, m.navigation.route, m.navigation.offset = copy(m.home.position), nil, nil
                end
                phase("returning", "", "CMS shortcut home: " .. #plan.route .. " moves instead of " .. #m.route)
                return true
            else
                phase("returning", "", "Following recorded route home")
            end
        end
        if not shortcut then return false end
        follow_route(shortcut)
        return true
    end
    local function approach(goal)
        local a, p = m.parameters.approach, s.location.position
        if not a or not approaching(p, m.parameters) or approaching(goal, m.parameters) then return false end
        if p.y < a.low or p.y > a.high then move(p.y < a.low and "U" or "D", false)
        elseif p[a.axis] ~= goal[a.axis] then
            if a.axis == "x" then move(p.x < goal.x and "E" or "W", false)
            else move(p.z < goal.z and "S" or "N", false) end
        elseif a.axis == "x" then move(p.z < goal.z and "S" or "N", false)
        else move(p.x < goal.x and "E" or "W", false) end
        return true
    end
    local function navigate(goal)
        if equal(s.location.position, goal) then return true end
        local n = m.navigation
        if not equal(n.goal, goal) then
            n.goal, n.route, n.offset, n.scanning, n.awaiting_plan, n.blocked = copy(goal), nil, nil, nil, nil, nil
            save()
        end
        local plan = remote.navigation_plan
        if not n.route and not n.scanning and not n.blocked and type(plan) == "table" and
            plan.scan_index == n.index - 1 and plan.revision == n.plan_revision and
            equal(plan.origin, s.location.position) and equal(plan.goal, goal) then
            if plan.status ~= "route" then
                if plan.coverage_gap then
                    if not inside(plan.coverage_gap, m.parameters.bounds) then error("Invalid coverage gap", 0) end
                    self.pause(string.format("Survey coverage gap near %d, %d, %d: %s", plan.coverage_gap.x,
                        plan.coverage_gap.y, plan.coverage_gap.z, plan.status == "unreachable" and
                        "no reachable scan viewpoint within approved travel bounds" or "replacement planning budget reached"))
                    return
                end
                self.pause(plan.status == "unreachable" and
                    "No route within approved travel bounds using observed blockers; intervention required" or
                    "CMS path search budget reached; no conclusion that the destination is unreachable")
                return
            end
            if not accept_route(n, plan, goal) then return end
            n.last_route = {scan_index = plan.scan_index, revision = plan.revision}
            phase(equal(goal, m.home.position) and "returning" or "running", "",
                "Using CMS obstacle route; " .. #plan.route .. " planned moves")
            runner.stop(); return
        end
        if n.route then follow_route(n); return end
        if not n.scanning and not n.blocked then
            if n.awaiting_plan then return end
            if approach(goal) then return end
            local p = s.location.position
            local direction = equal(goal, m.home.position) and inverse[m.route:sub(-1)] or
                (p.x ~= goal.x and (p.x < goal.x and "E" or "W") or
                p.z ~= goal.z and (p.z < goal.z and "S" or "N") or (p.y < goal.y and "U" or "D"))
            move(direction, false); return
        end
        if n.index >= 256 then self.pause("Navigation observation budget reached; review travel bounds and destination"); return end
        local new_scan = not n.scanning
        if new_scan then
            n.scanning, n.origin = true, copy(s.location.position)
        end
        if new_scan or m.state ~= "scanning" or m.event ~= "scan_ready" then
            phase("scanning", "scan_ready", "Observing full scanner range for CMS route planning")
            runner.stop(); return
        end
        if remote.ack_revision ~= m.revision or deps.now() - m.last_scan_ms < 2000 then runner.stop(); return end
        local scanner = deps.peripheral.find("geo_scanner")
        action("scan", copy(s.location), m.route, function() return scanner.scanBlocks(8) end)
    end
    local function storage()
        local api = deps.peripheral
        local chest = api and api.wrap and api.wrap("bottom")
        if not chest or not chest.list or not chest.size or not (chest.pushItems or chest.pullItems or
            (api.hasType and api.hasType("bottom", "inventory"))) then
            self.pause("Verified inventory directly below home required"); return
        end
        return chest
    end
    local function leaf_state(state)
        if not state:match("_leaves%[") then return state end
        return (state:gsub("([%[,])distance=%d+,?", "%1"):gsub(",%]", "]"):gsub("%[%]", ""))
    end
    local function reroute(goal)
        if equal(s.location.position, goal) then detour, m.obstruction = nil, nil; return false end
        if detour and not equal(detour.goal, goal) then detour = nil end
        if detour then follow_route(detour); return true end
        if not m.obstruction then return false end
        local plan = remote.detour
        if type(plan) ~= "table" or plan.revision ~= remote.ack_revision or
            not equal(plan.origin, s.location.position) or not equal(plan.goal, goal) then
            self.pause("Missing or mismatched CMS detour; review before resuming"); return true
        end
        if shortcut_blocked and equal(goal, m.home.position) and
            (plan.status == "unreachable" or plan.status == "budget_exhausted") then
            shortcut_blocked, m.obstruction = nil, nil
            phase("returning", "", "Shortcut blocked; retracing recorded route")
            return true
        end
        if plan.status ~= "route" then
            self.pause(plan.status == "unreachable" and "No CMS route inside approved travel bounds" or
                "CMS route planning budget reached; review before resuming"); return true
        end
        detour = {goal = copy(goal)}
        shortcut_blocked = nil
        if accept_route(detour, plan, goal) then
            m.obstruction = nil
            phase(m.state, "", "Using CMS obstacle route; " .. #plan.route .. " planned moves")
            runner.stop()
        end
        return true
    end
    local function supply(required, items, empty, fingerprints, supplies)
        local d = m.parameters.demolition
        local chest = storage()
        if not chest then return end
        if m.parameters.demolition.storage then
            for _, stack in pairs(chest.list()) do
                if protected_machine(stack, d) then self.pause("Protected machine in supply inventory"); return end
            end
        end
        -- A running machine can consume stock between trips. Charge it in one drop.
        local delivery = m.parameters.demolition.delivery
        local function withdraw(first)
            if not empty then self.pause("Cannot reach " .. required .. " in first 16 stacks; return supplies"); return end
            if not turtle.select(empty) then self.pause("Cannot select material slot"); return end
            local count = (d.harvest == factory.water or m.sow) and first.name == required and 1 or math.min(64, first.count)
            action("suckDown", copy(s.location), "", function() return turtle.suckDown(count) end,
                {slot = empty, item = first.name, nbt = first.nbt, count = count})
        end
        -- Only batch a dedicated page load. Mixed storage keeps the normal staging rules.
        if not delivery and type(supplies) == "table" and supplies[required] then
            local stacks, counts, slots, plain = chest.list(), {}, 0, true
            local function count(name, amount, tagged)
                slots = slots + 1
                counts[name] = (counts[name] or 0) + amount
                if tagged or not int(supplies[name], 1, 64) or counts[name] > supplies[name] then plain = false end
            end
            for _, item in ipairs(items) do count(item.item, item.count, fingerprints[item.slot]) end
            local first
            for slot = 1, chest.size() do
                local stack = stacks[slot]
                if stack then
                    first = first or stack
                    count(stack.name, stack.count, stack.nbt)
                end
            end
            if plain and slots <= 16 and counts[required] then
                if not first then
                    m.loading = nil
                    phase("running", "", "Loaded building supplies")
                    return
                end
                withdraw(first)
                return
            end
        end
        local minimum = delivery and (delivery.port or not delivery.pickup and (delivery.initial or 0) > 0)
            and (delivery.quantity - (delivery.initial or 0)) or 1
        local keep, extra
        for _, item in ipairs(items) do
            if not keep and item.item == required and item.count >= minimum and factory.matches_item(d, required, fingerprints[item.slot]) then keep = item.slot
            else extra = item end
        end
        if not keep then
            local stacks, available, first, preceding = chest.list(), false, nil, 0
            for slot = 1, chest.size() do
                local stack = stacks[slot]
                if stack then
                    first = first or stack
                    if stack.name == required and stack.count >= minimum and factory.matches_item(d, required, stack.nbt) then available = slot; break end
                    preceding = preceding + 1
                end
            end
            if not available then
                self.pause(minimum > 1 and ("Need one stack of " .. minimum .. " " .. required) or ("Missing at home: " .. required))
                return
            end
            if preceding >= 16 and not stacks[1] and chest.pushItems and stacks[available].count <= 64 then
                local found, block = turtle.inspectDown()
                if not found or block.name:match("^sophisticatedstorage:") then
                    self.pause("Deep supply requires separate staging; return held stacks"); return
                end
                local count = stacks[available].count
                action("stageSlot", copy(s.location), "", function()
                    return chest.pushItems("bottom", available, count, 1)
                end, {source = available, count = count, item = required})
                return
            end
            -- suckDown cannot address a chest slot. Stage at most the turtle's free slots.
            withdraw(first)
        elseif extra then
            if not turtle.select(extra.slot) then self.pause("Cannot return staged supplies"); return end
            action("dropDown", copy(s.location), "", turtle.dropDown,
                {slot = extra.slot, count = extra.count, item = extra.item})
        else
            m.loading = nil
            phase("running", "", "Loaded " .. required)
        end
    end
    local function station(control)
        local d = m.parameters.demolition
        local recipe, stage = recipes[d.recipe], m.stage or 0
        if not same_home(s.location, m.home) or control.scan_count ~= d.count or m.route ~= "" or
            not int(stage, 0, #recipe + 1) or not recipe.tool and not recipe.portal and not turtle.craft then
            self.pause("Station or workbench mismatch"); return
        end
        if m.state == "paused" then phase("running", "", "Crafting resumed"); return end
        if d.recipe == "portal_ignite" then
            factory.ignite(turtle, deps.peripheral, m, control, action, self.pause, phase, runner, deps.now)
            return
        end
        if recipe.portal then
            factory.portal(turtle, deps.peripheral, m, control, action, self.pause, phase, runner)
            return
        end
        if recipe.tool then
            factory.prepare(turtle, deps.peripheral, workbench_slots(), m, control, action, self.pause, phase, runner, same_contents)
            return
        end
        local turtle = d.below and factory.below(turtle) or turtle
        local chest = deps.peripheral.wrap(d.below and "bottom" or "front")
        if not chest or not chest.list or not chest.size or not (chest.pushItems or chest.pullItems) then
            self.pause("Face the verified supply inventory"); return
        end
        local slots = workbench_slots()
        if d.wire then
            local v = d.wire.moves and d.wire.moves[m.cursor + 1] or d.wire
            for _, item in ipairs(slots) do
                if item then self.pause("Empty the wired controller before transfer"); return end
            end
            if m.cancel_requested or control.command == "return" or m.cursor == d.count then
                m.unloaded = true
                phase(m.cancel_requested and "cancelled" or (m.cursor == d.count and "completed" or "paused"),
                    "arrived", m.cursor == d.count and "Verified wired transfer" or "No wired transfer")
                runner.stop(); return
            end
            if not slots_match({moved = 0}) then
                self.pause("Check wired endpoints, stock and destination capacity"); return
            end
            action("station", copy(s.location), "", function()
                local modem = factory.network(deps.peripheral, d.wire)
                if d.wire.moves then return factory.move(modem, v), "Network transfer count mismatch" end
                local moved = modem.callRemote(v.from, "pushItems", v.to, v.sourceSlot, v.quantity, v.destinationSlot)
                return moved == v.quantity, "Wired transfer count mismatch"
            end, {initial = {moved = 0}, expected = {moved = v.quantity}, finished = true, next_stage = 0,
                description = "Transferred " .. v.quantity .. " " .. v.item})
            return
        end
        local function perform(slot, description, next_stage, expected, execute, finished)
            if not turtle.select(slot) then self.pause("Cannot select workbench slot"); return end
            action("station", copy(s.location), "", execute, {initial = slots, expected = expected,
                description = description, next_stage = next_stage, finished = finished})
        end
        local function deposit(i, finished)
            local expected = copy(slots)
            expected[i] = false
            perform(i, "Stored " .. slots[i][2] .. " " .. slots[i][1], finished and 0 or stage,
                expected, function() return turtle.drop(slots[i][2]) end, finished)
        end
        if m.cancel_requested or control.command == "return" or m.cursor == d.count then
            for i, item in ipairs(slots) do if item then deposit(i, false); return end end
            m.unloaded, m.stage = true, 0
            phase(m.cancel_requested and "cancelled" or (m.cursor == d.count and "completed" or "paused"),
                "arrived", "Workbench empty; inventory returned")
            runner.stop(); return
        end
        if d.recipe == "stage_supply" then
            local slot = 1
            while slots[slot] do slot = slot + 1 end
            if slot > d.count or slot > 16 then
                self.pause("Holding supply stacks; Return to restore after collection"); return
            end
            local items = chest.list()
            for i = 1, chest.size() do
                local item = items[i]
                if item then
                    if item.nbt or item.count > 64 then self.pause("Protected or oversized stack"); return end
                    local expected = copy(slots)
                    expected[slot] = {item.name, item.count, ""}
                    perform(slot, "Holding " .. item.name, 0, expected, function() return turtle.suck(item.count) end)
                    return
                end
            end
            self.pause("Supply inventory empty; Return to restore stacks"); return
        end
        if recipe.components and stage < 2 then
            if d.recipe == "farm_bed" and slots[3] and not hoe_at(turtle, 3, 0) then
                self.pause("Need one fresh stone hoe"); return
            end
            factory.assemble(turtle, recipe, slots, stage, chest, perform, deposit, self.pause)
            return
        end
        if stage == 0 then
            local have = slots[1] and slots[1][2] or 0
            if slots[1] and (slots[1][1] ~= recipe.input or slots[1][3] ~= "" or have > recipe.amount) then
                self.pause("Unexpected workbench input"); return
            end
            if have == recipe.amount then
                for i = 2, 16 do if slots[i] then deposit(i, false); return end end
                m.stage = 1
                stage = 1
            else
                local items, available, first = chest.list(), have, nil
                for i = 1, chest.size() do
                    local item = items[i]
                    if item then
                        first = first or item
                        if item.name == recipe.input and not item.nbt then available = available + item.count end
                    end
                end
                if available < recipe.amount then
                    self.pause("Missing " .. (recipe.amount - available) .. " " .. recipe.input); return
                end
                local slot, amount = 1, math.min(recipe.amount - have, first.count)
                if first.name ~= recipe.input or first.nbt then
                    slot, amount = 16, first.count
                    while slot > 1 and slots[slot] do slot = slot - 1 end
                    if slot == 1 or first.nbt or amount > 64 then
                        self.pause("Input beyond staging capacity or protected stack; return inventory"); return
                    end
                end
                local expected = copy(slots)
                expected[slot] = {first.name, amount + (slot == 1 and have or 0), ""}
                perform(slot, "Retrieved " .. first.name, 0, expected, function() return turtle.suck(amount) end)
                return
            end
        end
        local prior = recipe[stage - 1]
        local input, amount = prior and prior.output or recipe.input, prior and prior.count or recipe.amount
        local operation = recipe[stage]
        if not operation then
            if not slots[1] or slots[1][1] ~= input or slots[1][2] ~= amount or slots[1][3] ~= (m.fitted or "") then
                self.pause("Crafted output mismatch"); return
            end
            local r = recipe.remainder
            if r and slots[r.slot] then
                local item = slots[r.slot]
                if item[1] ~= r.item or item[2] ~= 1 or (r.damage and not hoe_at(turtle, r.slot, r.damage)) or
                    (not r.damage and item[3] ~= "") then self.pause("Unexpected craft remainder"); return end
                deposit(r.slot, false); return
            end
            for i = 2, 16 do if slots[i] then self.pause("Unexpected remaining components"); return end end
            deposit(1, true); return
        end
        local crafts, total, empty = amount / #operation.slots, 0, nil
        local grid = {}
        for _, i in ipairs(operation.slots) do
            grid[i] = true
            if not slots[i] then empty = i end
        end
        for i, item in ipairs(slots) do
            if item then
                if not grid[i] or item[1] ~= input or item[3] ~= "" or (i ~= 1 and item[2] ~= crafts) then
                    self.pause("Work grid differs from recipe"); return
                end
                total = total + item[2]
            end
        end
        if total ~= amount or not slots[1] then self.pause("Work grid count mismatch"); return end
        local expected = copy(slots)
        if empty then
            expected[1][2], expected[empty] = slots[1][2] - crafts, {input, crafts, ""}
            perform(1, "Arranging " .. input, stage, expected, function() return turtle.transferTo(empty, crafts) end)
        else
            for i = 1, 16 do expected[i] = false end
            expected[1] = {operation.output, operation.count, ""}
            perform(1, "Crafted " .. operation.output, stage + 1, expected, function() return turtle.craft(crafts) end)
        end
    end
    local function site_work(control)
        local d, p = m.parameters.demolition, s.location.position
        if control.scan_count ~= d.count or control.coverage_plan then self.pause("Demolition plan mismatch"); return end
        local first, empty, free, items, reserved, fingerprints = inventory()
        local pending = control.outstanding or 0
        local returning = control.command == "return" or m.cancel_requested or
            (m.cursor == d.count or pending >= 48 or m.repair_home) and not control.retry_index
        if m.state == "paused" then
            detour, m.obstruction, detour_attempts = nil, nil, 0
            m.streak = nil
            if control.retry_index then m.repair_home = nil end
            if same_home(s.location, m.home) then m.prepared, m.loading = false, nil end
            phase("running", "", "Work resumed explicitly"); return
        end
        -- Recover the placed source before leaving, including under a return/cancel lease.
        if m.poured then
            if cast_state(m.poured) ~= "water" or not turtle.select(m.poured) then
                self.pause("Verify placed water and empty bucket before return"); return
            end
            action("reclaim", copy(s.location), m.route, turtle.placeDown, {slot = m.poured})
            return
        end
        if not d.building and not returning and not m.unloading and m.prepared and control.command == "work" then
            if #m.route < 15000 and m.steps + 3 * #m.route + 64 < 1000000 then
                local source, destination, amount = next_stack(turtle, items, reserved, fingerprints)
                if source then
                    if not turtle.select(source.slot) then self.pause("Cannot select inventory source"); return end
                    action("transferTo", copy(s.location), m.route, function()
                        return turtle.transferTo(destination.slot, amount)
                    end, {slot = source.slot, destination = destination.slot, item = source.item,
                        nbt = fingerprints[source.slot], count = source.count, before_count = destination.count, amount = amount})
                    return
                end
            end
            if free < 3 and not m.loading or #m.route >= 15000 then
                m.unloading = true
                begin_return("Returning to unload and reset route"); return
            end
        end
        if returning or m.unloading or not m.prepared then
            if #m.route > 0 then
                if m.state ~= "returning" then
                    detour, m.obstruction, detour_attempts = nil, nil, 0
                    begin_return("Returning home"); return
                end
                if shortcut_home() then return end
                if reroute(m.home.position) then return end
                move(inverse[m.route:sub(-1)], true); return
            end
            detour, m.obstruction, detour_attempts, shortcut = nil, nil, 0, nil
            if not equal(p, m.home.position) then self.pause("Return journal differs from home", true); return end
            if turn(m.home.heading) then return end
            local chest = storage()
            if not chest then return end
            if first then
                local item = turtle.getItemDetail(first)
                if not item or not turtle.select(first) then self.pause("Cannot select deposit slot"); return end
                action("dropDown", copy(s.location), "", turtle.dropDown,
                    {slot = first, count = item.count, item = item.name})
                return
            end
            m.unloaded = true
            if returning then
                if not m.cancel_requested and pending > 0 then
                    self.pause("At home: " .. pending .. " missed placements. Retry from Building."); return
                end
                phase(m.cancel_requested and "cancelled" or (m.cursor == d.count and "completed" or "paused"),
                    "arrived", not m.cancel_requested and till[d.harvest] and m.cursor == 1 and
                    "Hoe returned; survey again to confirm hydrated farmland" or "At home, unloaded and facing restored")
                runner.stop(); return
            end
            local items, available = chest.list(), false
            for slot = 1, chest.size() do if not items[slot] then available = true; break end end
            if not available and not d.building then self.pause("Home inventory full; make space before departure"); return end
            m.prepared, m.unloading = true, false
            if not (d.delivery and d.delivery.pickup) then
                m.loading = d.building or ((d.harvest == factory.water or d.harvest == lava or soil[d.harvest] or till[d.harvest] or m.sow) and true or nil)
            end
            phase("running", "", "Home inventory verified")
            runner.stop(); return
        end
        if control.command ~= "work" then self.pause("Missing demolition work authorization"); return end
        local page = control.work_page
        if not page or not int(page.offset, 0, d.count - 1) or type(page.targets) ~= "table" or
            #page.targets > 64 or page.offset > m.cursor then self.pause("Invalid demolition work page"); return end
        local target = page.targets[(control.retry_index or m.cursor) - page.offset + 1]
        if not target and m.cursor > control.completed_scans then runner.stop(); return end
        if not inside(target, m.parameters.bounds) or type(target.state) ~= "string" or
            (target.x == m.home.position.x and target.z == m.home.position.z and
            (target.y == m.home.position.y or target.y == m.home.position.y - 1)) then
            self.pause("Invalid or protected demolition position"); return
        end
        if m.steps + 3 * #m.route + 64 >= 1000000 then self.pause("Return home; action budget low"); return end
        local material, method
        local goal = {x = target.x, y = target.y + 1, z = target.z}
        local crop = field(d)
        if crop then
            local bounds = m.parameters.bounds
            if target.state ~= d.harvest or not equal(target, bounds.min) or
                not equal(bounds.max, (soil[d.harvest] or crop.tool) and goal or target) then self.pause("Field target changed"); return end
            if crop.tool then
                if m.loading then supply(hoe, items, empty, fingerprints); return end
                if not first or #items ~= 1 or not hoe_at(turtle, first, 0) then self.pause("Need one fresh stone hoe"); return end
                goal.y = goal.y + 1
                if equal(p, bounds.max) then
                    local found, block = turtle.inspectDown()
                    if not found or canonical(block) ~= d.harvest or m.route:sub(-1) ~= "D" then
                        self.pause("Soil changed; survey before tilling"); return
                    end
                    move("U", false)
                    if equal(s.location.position, goal) then checked_floor = m.cursor end
                    return
                end
            end
            if soil[d.harvest] then m.sow = copy(goal) end
            if m.sow then
                if m.loading then supply(crop.seed, items, empty, fingerprints); return end
                if soil[d.harvest] then goal.y = goal.y + 1 end
                if not equal(m.sow, {x = goal.x, y = goal.y - 1, z = goal.z}) or
                    not inside(goal, m.parameters.travel_bounds) then self.pause("Field position changed"); return end
            end
        end
        if d.harvest == lava then
            if target.state ~= lava or (target.access == true) ~= (m.cursor == 0) then self.pause("Casting plan changed"); return end
            if m.loading then
                if not same_home(s.location, m.home) then self.pause("Load water at home"); return end
                supply("minecraft:water_bucket", items, empty, fingerprints); return
            end
            if not first or not factory.bucket(turtle, first, "minecraft:water_bucket") then self.pause("Need one water bucket"); return end
            goal.y = target.y
            if equal(p, goal) then
                if target.access then
                    local lease = runner.take(remote, m.steps)
                    if not lease then return end
                    m.steps, m.execution_lease_id = m.steps + 1, lease
                    cleared("Reached casting access"); runner.stop(); flush()
                elseif cast_state(first) ~= "lava" or not turtle.select(first) then
                    self.pause("Expected source lava below; resurvey before casting")
                else
                    action("pour", copy(s.location), m.route, turtle.placeDown, {slot = first, target = copy(target)})
                end
                return
            end
        elseif d.harvest == factory.water then
            if m.loading then
                if not same_home(s.location, m.home) then self.pause("Load bucket at home"); return end
                supply("minecraft:bucket", items, empty, fingerprints); return
            end
            if not first or not factory.bucket(turtle, first, m.filled and "minecraft:water_bucket" or "minecraft:bucket") then
                self.pause("Expected one plain bucket"); return
            end
        end
        local checking = (control.retry_index or m.cursor) < (d.inspections or 0)
        if (target.inspect == true) ~= checking or (checking and control.retry_index) then
            self.pause("Support inspection differs from approved work"); return
        end
        if d.building then
            method = d.delivery and d.delivery.port and ports[d.delivery.port] or placements[target.state]
            if d.bay then method = factory.bay_method(m.cursor, target, m.parameters.bounds)
            elseif method and method.home then method = nil end
            if checking and soils[target.state] then method = {} end
            if not method or method.bed ~= d.bed or machines[method.item] and (not d.storage or checking or control.retry_index) then
                self.pause("Unsupported placement; review build"); return
            end
            if (method.plant and (d.inspections ~= 4 or d.count ~= 8 or not soils[target.floor])) or
                (target.floor and (not d.inspections or not method.floor or checking)) then
                self.pause("Invalid approved support"); return
            end
            goal = stance(target, method)
            if not permitted(goal, m.parameters, m.home.position) then self.pause("Placement stance outside lane"); return end
            if not control.retry_index and pending > 0 then
                for _, missed_target in pairs(m.open_targets or {}) do
                    local access = stance(missed_target, placements[missed_target.state])
                    if equal(target, access) or (target.x == missed_target.x and target.z == missed_target.z and
                        target.y > missed_target.y) or (method.suffix == "" and
                        equal(missed_target, {x = 2 * target.x - goal.x, y = target.y, z = 2 * target.z - goal.z})) then
                        m.repair_home = true
                        begin_return("Repair needed before closing access"); return
                    end
                end
            end
            local required = d.delivery and d.delivery.item or method.item
            if d.delivery and (not equal(target, d.delivery.target) or target.state ~= d.delivery.target.state) then
                self.pause("Delivery destination changed"); return
            end
            if m.loading then
                if not same_home(s.location, m.home) or #m.route > 0 then self.pause("Loading requires verified home"); return end
                if checking then
                    -- Only later placements can require stock. A page of checks can run empty.
                    required = nil
                    for item in pairs(page.supplies or {}) do
                        if not required or item < required then required = item end
                    end
                    if not required then
                        m.loading = nil
                        phase("running", "", "Checking prior supports"); return
                    end
                end
                supply(required, items, empty, fingerprints, page.supplies); return
            end
            for _, item in ipairs(items) do
                if item.item == required and factory.matches_item(d, required, fingerprints[item.slot]) then material = item; break end
            end
            if material and machines[required] then
                local stack = turtle.getItemDetail(material.slot)
                if not stack or stack.name ~= required or stack.count ~= material.count or protected_machine(stack, d) then
                    self.pause("Verify plain machine stack"); return
                end
            end
            if not checking and (method.floor or method.top) and equal(p, target) then
                local found, block = turtle.inspectDown()
                local support = found and placements[canonical(block)]
                local supported = support and (support.solid or support.item:find("_stairs$") or
                    method.item == "minecraft:lantern" and support.item:find("_fence$"))
                if method.gap then
                    if (gap or 1) <= 4 then gap = factory.check_gap(turtle, turn, self.pause, gap or 1); return end
                    supported = true
                elseif method.home then
                    supported = found and canonical(block) == "minecraft:chest[facing=north,type=single,waterlogged=false]"
                elseif method.bench then
                    supported = found and (block.name == "computercraft:turtle_normal" or block.name == "computercraft:turtle_advanced")
                elseif target.floor then
                    supported = found and matches_build(block, target.floor)
                elseif method.item == "minecraft:blue_orchid" then
                    supported = support and (support.item == "minecraft:moss_block" or support.item == "minecraft:dirt")
                end
                if method.top and not confirmed_air(found, block) then
                    self.pause("Top half requires air below"); return
                elseif method.floor and not supported then
                    self.pause("Missing solid support below " .. target.x .. "," .. target.y .. "," .. target.z); return
                end
                move("U", false)
                if m.state == "running" and s.location.position.y == target.y + 1 then checked_floor = m.cursor end
                return
            end
            if #m.route >= 15000 or not checking and not material and not equal(p, goal) and not (d.delivery and d.delivery.pickup) then
                m.unloading = true
                begin_return("Restocking " .. required); return
            end
        end
        if reroute(goal) then return end
        if approach(goal) then return end
        if method and method.suffix == "Up" and p.y >= goal.y and
            math.abs(p.x - goal.x) + math.abs(p.z - goal.z) == 1 then
            if p.y > goal.y then move("D", false)
            elseif p.x ~= goal.x then move(p.x < goal.x and "E" or "W", false)
            else move(p.z < goal.z and "S" or "N", false) end
            return
        end
        if p.x ~= goal.x or p.z ~= goal.z then
            local ceiling = m.parameters.travel_bounds.max.y
            local box = m.parameters.bounds
            local outside = p.x < box.min.x or p.x > box.max.x or p.z < box.min.z or p.z > box.max.z
            -- Retrace a support inspection before crossing cells the next course must fill.
            local retreat = inspected_cursor == m.cursor and p.y <= box.max.y and p.y < ceiling and m.route:sub(-1) == "D"
            if p.y < goal.y or (outside and p.y < ceiling) or retreat then move("U", false)
            elseif p.x ~= goal.x then move(p.x < goal.x and "E" or "W", false, p.y < ceiling)
            else move(p.z < goal.z and "S" or "N", false, p.y < ceiling) end
            return
        end
        if p.y ~= goal.y then move(p.y < goal.y and "U" or "D", false); return end
        if d.delivery then
            if method.heading and d.delivery.port and turn(method.heading) then return end
            local stock, lit, leading, counts = depot_count(d.delivery)
            local expected = d.delivery.pickup and d.delivery.initial or d.delivery.quantity
            if d.delivery.warehouse and not d.delivery.pickup and
                (not material or material.count + turtle.getItemSpace(material.slot) ~= 64) then
                self.pause("Use a plain warehouse stack of up to 64"); return
            end
            if not d.delivery.port and d.delivery.initial == 0 and
                (stock ~= 0 or not material or material.count < d.delivery.quantity) then
                self.pause("Need an empty exchange and one complete cargo stack"); return
            elseif not d.delivery.port and not d.delivery.pickup and (d.delivery.initial or 0) > 0 then
                if stock ~= d.delivery.initial or not material or material.count < d.delivery.quantity - stock or
                    material.count + turtle.getItemSpace(material.slot) ~= 64 then
                    self.pause("Verify public chest balance and complete stackable cargo"); return
                end
            elseif method.service then
                if stock ~= d.delivery.initial or not material or material.count < d.delivery.quantity - stock then
                    self.pause("Verify supply chest, first stack and vacant source slot"); return
                end
            elseif d.delivery.port and not d.delivery.pickup and
                (lit or stock ~= 0 or not material or material.count < d.delivery.quantity) then
                self.pause("Charge requires an idle furnace, empty port and full batch"); return
            end
            if not stock or stock > expected then
                self.pause("Verify destination inventory, item and stock"); return
            end
            if d.delivery.pickup and stock == expected and not first then
                if not d.delivery.port and (not leading or leading < d.delivery.quantity) then
                    local after, source, slot, amount = merge_plan(d.delivery, counts)
                    if after then
                        local chest = deps.peripheral.wrap("bottom")
                        local item = chest and chest.getItemDetail and chest.getItemDetail(slot)
                        if not item or item.name ~= d.delivery.item or item.nbt or item.maxCount ~= 64 or
                            not chest.pushItems or not merge_matches({counts = counts}, false) then
                            self.pause("Verify plain 64-stack material and chest transfer support"); return
                        end
                        action("mergeBay", copy(s.location), m.route, function()
                            return chest.pushItems("bottom", source, amount, slot)
                        end, {counts = counts})
                        return
                    end
                    self.pause("Pickup exceeds the leading stack"); return
                end
                if not turtle.select(1) then self.pause("Cannot select pickup slot"); return end
                local amount = d.delivery.quantity
                action("collect", copy(s.location), m.route, function()
                    return turtle[d.delivery.port and "suckUp" or "suckDown"](amount)
                end,
                    {slot = 1, amount = amount})
                return
            end
            if d.delivery.pickup and not (stock == expected - d.delivery.quantity and material and material.slot == 1 and
                material.count == d.delivery.quantity and #items == 1) then
                self.pause("Pickup requires the exact approved stack"); return
            end
            if d.delivery.pickup or stock == d.delivery.quantity then
                local lease = runner.take(remote, m.steps)
                if not lease then return end
                m.steps, m.execution_lease_id = m.steps + 1, lease
                cleared("Verified depot stock")
                runner.stop()
                flush()
            elseif not material then
                m.unloading = true
                begin_return("Restocking " .. d.delivery.item)
            elseif not turtle.select(material.slot) then self.pause("Cannot select cargo")
            else
                local amount = math.min(material.count, d.delivery.quantity - stock)
                action("deliver", copy(s.location), m.route, function()
                    return turtle[(method.service or d.delivery.port == "fuel") and "drop" or "dropDown"](amount)
                end,
                    {slot = material.slot, count = material.count, stock = stock, amount = amount})
            end
            return
        end
        if method and method.heading and turn(method.heading) then return end
        local suffix = method and method.suffix or "Down"
        local found, block = turtle["inspect" .. suffix]()
        local at = target.x .. "," .. target.y .. "," .. target.z
        if d.building then
            if found and (machines[method.item] or d.bay or d.bed) then
                self.pause("Machine site occupied at " .. at)
            elseif found and matches_build(block, target.state) then
                local lease = runner.take(remote, m.steps)
                if not lease then return end
                m.steps, m.execution_lease_id, m.unloaded = m.steps + 1, lease, false
                cleared("Verified existing placement")
                if suffix == "Down" and not control.retry_index then inspected_cursor = m.cursor end
                flush()
            elseif checking then
                self.pause("Support missing or changed at " .. at .. "; expected " .. target.state)
            elseif not confirmed_air(found, block, suffix == "" and "front" or suffix == "Up" and "top" or "bottom") then
                self.pause("Build conflict at " .. at .. "; expected air or " .. target.state)
            elseif not material or not route_end(m.home, m.route, target) then
                m.unloading = true
                begin_return("Restocking or refreshing safe approach")
            -- An unsupported downward click can instead hit the turtle's underside, producing a top half.
            elseif (method.floor or method.top) and checked_floor ~= m.cursor then move("D", false, false, true)
            elseif not turtle.select(material.slot) then self.pause("Cannot select " .. method.item)
            else
                action("place" .. suffix, copy(s.location), m.route, turtle["place" .. suffix],
                    {slot = material.slot, count = material.count, target = copy(target)})
            end
            return
        end
        if crop and crop.tool then
            if not confirmed_air(found, block) then self.pause("Tilling space obstructed"); return end
            if checked_floor ~= m.cursor then move("D", false); return end
            if not turtle.select(first) then self.pause("Cannot select hoe"); return end
            action("till", copy(s.location), m.route, turtle.placeDown, {slot = first, target = copy(target)})
            return
        end
        if crop and m.sow then
            if not confirmed_air(found, block) or not route_end(m.home, m.route, m.sow) then
                self.pause("Planting space or return path blocked"); return
            end
            for _, item in ipairs(items) do
                if item.item == crop.seed and item.count == 1 and not fingerprints[item.slot] and turtle.select(item.slot) then
                    action("sow", copy(s.location), m.route, turtle.placeDown, {slot = item.slot, target = copy(m.sow)})
                    return
                end
            end
            self.pause("Need one plain retained seed"); return
        end
        if d.harvest and (not found or not block or canonical(block) ~= d.harvest or target.state ~= d.harvest) then
            self.pause("Sample changed or missing at " .. at); return
        end
        if d.harvest == factory.water then
            if m.filled then
                if m.filled ~= first then self.pause("Filled bucket slot changed"); return end
                local lease = runner.take(remote, m.steps)
                if not lease then return end
                m.steps, m.execution_lease_id = m.steps + 1, lease
                cleared("Verified filled bucket and restored source")
                flush()
            elseif not turtle.select(first) then self.pause("Cannot select bucket")
            else action("fill", copy(s.location), m.route, turtle.placeDown, {slot = first, target = copy(target)}) end
            return
        end
        if confirmed_air(found, block) then
            -- A read-only clearance still consumes one leased step per target.
            local lease = runner.take(remote, m.steps)
            if not lease then return end
            m.steps, m.execution_lease_id, m.unloaded = m.steps + 1, lease, false
            cleared("Target already clear")
            flush()
            return
        end
        if not found or not block or not block.name or not (d.harvest or block.name:match("_log$") or
            block.name:match("_leaves$") or block.name:match("_branch$")) or
            (block.state and (block.state.waterlogged == true or block.state.waterlogged == "true")) or
            (deps.peripheral and deps.peripheral.isPresent and deps.peripheral.isPresent("bottom")) or
            leaf_state(canonical(block)) ~= leaf_state(target.state) then
            self.pause("Target changed or protected at " .. at .. "; expected " .. target.state); return
        end
        if not empty or not turtle.select(empty) then self.pause("No unreserved collection slot"); return end
        local evidence = {target = copy(target)}
        if crops[d.harvest] then
            local _, counts = inventory_snapshot(turtle, d)
            evidence.counts = counts
        end
        action("digDown", copy(s.location), m.route, turtle.digDown, evidence)
    end
    function self.apply(control)
        if control == nil or control == deps.null then
            if self.unfinished() then self.pause("CMS survey missing; retained checkpoint requires recovery") end
            return
        end
        if not runner or type(control) ~= "table" or not uuid(control.id) or not parameters(control.parameters) or
            not location(control.home) or not inside(control.home.position, control.parameters.travel_bounds) or
            control.execution_protocol ~= 1 or not int(control.ack_revision, 0, 2000000000) or
            not int(control.ack_steps, 0, 2000000000) or not int(control.directive_revision, 1, 2000000000) or
            type(control.expires_at_ms) ~= "number" or control.expires_at_ms ~= control.expires_at_ms or
            not ({queued = true, running = true, returning = true, cancelling = true,
                paused = true, completed = true, cancelled = true})[control.state] or
            not ({prepare = true, work = true, return_ = true, pause = true,
                complete = true, completed = true, cancelled = true})[
                control.command == "return" and "return_" or control.command] then
            error("Invalid managed survey control", 0)
        end
        remote = control
        if not m or m.id ~= control.id then
            for _, id in ipairs(s.survey_history) do if id == control.id then return end end
            if self.unfinished() or (s.managed and not ({completed = true, partial = true, cancelled = true, failed = true})[s.managed.state]) or
                (s.mission and ({running = true, returning = true})[s.mission.state]) then
                error("Conflicting physical mission; refusing survey", 0)
            end
            local recalled = control.parameters.demolition and control.command == "return"
            if (not recalled and (control.command ~= "prepare" or control.state ~= "queued")) or
                control.ack_revision ~= 0 or control.ack_steps ~= 0 or control.expires_at_ms <= deps.now() then return end
            if not trusted(s.location) or s.intent or not same_home(s.location, control.home) then
                error("Survey requires trusted matching home", 0)
            end
            if m then
                s.survey_history[#s.survey_history + 1] = m.id
                if #s.survey_history > 32 then table.remove(s.survey_history, 1) end
            end
            m = {version = 1, id = control.id, parameters = copy(control.parameters), home = copy(control.home),
                plan_protocol = 1,
                state = "running", event = "prepared", detail = "", revision = 1, steps = 0, cursor = 0, route = "",
                directive_revision = control.directive_revision, cancel_requested = false, last_scan_ms = -2000}
            if m.parameters.smart_pathing then m.navigation = {index = 0} end
            if m.parameters.demolition then
                local work = control.parameters.demolition
                m.delivered, m.unloaded, m.prepared, m.unloading = 0,
                    (work.gear ~= nil or work.recipe ~= nil and recipes[work.recipe].portal ~= nil) and not inventory(), false, false
            end
            s.survey = m
            save()
            safe()
            return
        end
        if not same_parameters(m.parameters, control.parameters) or not same_home(m.home, control.home) then
            self.pause("Survey immutable mission parameters/home changed"); return
        end
        if not self.unfinished() then
            runner.stop()
            if m.state == "completed" and (control.cancel_requested or control.state == "cancelling") and
                control.directive_revision > m.directive_revision and control.ack_revision == m.revision and
                trusted(s.location) and not s.intent and m.route == "" and same_home(s.location, m.home) then
                m.directive_revision, m.cancel_requested = control.directive_revision, true
                phase("cancelled", "arrived", "Cancellation confirmed at verified home")
            end
            return
        end
        if control.ack_revision > m.revision or control.ack_steps > m.steps then
            self.pause("Survey coordinator ahead of physical journal", true); return
        end
        -- An in-flight exchange can predate the worker's inspection. Wait for the matching reply.
        if (m.obstruction or m.placement and m.placement.step > control.ack_steps) and
            control.ack_revision < m.revision and control.command ~= "pause" then
            runner.stop(); return
        end
        if control.ack_revision < m.revision and not runner.accepts(control, m) then return end
        if control.directive_revision < m.directive_revision then return end
        if control.directive_revision ~= m.directive_revision and control.ack_steps < m.steps then runner.stop(); return end
        local newer = control.directive_revision > m.directive_revision
        if m.state == "paused" and control.command ~= "pause" and not newer then return end
        m.directive_revision = control.directive_revision
        m.cancel_requested = m.cancel_requested or control.cancel_requested == true or
            control.state == "cancelling" or control.command == "cancelled"
        if m.parameters.demolition and control.coverage_plan then self.pause("Unexpected survey plan during demolition"); return end
        local plan = control.coverage_plan
        if m.coverage_plan and not plan then
            self.pause("CMS revised coverage plan missing; retain journal and verify coordinator"); return
        end
        if plan and m.coverage_plan and plan.revision == m.coverage_plan.revision then
            if not valid_plan(plan, m.parameters.travel_bounds) or #plan.points ~= #m.coverage_plan.points then
                error("Conflicting revised survey plan", 0)
            end
            for i, p in ipairs(plan.points) do
                if not equal(p, m.coverage_plan.points[i]) then error("Conflicting revised survey viewpoints", 0) end
            end
        end
        if plan and (not m.coverage_plan or plan.revision ~= m.coverage_plan.revision) then
            if not valid_plan(plan, m.parameters.travel_bounds) or
                plan.revision <= (m.coverage_plan and m.coverage_plan.revision or 0) or #plan.points < m.cursor then
                error("Invalid revised survey coverage plan", 0)
            end
            if control.ack_revision ~= m.revision or s.intent or m.payload or
                (m.navigation and m.navigation.payload) then runner.stop(); return end
            for i = 1, m.cursor do
                if not equal(plan.points[i], viewpoints(m)[i]) then error("Revised survey changed stored scan origins", 0) end
            end
            for _, p in ipairs(plan.points) do
                if not permitted(p, m.parameters, m.home.position) then error("Revised viewpoint outside assigned travel", 0) end
            end
            m.coverage_plan = copy(plan)
            if m.navigation then
                m.navigation.goal, m.navigation.route, m.navigation.offset = nil, nil, nil
                m.navigation.scanning, m.navigation.blocked, m.navigation.awaiting_plan = nil, nil, nil
            end
            runner.stop()
            phase(control.command == "pause" and "paused" or "running", "", "CMS revised survey viewpoints; stored scans retained")
            return
        end
        if newer then flush() end
        if control.command == "pause" then
            detour, m.obstruction = nil, nil
            if m.state ~= "paused" then phase("paused", "", "Paused; explicit Resume required") end
            return
        end
        if not safe() then return end
        if control.command == "prepare" then return end
        if m.parameters.demolition and m.parameters.demolition.recipe then station(control); return end
        if m.parameters.demolition then site_work(control); return end
        if m.navigation and m.navigation.payload then
            if m.state ~= "uploading" then phase("uploading", "scanned", "Navigation observation awaiting acknowledgement") end
            return
        end
        if control.command == "return" or control.command == "cancelled" or
            control.command == "complete" or control.command == "completed" or
            m.cancel_requested or m.cursor == #viewpoints(m) then
            if m.state ~= "returning" and not (m.navigation and
                (m.navigation.scanning or m.navigation.route and equal(m.navigation.goal, m.home.position))) then
                if m.navigation and m.navigation.route then
                    m.navigation.route, m.navigation.offset = nil, nil
                end
                if not (m.navigation and (m.navigation.blocked or m.navigation.awaiting_plan)) then
                    begin_return("Returning home")
                else phase("returning", "", "Returning around an obstruction") end
                return
            end
            if not equal(s.location.position, m.home.position) then
                if shortcut_home() then return end
                if m.navigation then navigate(m.home.position)
                else move(inverse[m.route:sub(-1)], true) end
                return
            end
            if turn(m.home.heading) then return end
            if not same_home(s.location, m.home) then self.pause("Survey return endpoint mismatch", true); return end
            local state = m.cancel_requested and "cancelled" or
                (m.cursor == #viewpoints(m) and "completed" or "paused")
            phase(state, "arrived", "Verified home and restored facing")
            runner.stop()
            return
        end
        if m.state == "paused" or m.state == "returning" then
            phase("running", "", "Resumed explicitly"); return
        end
        local target, p = m.payload and m.payload.origin or viewpoints(m)[m.cursor + 1], s.location.position
        if not equal(target, p) then
            if m.navigation then navigate(target); return end
            local direction = p.x ~= target.x and (p.x < target.x and "E" or "W") or
                p.z ~= target.z and (p.z < target.z and "S" or "N") or (p.y < target.y and "U" or "D")
            move(direction, false); return
        end
        if m.payload then
            if m.state ~= "uploading" then phase("uploading", "scanned", "Retained scan ready for upload") end
            return
        end
        if m.state ~= "scanning" then phase("scanning", "scan_ready", "At approved scan viewpoint"); runner.stop(); return end
        if control.ack_revision ~= m.revision then return end
        if deps.now() - m.last_scan_ms < 2000 then runner.stop(); return end
        local scanner = deps.peripheral and deps.peripheral.find and deps.peripheral.find("geo_scanner")
        if not scanner or type(scanner.scanBlocks) ~= "function" then self.pause("Geo Scanner scanBlocks API unavailable"); return end
        action("scan", copy(s.location), m.route, function() return scanner.scanBlocks(8) end)
    end
    function self.upload_request()
        local navigation = m and m.navigation and m.navigation.payload
        local p = navigation or (m and m.payload)
        if not m or m.state ~= "uploading" or not p or not remote or
            remote.id ~= m.id or remote.ack_revision ~= m.revision or
            (remote.command ~= "work" and not (navigation and remote.command == "return")) or
            (m.cancel_requested and not navigation) or s.intent or not equal(p.origin, s.location.position) then return end
        if runner then runner.stop() end
        if p.upload_revision == nil then p.upload_revision = m.revision; save() end
        return {id = m.id, revision = p.upload_revision,
            scan_index = navigation and m.navigation.index or m.cursor, navigation = navigation and true or nil,
            origin = copy(p.origin),
            part = p.part, total = math.ceil(#p.data / 1024), digest = p.digest,
            data = p.data:sub((p.part - 1) * 1024 + 1, p.part * 1024)}
    end
    function self.upload_ack(request, response)
        local p = m and (request.navigation and m.navigation and m.navigation.payload or m.payload)
        if not m or not p or m.state ~= "uploading" or request.id ~= m.id or
            request.revision ~= p.upload_revision or request.part ~= p.part or request.digest ~= p.digest then return end
        if type(response) ~= "table" or response.ok ~= true or type(response.complete) ~= "boolean" then return end
        if request.part < request.total then
            if response.complete then self.pause("Premature scan completion acknowledgement"); return end
            p.part = p.part + 1
            save()
        elseif response.complete then
            if request.navigation then
                m.navigation.payload, m.navigation.scanning = nil, nil
                m.navigation.index = m.navigation.index + 1
                m.navigation.plan_revision = request.revision
                m.navigation.blocked = nil
                m.navigation.awaiting_plan = true
            else m.payload, m.cursor = nil, m.cursor + 1 end
            phase("running", "uploaded", "Scan durably acknowledged")
        end
    end
    function self.can_continue()
        return m and self.unfinished() and m.state ~= "paused" and m.state ~= "uploading" and not s.intent
    end
    return self
end
return M
