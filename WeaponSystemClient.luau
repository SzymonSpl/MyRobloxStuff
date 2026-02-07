local WeaponsClient = {} -- This whole module is client side.

-- Services

local RS = game:GetService("RunService")
local CAS = game:GetService("ContextActionService")
local TS = game:GetService("TweenService")
local D = game:GetService("Debris")

-- Variables

local remotes = game.ReplicatedStorage.Remotes
local lerpSmoothness = 50
local localPlayer = game.Players.LocalPlayer
local weaponRange = 1000
local defaultMouseIcon = localPlayer:GetMouse().Icon
local gunMouseIcon = "rbxassetid://9524023207"

-- Types

type WeaponData =  { --Types for autocompletion in the editor
	name: string,
	viewModel: Instance,
	speed: number,
	reloadTime: number,
	damage: number,
	isAuto: boolean,
	maxAmmo: number,
	ammoLeft: number,
	spread: number
}

-- Functions

local function getHumanoidIfInstanceBelongsToCharacter(instance: Instance) -- Checking if a instance is a body part or an accessory and returning the Humanoid of it's owner character.
	local humanoid
	if instance.Parent:FindFirstChildWhichIsA("Humanoid") then -- For body parts
		humanoid = instance.Parent:FindFirstChildWhichIsA("Humanoid")
	end
	if instance.Parent.Parent:FindFirstChildWhichIsA("Humanoid") then -- For accessories
		humanoid = instance.Parent.Parent:FindFirstChildWhichIsA("Humanoid")
	end
	if humanoid then
		return humanoid
	end
	return nil
end

local function highlight(duration: number, parent) -- Highlighting something for a set amount of time
	local ht = Instance.new("Highlight", parent)
	ht.DepthMode = Enum.HighlightDepthMode.Occluded
	local tInfo = TweenInfo.new(duration)
	local t = TS:Create(ht, tInfo, {FillTransparency = 1, OutlineTransparency = 1})
	t:Play()
	t.Completed:Once(function()
		ht:Destroy()
	end)
end

-- Classes

WeaponsClient.Manager = {}
WeaponsClient.Manager.__index = WeaponsClient.Manager

