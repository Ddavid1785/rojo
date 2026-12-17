local AgentSync = {}

local scriptClasses = { Script = true, LocalScript = true, ModuleScript = true }

-- Match the template's unsigned djb2 over UTF-8 bytes, including files
-- checked out with Windows line endings.
local function sourceHash(source)
	source = source:gsub("^\239\187\191", ""):gsub("\r\n", "\n")
	local hash = 5381
	for index = 1, #source do
		hash = (hash * 33 + string.byte(source, index)) % 4294967296
	end
	return hash
end

local function isArray(value)
	if type(value) ~= "table" or #value == 0 then
		return false
	end
	local count = 0
	for key in value do
		if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #value then
			return false
		end
		count += 1
	end
	return count == #value
end

local function resolve(instance, path)
	if not isArray(path) then
		return nil, "Invalid sync path"
	end
	for _, name in ipairs(path) do
		if type(name) ~= "string" or name == "" then
			return nil, "Invalid sync path segment"
		end
		local match
		if instance then
			for _, child in instance:GetChildren() do
				if child.Name == name then
					if match then
						return nil, "Ambiguous sync path at " .. child:GetFullName()
					end
					match = child
				end
			end
		end
		instance = match
	end
	return instance
end

function AgentSync.verify(dataModel, scripts, roots)
	if not isArray(scripts) or not isArray(roots) then
		return false, "Expected nonempty script and root lists"
	end

	local editor = dataModel:GetService("ScriptEditorService")
	local expected = {}
	for _, entry in ipairs(scripts) do
		if type(entry) ~= "table" or not scriptClasses[entry.className] then
			return false, "Invalid sync script"
		end
		local instance, err = resolve(dataModel, entry.path)
		if not instance then
			return false, err or "Missing script " .. table.concat(entry.path, ".")
		end
		if expected[instance] then
			return false, "Duplicate entry for " .. instance:GetFullName()
		end
		expected[instance] = true
		if instance.ClassName ~= entry.className then
			return false, "Wrong script class at " .. instance:GetFullName()
		end

		-- Rojo generates modules from data files such as wally.toml. Their
		-- source is different from the file contents by design.
		if entry.generated ~= nil then
			if entry.generated ~= true or entry.className ~= "ModuleScript" or entry.hash ~= nil then
				return false, "Invalid generated module at " .. instance:GetFullName()
			end
			continue
		end
		-- Rojo's UpdateSourceAsync can still be in flight after a patch.
		local ok, source = pcall(editor.GetEditorSource, editor, instance)
		if not ok or type(source) ~= "string" then
			return false, "Cannot read editor source at " .. instance:GetFullName()
		end
		if sourceHash(source) ~= entry.hash then
			return false, "Source mismatch at " .. instance:GetFullName()
		end
	end

	-- A removed script can still run even when all remaining sources match.
	-- Confine deletion checks to subtrees the caller owns.
	for _, path in ipairs(roots) do
		local root, err = resolve(dataModel, path)
		if err then
			return false, err
		end
		if root then
			local instances = root:GetDescendants()
			table.insert(instances, root)
			for _, instance in instances do
				if scriptClasses[instance.ClassName] and not expected[instance] then
					return false, "Unexpected script " .. instance:GetFullName()
				end
			end
		end
	end
	return true
end

return AgentSync
