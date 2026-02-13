local WeaponsClient = {} -- This whole module is client side.

-- Services

local RS = game:GetService("RunService")
local CAS = game:GetService("ContextActionService")
local TS = game:GetService("TweenService")
local D = game:GetService("Debris")

-- Variables

local remotes = game.ReplicatedStorage.Remotes
local lerpSmoothness = 50 -- How smooth the viewmodel is going to rotate (lower = smoother and longer).
local localPlayer = game.Players.LocalPlayer
local weaponRange = 1000 -- Max raycast distance.
local defaultMouseIcon = localPlayer:GetMouse().Icon
local gunMouseIcon = "rbxassetid://9524023207"
local recoilCameraSpeed = 20 -- The decceleration speed of the camera recoil.

-- Types for autocompletion in the editor

export type WeaponData =  { -- The weapon dataType
	name: string,
	viewModel: Instance,
	speed: number,
	reloadTime: number,
	damage: number,
	isAuto: boolean,
	maxAmmo: number,
	ammoLeft: number,
	maxSpread: number,
	accurateBullets: number,
	recoil: Vector2,
	
}

-- Functions

local function getHumanoidIfInstanceBelongsToCharacter(instance: Instance) -- Checking if a instance is a body part or an accessory and returning the Humanoid of it's owner character.
	local humanoid
	-- For body parts
	if instance.Parent:FindFirstChildWhichIsA("Humanoid") then -- If found a child of a type 'Humanoid' then set then later return the value
		humanoid = instance.Parent:FindFirstChildWhichIsA("Humanoid")
	end
	-- For accessories
	if instance.Parent.Parent:FindFirstChildWhichIsA("Humanoid") then
		humanoid = instance.Parent.Parent:FindFirstChildWhichIsA("Humanoid")
	end
	if humanoid then
		return humanoid
	end
	return nil
end

