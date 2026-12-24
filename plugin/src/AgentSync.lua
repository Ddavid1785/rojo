local AgentSync = {}

local scriptClasses = { Script = true, LocalScript = true, ModuleScript = true }

-- The template hashes files as UTF-8 without a byte order mark and with Unix
-- line endings, even when they were checked out differently.
local function normalize(source)
	source = source:gsub("^\239\187\191", "")
	-- Scanning with gsub costs as much as djb2, and few sources need it.
	if source:find("\r\n", 1, true) then
		source = source:gsub("\r\n", "\n")
	end
	return source
end

-- Older templates send an unsigned djb2, which takes tens of milliseconds in
-- a large game. Newer ones send hex BLAKE3 so that the engine can hash.
local function djb2(source)
	local hash = 5381
	for index = 1, #source do
		hash = (hash * 33 + string.byte(source, index)) % 4294967296
	end
	return hash
end

local function blake3(dataModel, source)
	local ok, digest = pcall(function()
		local encoding = dataModel:GetService("EncodingService")
		return encoding:ComputeStringHash(source, Enum.HashAlgorithm.Blake3)
	end)
	if not ok then
		return nil, tostring(digest)
	end
	if type(digest) ~= "string" or #digest ~= 32 then
		return nil, "expected a 32-byte digest"
	end
	return string.format(string.rep("%02x", 32), string.byte(digest, 1, 32))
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

local function indexChildren(index, parent)
	local children = {}
	for _, child in parent:GetChildren() do
		local first = children[child.Name]
		if first then
			index.ambiguous[first] = true
		else
			children[child.Name] = child
		end
	end
	index.children[parent] = children
	return children
end

local function resolve(index, instance, path)
	if not isArray(path) then
		return nil, "Invalid sync path"
	end
	for _, name in ipairs(path) do
		if type(name) ~= "string" or name == "" then
			return nil, "Invalid sync path segment"
		end
		local match
		if instance then
			match = (index.children[instance] or indexChildren(index, instance))[name]
			if match and index.ambiguous[match] then
				return nil, "Ambiguous sync path at " .. match:GetFullName()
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
	-- Only valid within this call, since the tree can change between calls.
	local index = { children = {}, ambiguous = {} }
	for _, entry in ipairs(scripts) do
		if type(entry) ~= "table" or not scriptClasses[entry.className] then
			return false, "Invalid sync script"
		end
		local instance, err = resolve(index, dataModel, entry.path)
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
		source = normalize(source)
		local hash, hashErr
		if type(entry.hash) == "number" then
			hash = djb2(source)
		elseif type(entry.hash) == "string" then
			hash, hashErr = blake3(dataModel, source)
		else
			hashErr = "expected a number or a hex string"
		end
		if not hash then
			return false, "Cannot hash source at " .. instance:GetFullName() .. ": " .. hashErr
		end
		if hash ~= entry.hash then
			return false, "Source mismatch at " .. instance:GetFullName()
		end
	end

	-- A removed script can still run even when all remaining sources match.
	-- Confine deletion checks to subtrees the caller owns.
	for _, path in ipairs(roots) do
		local root, err = resolve(index, dataModel, path)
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
