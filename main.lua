if not game:IsLoaded() then game.Loaded:Wait() end

local Players         = game:GetService("Players")
local workspace       = game:GetService("Workspace")
local HttpService     = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")

local player    = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local hrp       = character:WaitForChild("HumanoidRootPart")
local humanoid  = character:WaitForChild("Humanoid")

local INITIAL_POS     = Vector3.new(124.663, -169.224, -573.175)
local STEP_HEIGHT     = 36
local STEP_INTERVAL   = 0.01
local GOAL_RANGE_SQ   = 200 * 200
local UI_UPDATE_EVERY = 5
local SAVE_EVERY      = 100
local HOP_AT          = 50000
local MAX_SECTIONS    = 10
local SAVE_FILE       = "StairClimberSave.json"
local SCRIPT_FILE     = "StairClimber.lua"

local RAY_DIR     = Vector3.new(0, -(STEP_HEIGHT + 10), 0)
local RAY_OFFSETS = {
    Vector3.new(0,  0,  0),
    Vector3.new(2,  0,  0),
    Vector3.new(-2, 0,  0),
    Vector3.new(0,  0,  2),
    Vector3.new(0,  0, -2),
}

local totalStairs  = 0
local serverStairs = 0
local autoEnter    = false

pcall(function()
    local data = HttpService:JSONDecode(readfile(SAVE_FILE))
    totalStairs = data.total or 0
    autoEnter   = data.autoEnter == true
end)

local function save(hopping)
    pcall(function()
        writefile(SAVE_FILE, HttpService:JSONEncode({total = totalStairs, autoEnter = hopping == true}))
    end)
end

save(false)

humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall,    false)
humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,     false)
humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)

local running    = true
local reachedTop = false

local rayParams = RaycastParams.new()
rayParams.FilterDescendantsInstances = {character}
rayParams.FilterType                 = Enum.RaycastFilterType.Exclude

local screenGui = Instance.new("ScreenGui")
screenGui.Name           = "StairClimberUI"
screenGui.ResetOnSpawn   = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.IgnoreGuiInset = true
screenGui.Parent         = player:WaitForChild("PlayerGui")

local frame = Instance.new("Frame")
frame.Size                   = UDim2.new(0, 210, 0, 160)
frame.Position               = UDim2.new(0.5, -105, 0, 16)
frame.BackgroundColor3       = Color3.fromRGB(12, 14, 20)
frame.BackgroundTransparency = 0.12
frame.BorderSizePixel        = 0
frame.Parent                 = screenGui

local function round(obj, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius)
    c.Parent       = obj
end

round(frame, 12)

local stroke = Instance.new("UIStroke")
stroke.Color     = Color3.fromRGB(90, 170, 255)
stroke.Thickness = 1.5
stroke.Parent    = frame

local function make(class, props)
    local obj = Instance.new(class)
    obj.BorderSizePixel = 0
    obj.Font            = Enum.Font.GothamBold
    obj.TextColor3      = Color3.fromRGB(255, 255, 255)
    for k, v in pairs(props) do obj[k] = v end
    obj.Parent = frame
    return obj
end

local countLabel = make("TextLabel", {
    Size = UDim2.new(1, 0, 0, 36), Position = UDim2.new(0, 0, 0, 6),
    BackgroundTransparency = 1, TextSize = 26, Text = "",
})

local serverLabel = make("TextLabel", {
    Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 0, 42),
    BackgroundTransparency = 1, TextSize = 11, Text = "",
})

local statusLabel = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 16), Position = UDim2.new(0, 8, 0, 60),
    BackgroundTransparency = 1, TextSize = 11, Text = "Waiting...",
})

local addBox = make("TextBox", {
    Size = UDim2.new(0, 124, 0, 28), Position = UDim2.new(0, 10, 0, 84),
    BackgroundColor3 = Color3.fromRGB(35, 40, 55), TextSize = 13,
    Text = "", PlaceholderText = "Amount", ClearTextOnFocus = false,
})
round(addBox, 7)

local addBtn = make("TextButton", {
    Size = UDim2.new(0, 60, 0, 28), Position = UDim2.new(0, 140, 0, 84),
    BackgroundColor3 = Color3.fromRGB(50, 120, 200), TextSize = 13, Text = "ADD",
})
round(addBtn, 7)

