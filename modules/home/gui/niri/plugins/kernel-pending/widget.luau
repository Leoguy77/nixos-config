--!nonstrict
-- The profile is the system that will boot. `nixos-rebuild switch` moves both
-- /run/current-system and the profile, while `nixos-rebuild boot` moves the
-- profile alone -- so the profile is the only path common to both, and the one
-- that answers "what will the next boot run". Neither of them changes the
-- running kernel, which is the whole point: the mismatch this widget reports
-- is a switched generation whose kernel differs from the one in memory.
local BOOT = "/run/booted-system/"
local NEXT = "/nix/var/nix/profiles/system/"
local FILES = { "kernel", "initrd", "kernel-modules" }

-- Store hash -> human version, e.g. "2y1h41j1...-linux-7.3.5" -> "7.3.5".
local function version(path)
	for part in tostring(path):gmatch("[^/]+") do
		local v = part:match("linux%-(%d[%w%.%-]*)$")
		if v then
			return v
		end
	end
	return "?"
end

local rendered

local function render(reboot)
	barWidget.setVisible(reboot ~= nil)
	if reboot == nil then
		return
	end
	barWidget.setGlyph("refresh")
	barWidget.setText(reboot.installed)
	barWidget.setColor("tertiary")
	barWidget.setTooltip({
		{ key = "Reboot to apply", value = reboot.installed },
		{ key = "Running", value = reboot.running },
	})
end

render(nil)

-- The links move when a rebuild switches the profile, so re-read them every
-- minute instead of once at load.
function update()
	noctalia.setUpdateInterval(60 * 1000)
	local out = {}
	for _, f in ipairs(FILES) do
		out[#out + 1] = BOOT .. f
		out[#out + 1] = NEXT .. f
	end
	local argv = { "readlink", "-f" }
	for _, p in ipairs(out) do
		argv[#argv + 1] = p
	end
	noctalia.runAsync(argv, function(result)
		if result.exitCode ~= 0 then
			return
		end
		local paths = {}
		for line in tostring(result.stdout):gmatch("[^\n]+") do
			paths[#paths + 1] = line
		end
		if #paths ~= 6 then
			return
		end
		local reboot
		if not (paths[1] == paths[2] and paths[3] == paths[4] and paths[5] == paths[6]) then
			reboot = { running = version(paths[1]), installed = version(paths[2]) }
		end
		-- Only log what changed; update() runs every minute.
		local key = reboot and (reboot.running .. ">" .. reboot.installed) or "none"
		if key ~= rendered then
			rendered = key
			noctalia.log("kernel-pending: " .. key)
		end
		render(reboot)
	end)
end