local function highlight(duration: number, parent) -- Highlighting something for a set amount of time.
	local ht = Instance.new("Highlight", parent) -- Creating a new highlight.
	ht.DepthMode = Enum.HighlightDepthMode.Occluded -- Making so the Highlight cannot be seen through walls.
	local tInfo = TweenInfo.new(duration) -- Tween info (the default interpolation is linear so I didn't the rest of the arguments).
	local t = TS:Create(ht, tInfo, {FillTransparency = 1, OutlineTransparency = 1}) -- The tween fot the highlight to make it invinsible.
	t:Play() -- Playing the tween
	t.Completed:Once(function() -- Connecting (after the function fires once, it disconnects, that's what :Once() does)
		ht:Destroy() -- Destroying the highlight after the tween was done being played.
	end)
end

-- Classes

WeaponsClient.Manager = {} -- The manager class, which will manage the weapon shooting logic itself
WeaponsClient.Manager.__index = WeaponsClient.Manager -- Required for OOP

function WeaponsClient.Manager.new() -- The constructor (no arguments required, the object is created in a client side script after the player character spawns) 
	local self = {}
	setmetatable(self, WeaponsClient.Manager) -- Setting the metatable of self (the object) to The Manager table.
	
	self.weaponStatusUI = localPlayer.PlayerGui.WeaponStatus -- setting the property weaponStatusUI to the player's UI (for later updating etc.).
	self.state = "idle" -- The state. Used for determinating if the player can shoot, is shooting already, or when he's reloading.
	self.ammoLeft = nil -- Ammo left, is set to nil in the begging (it's later set after the player equips a weapon).
	self.viewModel = nil -- The viewmodel object (the viewmodel class is later in the code) used for.
	self.currentWeaponData = nil -- The data received from the server (the type is in the beggining of the code).
	self.holdingShoot = false -- A property that changes when the player starts or stops holding the mouse button.
	self.connections = {} -- A table which will contain event connections later to be disconnected.
	self.shotsPerSecond = 0 -- A value which will be increased when shots are fired, and after 1 second after a shot, it will be decreases. Used for first bullet accuracy. Will be reset when changing weapons.
	self.shotsPerSecondResetTasks = {} -- A table which will hold tasks that delay the decrease of the shotsPerSecond variable (so we have a proper counter). All of the tasks will be cancelled when switching weapons.
	self.cameraDeltaChange = Vector2.new(0, 0) -- The amount the Camera CFrame will rotate on each frame 
	
	CAS:BindAction("shoot", function(name, state: Enum.UserInputState) -- Binding the shooting function with Context Action Service.
		if state == Enum.UserInputState.Begin then -- When the player starts holding the mouse button down.
			self.holdingShoot = true -- Changing the holding shoot property.
			self:shoot() -- Calling a method on self to shoot.
		elseif state == Enum.UserInputState.End then -- When the player stops holding the mouse button down.
			self.holdingShoot = false -- Changing the holding shoot property.
		end
	end, false, Enum.UserInputType.MouseButton1) -- The false is for creating a button for mobile devices, and the rest of the arguments (you can put how many you want) are the KeyCodes with which you want the binded function to activate.
	
	CAS:BindAction("reload", function(name, state: Enum.UserInputState) -- Binding the reloading function with Context Action Service.
		if state == Enum.UserInputState.Begin then -- When the player starts holding the reloading button down.
			self:reload() -- Calling a method on self to reload.
		end
	end, false, Enum.KeyCode.R) -- The same as above but with the KeyCode.R.

	table.insert(self.connections, remotes.WeaponEquipped.OnClientEvent:Connect(function(weaponData: WeaponData) -- Connecting the remote event to a function (I'm adding it to the connections table for later disconnection if the manager object is destroyed). Also receiving the weapon data (the type is in the beginning of the code).
		self:cancelReload() -- Calling a method on self to cancel reloading (so the reloading stops when switching weapons).
		
		localPlayer:GetMouse().Icon = gunMouseIcon -- Setting the player's mouse icon to the gun crosshair icon.
		
		if self.viewModel then -- Checking if there was previously a viewmodel (there was a different weapon equipped).
			self.viewModel:destroy() -- Then calling a method on it to destroy it.
		end
		
		-- As previously said, setting the properties when a weapon is equipped
		
		self.currentWeaponData = weaponData -- Storing the weapon data for later use.
		self.ammoLeft = self.currentWeaponData.ammoLeft -- Setting the ammo left property.
		self.viewModel = WeaponsClient.ViewModel.new(weaponData.viewModel) -- Creating a new viewmodel object.
		
		self.weaponStatusUI.Enabled = true -- Enabling the UI.
		self.weaponStatusUI.Frame.WeaponName.Text = self.currentWeaponData.name -- Setting the text of the TextLabel to the name of the weapon, it only needs to be updated when the weapon changes.
		self:updateAmmoUI()
		
	end))
	
	table.insert(self.connections, remotes.WeaponUnequipped.OnClientEvent:Connect(function() -- Connecting to the function that fires after the server sends that the weapon has been unequipped.
		localPlayer:GetMouse().Icon = defaultMouseIcon -- Resetting the player's mouse icon to the default one (set in the beginning).
		
		self:cancelReload() -- Once again, cancelling the reload when unequipping.
		
		if self.viewModel then -- Checking if there was previously a viewmodel.
			self.viewModel:destroy() -- Destroying it
		end
		
		-- Setting all of these properties to nil, so we tell the other parts of the code there is no weapon equipped.
		
		self.currentWeaponData = nil
		self.ammoLeft = nil
		self.viewModel = nil
		
		self.weaponStatusUI.Enabled = false -- Disabling the UI.
	end))
	
	table.insert(self.connections, RS.RenderStepped:Connect(function(dt: number)
		self:tick(dt)
	end))
	
	return self
end

function WeaponsClient.Manager:tick(dt: number) -- Called each frame, used for the camera recoil
	
	local camera = game.Workspace.CurrentCamera -- Getting the player's camera
	
	camera.CFrame *= CFrame.Angles(
		self.cameraDeltaChange.Y * recoilCameraSpeed * dt, -- The axes here have been swapped because the X axis on the screen is the Y axis of the camera CFrame and vice versa.
		self.cameraDeltaChange.X * recoilCameraSpeed * dt, 
		0
	)
	
	self.cameraDeltaChange = Vector2.new( -- Setting the cameraDeltaChange property to a lerped version of itself towards 0 on each axis.
		math.lerp(self.cameraDeltaChange.X, 0, recoilCameraSpeed*dt),
		math.lerp(self.cameraDeltaChange.Y, 0, recoilCameraSpeed*dt)
	)
	
end

function WeaponsClient.Manager:updateAmmoUI() -- A method for updating the ammo amount in the UI (Could be a simple function, but I wanted the access to self, so I didn't need to pass any arguments. Also looks cleaner)
	self.weaponStatusUI.Frame.Ammo.Text = self.ammoLeft.." / "..self.currentWeaponData.maxAmmo -- Setting the text of the Ammo TextLabel to 'ammoLeft / maxAmmo'.
end

function WeaponsClient.Manager:cancelReload() -- A method for canceling reload, used when switching weapons.
	if self.reloadTask then -- Checking if the property reloadTast exists
		self.viewModel:cancelReload()
		task.cancel(self.reloadTask) -- If yes, then cancelling it.
		self.reloadTask = nil -- Setting it to nil.
		self.state = "idle" -- And setting the state to "idle" (it was "reloading" before).
	end
end

function WeaponsClient.Manager:reload() -- A method for the reloading logic.
	if self.currentWeaponData then -- Checking if a weapon exists (based on the existence of the weapon data).
		if self.state == "idle" then -- Checking if the state is "idle".
			self.state = "reloading" -- Changing the state to "reloading".
			remotes.Reload:FireServer() -- Sending the information to the server.
			self.viewModel:reload() -- calling the reloading method on the viewmodel so it plays animations. 
			
			self.reloadTask =  task.spawn(function() -- Setting the reloadTask property to a task that will wait for the reload duration.
				task.wait(self.currentWeaponData.reloadTime) -- Waiting the reload time.
				self.ammoLeft = self.currentWeaponData.maxAmmo -- After waiting, setting the ammoLeft property to the maxAmmo from the weapon data.
				self:updateAmmoUI() -- Updating the Ammo UI.
				self.state = "idle" -- Setting the state to "idle".
				if self.holdingShoot and self.currentWeaponData.isAuto then -- After reloading, checking if the player is still holding shoot AND if the weapon shooting mode is automatic.
					self:shoot() -- If yes, then calling self:shoot()
				end
			end)
			
		end
	end
end

function WeaponsClient.Manager:clearShotsPerSecondResetTasks()
	for i, resetTask in self.shotsPerSecondResetTasks do -- For each task in the table self.shotsPerSecondResetTasks
		task.cancel(resetTask) -- cancel the task.
	end
end

function WeaponsClient.Manager:shoot() -- A method for the shooting logic.
	
	if self.currentWeaponData then -- Checking if a weapon is equipped.
		if self.ammoLeft <= 0 then -- Checking if the ammo has run out.
			self:reload() -- Then calling self:reload()
			return
		end
		if self.state == "idle" then -- Checking if the state is "idle".
			self.state = "shooting" -- Changing the state to "shooting".
			self.ammoLeft -= 1 -- Removing 1 from the amount of ammo left.
			
			local yRecoil = self.currentWeaponData.recoil.Y -- The Y recoil
			local xRecoil = self.currentWeaponData.recoil.X -- The X recoil
			
			self.cameraDeltaChange += Vector2.new(
				Random.new():NextNumber(-xRecoil/2, xRecoil/2),
				Random.new():NextNumber(yRecoil-self.currentWeaponData.recoilYRandomness, yRecoil) -- The recoilYRandomness is just the randomness range on the y axis, so it doesn't differ to much each time you're shooting.
			) -- Setting the cameraDeltaChange to the recoil (with randomness)
			
			self.shotsPerSecond += 1
			
			table.insert(self.shotsPerSecondResetTasks, task.spawn(function() -- Inserting the task to the table which delays the decrease of the shotsPerSecond property.
				task.wait(1)
				self.shotsPerSecond -= 1
			end))
			
			self:castRay() -- Calling a method on self to cast a ray to determine what the weapon shot at and sending the information to the server.
			self:updateAmmoUI() -- Updating the ammo UI.
			self.viewModel:shoot() -- Calling a method on the viewmodel to play the animations of the shot etc.
			task.wait(self.currentWeaponData.speed) -- Waiting the weapons shot speed (the speed is time between shots)
			
			self.state = "idle" -- After waiting, setting the state to "idle".
			
			if self.holdingShoot and self.currentWeaponData.isAuto then -- After shooting, checking if the player is still holding shoot AND if the weapon shooting mode is automatic.
				self:shoot() -- Calling the method once again (the method calls itself - recursion).
			end
		end
	end
end

function WeaponsClient.Manager:castRay() -- A method which casts a ray in the direction the player is looking at and sending the shot to the server.
	
	local mouse = localPlayer:GetMouse() -- Getting the mouse of the player.
	local camera = workspace.CurrentCamera -- Getting the camera of the player.
	
	local origin = mouse.UnitRay.Origin --Getting the origin of the vector (it's the position of the camera)
	
	local spread = math.rad(self.currentWeaponData.maxSpread) * math.max(0, (self.shotsPerSecond-self.currentWeaponData.accurateBullets+1)/(1/self.currentWeaponData.speed))
	-- Converting the maxSpread property from degrees which are given, to radians for CFrames.
	-- Then multiplying by (self.shotsPerSecond-accurateBullets+1 which makes the first x bullets accurate, which is divided by the inverse of the time between shots (so when shooting non stop, the value can be maximally one))
	-- If (self.shotsPerSecond-accurateBullets+1) is negative, the math.max() returns the highest value, which is zero as specified in the arguments, so the spread will not exist for the accurate bullets.
	-- The other bullets are linearly spread.
	local spreadDirectionVector = CFrame.Angles(
		Random.new():NextNumber(-spread, spread),
		Random.new():NextNumber(-spread, spread),
		0 -- This axis is not needed because this is the roll axis.
	) -- A CFrame with only the rotation set in the random direction based on the maxSpread property.
	
	local directionCF = CFrame.lookAlong(origin, mouse.UnitRay.Direction.Unit) * spreadDirectionVector -- Getting the CFrame that is at the origin and is looking along the vector that the mouse creates based on it's position on the screen (mouse.UnitRay.Direction) and it's normalized with .Unit() + multiplying it with the random direction CFrame.
	local direction = directionCF.LookVector.Unit -- Getting the direction of the combined CFrames. (when multiplying CFrames you 'join' them together).
	
	local rayParams = RaycastParams.new() -- Creating the new RaycastParams
	rayParams.FilterType = Enum.RaycastFilterType.Exclude -- Setting the filter type so it excludes instances (I think this is the default option, but I'm not sure so I set it just for case).
	rayParams:AddToFilter( {localPlayer.Character, self.viewModel.model} ) --Filtering out the player's character and the viewmodel.
	
	local ray = workspace:Raycast(origin, direction*weaponRange, rayParams) -- Raycasting from the origin (the camera position), in the direction (the direction vector is normalized, so I also multiply it by the distance because the direction also has a magnitude), so even if the model of the gun itself is behind an obstacle, you can still shoot.
	
	-- nil variables that are going to be assigned a value if the ray hits something.
	
	local instance -- This one is for the instance the ray hit
	local position -- The position of the ray intersection
	local hum -- And the humanoid of the character (if the part it hit belongs to a character)
	
	if ray then -- Checking if the raycast was successful (if it hit something)
		instance = ray.Instance -- Assigning the nil variables
		position = ray.Position
		
		local hitPart = Instance.new("Part", workspace) -- A small decoration part.
		hitPart.Size = Vector3.new(0.1, 0.1, 0.1)
		hitPart.Position = position --Setting it's position to the intersection position.
		hitPart.CanCollide = false
		hitPart.CanQuery = false -- Making it immune to raycasts (so it doesn't obstruct them).
		hitPart.BrickColor = BrickColor.new("Black")
		
		local weld = Instance.new("WeldConstraint", workspace) -- A new WeldConstraint instance
		-- Welding the decoration part to the part the ray hit.
		weld.Part0 = hitPart
		weld.Part1 = instance
		
		D:AddItem(hitPart, 5) -- Adding it to the Debris service, so it dissapears after the specfied 5 seconds.
		
		hum = getHumanoidIfInstanceBelongsToCharacter(instance) -- Setting the hum variable to a humanoid of the character (if the part the ray hit belongs to a character)
	end
	
	if hum then -- Checking if the humanoid exists (the thing it hit is a character).
		highlight(0.5, hum.Parent) -- Highlighting the whole character.
	end
	
	remotes.FireShot:FireServer(instance, position, direction) -- Server still checks if ammo and if the shots are legit!
	-- sending the raycast direction + instance and position it hit so I can check if the shot was legit.
	
end

function WeaponsClient.Manager:destroy() -- A method for destroying the manager object (I used it when the player dies so the manager refreshes)
	
	CAS:UnbindAction("shoot")
	CAS:UnbindAction("reload")
	
	if self.viewModel then -- If a viewmodel exists
		self.viewModel:destroy() -- then destroying the viewmodel.
	end
	
	for i, conn in self.connections do -- For each connection saved in the self.connections table
		conn:Disconnect() -- Disconnect it.
	end
	
	self = nil -- Setting self to nil
end

WeaponsClient.ViewModel = {} -- The viewmodel class, plays animations and sounds.
WeaponsClient.ViewModel.__index = WeaponsClient.ViewModel

function WeaponsClient.ViewModel.new(model: Instance) -- The constructor that has one argument, the model.
	local self = {}
	setmetatable(self, WeaponsClient.ViewModel) -- Setting the metatable of self (the object) to The Manager table.
	
	self.model = model:Clone() -- Cloning the specified model in the arguments of the constructor.
	self.model.Parent = workspace -- Setting it's parent to workspace.
	
	self.model.Root.CFrame = workspace.CurrentCamera.CFrame -- Setting the CFrame of the viewmodel at the start without lerping to prevent it from teleporting through the whole map at the start.
	
	local animator = self.model.AnimationController.Animator -- The animatior instance.
	
	self.animations = { -- A table of loaded animations for them to be used later
		idle = animator:LoadAnimation(self.model.Animations.Idle),
		shoot = animator:LoadAnimation(self.model.Animations.Shoot),
		reload = animator:LoadAnimation(self.model.Animations.Reload),
	}
	
	self.animations.idle:Play() -- Playing the idle animation at the start (it's looped and has the animation priority set to idle so the actions can overlap it)
	
	self.connections = {} -- A table which will contain event connections later to be disconnected.
	
	table.insert(self.connections, RS.RenderStepped:Connect(function(dt: number) -- Connecting to the RunService.RenderStepped
		self:tick(dt) -- Calling the tick() method every tick (and passing the delta time - time between individual frames).
	end))
	
	return self
end

function WeaponsClient.ViewModel:tick(dt: number) -- The main loop method
	
	local offset = CFrame.new(0, 0, 0) -- The viewmodel offset (I used it before, now I don't)
	
	local camera = workspace.CurrentCamera -- Getting the player's camera.
		
	local cameraPosCF = CFrame.new(camera.CFrame.Position) -- Creating a CFrame with only a position set, which is the position of the camera.
	local cameraRotationCF = camera.CFrame.Rotation -- Getting the camera's rotation from it's CFrame
	self.model.Root.CFrame = cameraPosCF * self.model.Root.CFrame.Rotation:Lerp(cameraRotationCF, lerpSmoothness * dt) * offset -- Setting the CFrame of the viewmodel's root to the position CFrame of the camera (it's not lerped) and then multiplying it by a CFrame that is the result of lerping the current rotation of the root towards the rotation of the Camera. Finally, multiplying it by the offset.
	
end

function WeaponsClient.ViewModel:reload() -- A method for playing animations and sounds when reloading.
	self.model.Sounds.Reload:Play() -- Playing the reload sound.
	self.animations.reload:Play() -- Playing the loaded reload animation in the self.animations table.
end

function WeaponsClient.ViewModel:cancelReload()
	self.animations.reload:Stop() -- Stopping the reload animation.
end

function WeaponsClient.ViewModel:shoot() -- A method for playing animations and sounds when shooting.
	self.model.Sounds.Shoot:Play() -- Playing the shoot sound.
	self.model.Particles.Particles:Emit(50) -- Emitting particles.
	self.animations.shoot:Play() -- Playing the loaded shooting animation in the self.animations table.
end

function WeaponsClient.ViewModel:destroy() -- A method for destroying the viewmodel object.
	for i, conn in self.connections do -- For each connection saved in the self.connections table
		conn:Disconnect() -- Disconnect it.
	end
	self.model:Destroy() -- destroying the saved model
end

return WeaponsClient