local stopBtn = make("TextButton", {
    Size = UDim2.new(1, -20, 0, 28), Position = UDim2.new(0, 10, 0, 120),
    BackgroundColor3 = Color3.fromRGB(195, 55, 55), TextSize = 13, Text = "⏹  STOP",
})
round(stopBtn, 7)

local function updateCount()
    countLabel.Text  = totalStairs .. " stairs"
    serverLabel.Text = "This server: " .. serverStairs .. " / " .. HOP_AT
end

updateCount()

local function setStatus(msg, color)
    statusLabel.Text       = msg
    statusLabel.TextColor3 = color or Color3.fromRGB(130, 210, 130)
end

addBtn.MouseButton1Click:Connect(function()
    local amount = tonumber((addBox.Text:gsub("[,%s]", "")))
    if not amount or amount ~= amount or math.abs(amount) == math.huge then return end
    totalStairs = math.max(0, totalStairs + math.floor(amount))
    addBox.Text = ""
    save(false)
    updateCount()
end)

local goals = {}

local function addGoal(inst)
    if inst.Name:lower() == "goal" then
        goals[inst] = true
    end
end

for _, d in ipairs(workspace:GetDescendants()) do addGoal(d) end
local goalConn = workspace.DescendantAdded:Connect(addGoal)

local function getInstancePos(inst)
    if inst:IsA("BasePart") then return inst.Position end
    if inst:IsA("Model") and inst.PrimaryPart then return inst.PrimaryPart.Position end
    local part = inst:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position
end

local function findGoalNearby()
    for goal in pairs(goals) do
        if not goal.Parent then
            goals[goal] = nil
        else
            local pos = getInstancePos(goal)
            if pos then
                local d = pos - hrp.Position
                if d:Dot(d) <= GOAL_RANGE_SQ then return goal end
            end
        end
    end
    return nil
end

local function getStairs()
    local things = workspace:FindFirstChild("__THINGS")
    local ic     = things and things:FindFirstChild("__INSTANCE_CONTAINER")
    local active = ic     and ic:FindFirstChild("Active")
    local sth    = active and active:FindFirstChild("StairwayToHeaven")
    return sth and sth:FindFirstChild("Stairs")
end

local function getSectionY(section)
    if section:IsA("Model") then
        if not section:FindFirstChildWhichIsA("BasePart", true) then return nil end
        local cf = section:GetBoundingBox()
        return cf.Position.Y
    end
    local pos = getInstancePos(section)
    return pos and pos.Y
end

local function isStandingOn(section)
    for _, off in ipairs(RAY_OFFSETS) do
        local result = workspace:Raycast(hrp.Position + off, Vector3.new(0, -8, 0), rayParams)
        if result and (result.Instance == section or result.Instance:IsDescendantOf(section)) then
            return true
        end
    end
    return false
end

local function trimSections()
    if findGoalNearby() then return end

    local stairs = getStairs()
    if not stairs then return end

    local sections = stairs:GetChildren()
    if #sections <= MAX_SECTIONS then return end

    local list = {}
    for _, section in ipairs(sections) do
        local y = getSectionY(section)
        if y then table.insert(list, {section = section, y = y}) end
    end
    if #list == 0 then return end
    table.sort(list, function(a, b) return a.y < b.y end)

    if not reachedTop then
        if not isStandingOn(list[#list].section) then return end
        reachedTop = true
    end

    for i = 1, math.min(#sections - MAX_SECTIONS, #list) do
        list[i].section:Destroy()
    end
end

local function cleanup()
    goalConn:Disconnect()
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall,    true)
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,     true)
    humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, true)
    if screenGui.Parent then screenGui:Destroy() end
end

local function markDone(msg)
    running = false
    save(false)
    updateCount()
    setStatus(msg or "Done.", Color3.fromRGB(100, 255, 160))
    stopBtn.BackgroundColor3 = Color3.fromRGB(40, 130, 75)
    stopBtn.Text = "✓ Done"
    task.delay(1.5, cleanup)
end

stopBtn.MouseButton1Click:Connect(function()
    if not running then return end
    running = false
    save(false)
    cleanup()
end)

