return function()
	local AgentSync = require(script.Parent.AgentSync)
	local roots = { { "Source" }, { "Optional", "Tests" } }
	local module = { path = { "Source", "Sample" }, className = "ModuleScript", hash = 35306763 }
	local container, source, editor, dataModel

	beforeEach(function()
		container = Instance.new("Folder")
		source = Instance.new("Folder")
		source.Name = "Source"
		source.Parent = container
		local sample = Instance.new("ModuleScript")
		sample.Name = "Sample"
		sample.Parent = source

		-- TestEZ also runs in a server script without editor privileges.
		editor = {
			GetEditorSource = function()
				return "return 42"
			end,
		}
		dataModel = {
			GetService = function(_, name)
				assert(name == "ScriptEditorService", "Unexpected service")
				return editor
			end,
			GetChildren = function()
				return container:GetChildren()
			end,
		}
	end)

	afterEach(function()
		container:Destroy()
	end)

	it("verifies the latest editor text including normalized UTF-8 bytes", function()
		local entry = { path = module.path, className = "ModuleScript", hash = 3200534724 }
		expect(AgentSync.verify(dataModel, { entry }, roots)).to.equal(false)
		editor.GetEditorSource = function()
			return '\239\187\191return "✓"\r\n'
		end
		expect(AgentSync.verify(dataModel, { entry }, roots)).to.equal(true)
	end)

	it("rejects missing scripts, ambiguous paths, wrong classes and unreadable sources", function()
		source.Name = "Moved"
		expect(AgentSync.verify(dataModel, { module }, roots)).to.equal(false)
		source.Name = "Source"
		local duplicate = source:Clone()
		duplicate.Parent = container
		expect(AgentSync.verify(dataModel, { module }, roots)).to.equal(false)
		duplicate:Destroy()
		local wrongClass = { path = module.path, className = "Script", hash = module.hash }
		expect(AgentSync.verify(dataModel, { wrongClass }, roots)).to.equal(false)
		editor.GetEditorSource = function()
			error("Denied")
		end
		expect(AgentSync.verify(dataModel, { module }, roots)).to.equal(false)
	end)

	it("checks for stale scripts only under managed roots, even if a whole subtree was deleted", function()
		local stale = Instance.new("LocalScript")
		stale.Parent = container
		expect(AgentSync.verify(dataModel, { module }, roots)).to.equal(true)
		stale.Parent = source.Sample
		expect(AgentSync.verify(dataModel, { module }, roots)).to.equal(false)
		local optional = Instance.new("Folder")
		optional.Name = "Optional"
		optional.Parent = container
		stale.Name = "Tests"
		stale.Parent = optional
		expect(AgentSync.verify(dataModel, { module }, roots)).to.equal(false)
	end)

	it("allows generated modules without a raw file hash but still verifies their paths", function()
		local entry = { path = module.path, className = "ModuleScript", generated = true }
		expect(AgentSync.verify(dataModel, { entry }, roots)).to.equal(true)
		entry.hash = module.hash
		expect(AgentSync.verify(dataModel, { entry }, roots)).to.equal(false)
		entry.hash = nil
		source:ClearAllChildren()
		expect(AgentSync.verify(dataModel, { entry }, roots)).to.equal(false)
	end)

	it("rejects empty, malformed and duplicate entries", function()
		expect(AgentSync.verify(dataModel, {}, roots)).to.equal(false)
		expect(AgentSync.verify(dataModel, { module }, {})).to.equal(false)
		expect(AgentSync.verify(dataModel, { module, module }, roots)).to.equal(false)
		expect(AgentSync.verify(dataModel, { [1] = module, [3] = module }, roots)).to.equal(false)
		expect(AgentSync.verify(dataModel, { module }, { { "Missing", 42 } })).to.equal(false)
		local incomplete = { path = module.path, className = "ModuleScript" }
		expect(AgentSync.verify(dataModel, { incomplete }, roots)).to.equal(false)
	end)
end