function WeaponsClient.Manager.new() -- The constructor of the Manager class that will handle all of the weapon logic.
	local self = {}
	setmetatable(self, WeaponsClient.Manager)
	
	self.weaponStatusUI = localPlayer.PlayerGui.WeaponStatus
	
	self.state = "idle"
	
	self.ammoLeft = nil
	self.viewModel = nil
	self.currentWeaponData = nil
	
	self.holdingShoot = false
	
	CAS:BindAction("shoot", function(name, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			self.holdingShoot = true
			self:shoot()
		else
			self.holdingShoot = false
		end
	end, false, Enum.UserInputType.MouseButton1)
	
	CAS:BindAction("reload", function(name, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			self:reload()
		end
	end, true, Enum.KeyCode.R)
	
	
	self.connections = {} -- A table which will contain event connections later to be disconnected.

	table.insert(self.connections, remotes.WeaponEquipped.OnClientEvent:Connect(function(weaponData: WeaponData) -- Equiping weapon remote event
		self:cancelReload()
		
		localPlayer:GetMouse().Icon = gunMouseIcon
		
		if self.viewModel then
			self.viewModel:destroy()
		end
		
		self.currentWeaponData = weaponData
		self.ammoLeft = self.currentWeaponData.ammoLeft
		self.viewModel = WeaponsClient.ViewModel.new(weaponData.viewModel)
		
		self:updateUI()
		
	end))
	
	table.insert(self.connections, remotes.WeaponUnequipped.OnClientEvent:Connect(function() -- Unequiping weapon remote event
		localPlayer:GetMouse().Icon = defaultMouseIcon
		
		self:cancelReload()
		
		if self.viewModel then
			self.viewModel:destroy()
		end
		self.currentWeaponData = nil
		self.ammoLeft = nil
		self.viewModel = nil
		self:updateUI()
	end))
	
	return self
end

function WeaponsClient.Manager:updateUI() -- Updating the UI
	if self.currentWeaponData then
		self.weaponStatusUI.Enabled = true
		self.weaponStatusUI.Frame.WeaponName.Text = self.currentWeaponData.name
		self.weaponStatusUI.Frame.Ammo.Text = self.ammoLeft.." / "..self.currentWeaponData.maxAmmo
	else
		self.weaponStatusUI.Enabled = false
	end
	
	
end

function WeaponsClient.Manager:cancelReload() -- Canceling reload, used when switching weapons
	if self.reloadTask then
		task.cancel(self.reloadTask)
		self.reloadTask = nil
		self.state = "idle"
	end
end

function WeaponsClient.Manager:reload() -- Reloading logic.
	if self.currentWeaponData then
		if self.state == "idle" then
			self.state = "reloading"
			remotes.Reload:FireServer()
			self.viewModel:reload()
			
			self.reloadTask =  task.spawn(function()
				task.wait(self.currentWeaponData.reloadTime)
				self.ammoLeft = self.currentWeaponData.maxAmmo
				self:updateUI()
				self.state = "idle"
				if self.holdingShoot and self.currentWeaponData.isAuto then --After reloading check if player is still holding shoot.
					self:shoot()
				end
			end)
			
		end
	end
end

function WeaponsClient.Manager:shoot() -- Shooting logic.
	
	if self.currentWeaponData then -- Checking if a weapon is equipped.
		if self.ammoLeft <= 0 then -- If ammo runs out then reload.
			self:reload()
		end
		if self.state == "idle" then
			self.state = "shooting"
			self.ammoLeft -= 1
			self:castRay()
			self:updateUI()
			self.viewModel:shoot()		
			task.wait(self.currentWeaponData.speed)
			
			self.state = "idle"
			
			if self.holdingShoot and self.currentWeaponData.isAuto then --Check if player is still holding shoot.
				self:shoot()
			end
		end
	end
end

function WeaponsClient.Manager:castRay() -- A method which casts a ray in the direction the player is looking at and sending the shot to the server.
	
	local mouse = localPlayer:GetMouse()
	local camera = workspace.CurrentCamera
	
	local origin = mouse.UnitRay.Origin
	
	local spread = math.rad(self.currentWeaponData.spread)
	
	local spreadDirectionVector = CFrame.Angles(
		Random.new():NextNumber(-spread, spread),
		Random.new():NextNumber(-spread, spread),
		Random.new():NextNumber(-spread, spread)
	)
	local directionCF = CFrame.lookAlong(origin, mouse.UnitRay.Direction.Unit) * spreadDirectionVector
	local direction = directionCF.LookVector.Unit
	-- direction with spread
	
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams:AddToFilter( {localPlayer.Character, self.viewModel.model} ) --Filtering out the player's character and the viewmodel.
	
	local ray = workspace:Raycast(origin, direction*weaponRange, rayParams) -- Raycasting from the camera, so even if the model of the gun itself is behind an obstacle, you can still shoot
	
	local instance
	local position
	local hum
	
	if ray then
		instance = ray.Instance
		position = ray.Position
		
		local hitPart = Instance.new("Part", workspace) -- A small part where the weapon shot
		hitPart.Size = Vector3.new(0.1, 0.1, 0.1)
		hitPart.Position = position
		hitPart.CanCollide = false
		hitPart.BrickColor = BrickColor.new("Black")
		
		local weld = Instance.new("WeldConstraint", workspace)
		weld.Part0 = hitPart
		weld.Part1 = instance
		
		D:AddItem(hitPart, 5)
		
		hum = getHumanoidIfInstanceBelongsToCharacter(instance)
		print(instance)
	end
	
	if hum then --Checking if the thing it hit is a character.
		highlight(0.5, hum.Parent) --Highlighting the whole character.
	end
	
	remotes.FireShot:FireServer(instance, position, direction) -- Server still checks if ammo and if the shots are legit!
	-- sending the raycast direction + instance and position it hit so I can check if the shot was legit.
	
end

function WeaponsClient.Manager:destroy() -- Getting rid of the Manager when the player dies (so it refreshes).
	
	CAS:UnbindAction("shoot")
	
	if self.viewModel then
		self.viewModel:destroy()
	end
	
	for i, conn in self.connections do
		conn:Disconnect()
	end
	
	self = nil
end

WeaponsClient.ViewModel = {} -- Viewmodel class, plays animations and more.
WeaponsClient.ViewModel.__index = WeaponsClient.ViewModel

function WeaponsClient.ViewModel.new(model: Instance)
	local self = {}
	setmetatable(self, WeaponsClient.ViewModel)
	
	self.model = model:Clone()
	self.model.Parent = workspace
	
	self.model.Root.CFrame = workspace.CurrentCamera.CFrame -- To prevent the viewmodel teleporting through the whole map when cloning.
	
	local animator = self.model.AnimationController.Animator
	
	self.animations = { -- A table of loaded animations for them to be used later
		idle = animator:LoadAnimation(self.model.Animations.Idle),
		shoot = animator:LoadAnimation(self.model.Animations.Shoot),
		reload = animator:LoadAnimation(self.model.Animations.Reload),
	}
	
	self.animations.idle:Play()
	
	self.connections = {} -- A table which will contain event connections later to be disconnected.
	
	table.insert(self.connections, RS.RenderStepped:Connect(function(dt: number) -- Connecting to the RunService.RenderStepped
		self:tick(dt)
	end))
	
	return self
end

function WeaponsClient.ViewModel:tick(dt: number) -- The main loop that runs on RunService.RenderStepped
	
	local offset = CFrame.new(0, 0, 0)
	
	local camera = workspace.CurrentCamera
		
	local cameraPosCF = CFrame.new(camera.CFrame.Position)
	local cameraRotationCF = camera.CFrame.Rotation
	self.model.Root.CFrame = cameraPosCF * self.model.Root.CFrame.Rotation:Lerp(cameraRotationCF, lerpSmoothness * dt) * offset
	
end

function WeaponsClient.ViewModel:reload() -- Animations + sound.
	self.model.Sounds.Reload:Play()
	self.animations.reload:Play()
end

function WeaponsClient.ViewModel:shoot() -- Animations + sound.
	self.model.Sounds.Shoot:Play()
	self.model.Particles.Particles:Emit(50)
	self.animations.shoot:Play()
end

function WeaponsClient.ViewModel:destroy() -- Getting rid of the viewModel.
	for i, conn in self.connections do
		conn:Disconnect()
	end
	self.model:Destroy()
end

return WeaponsClient