local function serverHop()
    save(true)
    updateCount()
    setStatus("Server hopping...", Color3.fromRGB(255, 170, 60))

    local queue = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
    if queue then
        queue('loadstring(readfile("' .. SCRIPT_FILE .. '"))()')
    end

    while running do
        local ok, data = pcall(function()
            local url = "https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=Asc&limit=100"
            return HttpService:JSONDecode(game:HttpGet(url))
        end)

        if ok and data and data.data then
            local options = {}
            for _, server in ipairs(data.data) do
                if server.id ~= game.JobId and server.playing and server.playing < server.maxPlayers then
                    table.insert(options, server.id)
                end
            end
            if #options > 0 and running then
                pcall(function()
                    TeleportService:TeleportToPlaceInstance(game.PlaceId, options[math.random(1, #options)], player)
                end)
            end
        end

        task.wait(10)
    end
end

local COS50 = math.cos(math.rad(50))

local function getLandingY(pos)
    local oy = pos.Y + STEP_HEIGHT + 8
    for _, off in ipairs(RAY_OFFSETS) do
        local origin = Vector3.new(pos.X + off.X, oy, pos.Z + off.Z)
        local result = workspace:Raycast(origin, RAY_DIR, rayParams)
        if result and result.Normal.Y >= COS50 then
            return result.Position.Y + 3
        end
    end
    return nil
end

local function getStairStartPos()
    local stairs = getStairs()
    if stairs then
        local kids = stairs:GetChildren()
        if #kids > 0 then
            local pos = getInstancePos(kids[math.random(1, #kids)])
            if pos then return pos + Vector3.new(0, 4, 0) end
        end
    end
    return INITIAL_POS
end

local function teleport(pos)
    hrp.Anchored = true
    hrp.CFrame   = CFrame.new(pos)
    hrp.Anchored = false
end

local function findEnterTeleport()
    local things = workspace:FindFirstChild("__THINGS")
    local inst   = things and things:FindFirstChild("Instances")
    local sth    = inst   and inst:FindFirstChild("StairwayToHeaven")
    local tps    = sth    and sth:FindFirstChild("Teleports")
    local part   = tps    and tps:FindFirstChild("EnterTeleport")
    return part or workspace:FindFirstChild("EnterTeleport", true)
end

local function waitForEnterTeleport()
    local enterPart = findEnterTeleport()
    local started   = os.clock()
    while running and not enterPart and os.clock() - started < 30 do
        task.wait(1)
        enterPart = findEnterTeleport()
    end

    if not enterPart then
        setStatus("EnterTeleport not found, skipping.", Color3.fromRGB(255, 170, 60))
        task.wait(1)
        return
    end

    setStatus("Walk into EnterTeleport...", Color3.fromRGB(210, 210, 80))

    while running do
        local pos  = getInstancePos(enterPart)
        local part = (enterPart:IsA("BasePart") and enterPart)
                  or (enterPart:IsA("Model") and enterPart.PrimaryPart)
        if not pos then return end
        if autoEnter then
            teleport(pos)
            task.wait(1)
            return
        end
        local hs   = part and part.Size / 2 or Vector3.new(2, 2, 2)
        local diff = hrp.Position - pos
        if math.abs(diff.X) <= hs.X + 3
        and math.abs(diff.Y) <= hs.Y + 4
        and math.abs(diff.Z) <= hs.Z + 3 then
            return
        end
        task.wait(0.05)
    end
end

setStatus("Teleporting to start...", Color3.fromRGB(100, 170, 255))
task.wait(autoEnter and 10 or 0.5)
if not running then return end
teleport(INITIAL_POS)
task.wait(0.4)

waitForEnterTeleport()
if not running then return end

setStatus("Finding stair...", Color3.fromRGB(100, 255, 160))
task.wait(autoEnter and 3 or 0.2)
if not running then return end
teleport(getStairStartPos())
task.wait(0.4)

local waiting = false
setStatus("Climbing...", Color3.fromRGB(100, 220, 255))

while running do
    if findGoalNearby() then
        markDone("🎉 Goal reached!")
        break
    end

    local cur   = hrp.Position
    local landY = getLandingY(cur)

    if landY then
        if waiting then
            waiting = false
            setStatus("Climbing...", Color3.fromRGB(100, 220, 255))
        end
        teleport(Vector3.new(cur.X, landY, cur.Z))
        trimSections()
        totalStairs  += 1
        serverStairs += 1
        if serverStairs % UI_UPDATE_EVERY == 0 then updateCount() end
        if serverStairs % SAVE_EVERY == 0 then save(false) end
        if serverStairs >= HOP_AT then
            serverHop()
            break
        end
    elseif not waiting then
        waiting = true
        setStatus("Waiting for next floor...", Color3.fromRGB(255, 195, 70))
    end

    task.wait(STEP_INTERVAL)
end
