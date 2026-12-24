return function()
	local AgentControl = require(script.Parent.AgentControl)
	local id = "fedcba9876543210"
	local options = { checkoutId = id, projectName = "game@" .. id, port = 34872 }

	it("requires an explicit checkout on a valid loopback port", function()
		expect(AgentControl.newEndpoint(options).port).to.equal("34872")
		expect(AgentControl.newEndpoint({ port = 34872 })).to.equal(nil)
		for _, invalid in
			{
				{ host = "example.com" },
				{ port = 0 },
				{ port = 65536 },
				{ port = 1.5 },
				{ projectName = "game@0000000000000000" },
				{ checkoutId = "" },
			}
		do
			local request = table.clone(options)
			for key, value in invalid do
				request[key] = value
			end
			expect(AgentControl.newEndpoint(request)).to.equal(nil)
		end
	end)

	it("reports the build separately from the control contract older checkouts require", function()
		local result = AgentControl.invoke({ state = {} }, "status")
		expect(result.pluginVersion).to.equal("7.8.0-agent.1")
		expect(result.buildVersion).to.equal("7.8.0-agent.2")
	end)

	it("protects manual sessions and rejects foreign connects, waits and disconnects", function()
		local app = {
			state = { projectName = options.projectName },
			serveSession = {
				getStatus = function()
					return "Connected"
				end,
			},
		}
		expect(AgentControl.invoke(app, "connect", options).status).to.equal("Error")
		app.agentEndpoint = AgentControl.newEndpoint(options)
		app.agentEndpoint.sessionId = "session-1"
		local other = { checkoutId = "aaaaaaaaaaaaaaaa", projectName = "game@aaaaaaaaaaaaaaaa", port = 34873 }
		for _, command in { "connect", "waitForSync", "disconnect" } do
			expect(AgentControl.invoke(app, command, other).status).to.equal("Error")
		end
		local same = AgentControl.invoke(app, "connect", options)
		expect(same.sessionId).to.equal("session-1")
		expect(same.sync.ready).to.equal(false)
		local request = table.clone(options)
		request.revision = "r1"
		request.timeout = 0
		app.agentEndpoint.sync.applying = 1
		local pending = AgentControl.invoke(app, "waitForSync", request)
		expect(pending.sync.ready).to.equal(false)
		expect(pending.sync.lastError).to.equal("Waiting for the Rojo patch to finish")
		app.agentEndpoint.sync.applying = 0
		app.agentEndpoint.sync.unappliedChanges = 1
		local result = AgentControl.invoke(app, "waitForSync", request)
		expect(result.sync.ready).to.equal(false)
		expect(result.sync.unappliedChanges).to.equal(1)
	end)
end
