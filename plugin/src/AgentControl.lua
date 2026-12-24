local AgentSync = require(script.Parent.AgentSync)
local Config = require(script.Parent.Config)

-- One installed plugin serves every checkout on the machine, and checkouts on
-- older templates accept only this exact version, both from `status` and from
-- this file. It names the control contract, which this build still implements
-- in full. Newer templates and the release tag use the build version instead.
local PLUGIN_VERSION = "7.8.0-agent.1"
local BUILD_VERSION = "7.8.0-agent.2"
local AgentControl = {}

local function status(app)
	local endpoint = app.agentEndpoint
	local session = app.serveSession
	local state = if session then session:getStatus() else app.state.appStatus
	local connected = state == "Connected"
	return {
		pluginVersion = PLUGIN_VERSION,
		buildVersion = BUILD_VERSION,
		protocolVersion = Config.protocolVersion,
		status = state,
		address = if connected then app.state.address else nil,
		projectName = if connected then app.state.projectName else nil,
		error = if state == "Error" then app.state.errorMessage else nil,
		agent = endpoint ~= nil,
		checkoutId = endpoint and endpoint.checkoutId,
		sessionId = if connected and endpoint then endpoint.sessionId else nil,
		sync = endpoint and table.clone(endpoint.sync),
	}
end

local function failure(app, message)
	local result = status(app)
	result.status = "Error"
	result.error = message
	result.sync = { ready = false, lastError = message }
	return result
end

function AgentControl.newEndpoint(options)
	local id = options.checkoutId
	local project = options.projectName
	local port = options.port
	local host = options.host or Config.defaultHost
	if host ~= "localhost" and host ~= "127.0.0.1" then
		return nil, "Agent connections must use localhost"
	end
	if type(port) ~= "number" or port % 1 ~= 0 or port < 1 or port > 65535 then
		return nil, "Invalid Rojo port"
	end
	if
		type(id) ~= "string"
		or #id ~= 16
		or not id:match("^[0-9a-f]+$")
		or type(project) ~= "string"
		or #project <= 17
		or project:sub(-17) ~= "@" .. id
	then
		return nil, "Expected a checkout-specific Rojo project name and checkoutId"
	end
	return {
		host = host,
		port = tostring(port),
		projectName = project,
		checkoutId = id,
		sync = { ready = false, unappliedChanges = 0 },
	}
end

local function connect(app, options)
	local endpoint, err = AgentControl.newEndpoint(options)
	if not endpoint then
		return failure(app, err)
	end
	local current = app.agentEndpoint
	if current and current.checkoutId ~= endpoint.checkoutId then
		return failure(app, "Studio is owned by a different checkout")
	end
	if app.serveSession and not current then
		return failure(app, "Disconnect the manual Rojo session first")
	end
	if
		current
		and current.projectName == endpoint.projectName
		and current.port == endpoint.port
		and current.host == endpoint.host
		and app.serveSession
		and current.sync.unappliedChanges == 0
	then
		endpoint = current
	else
		app:endSession()
		app:startSession(endpoint)
	end

	local deadline = os.clock() + 30
	while app.agentEndpoint == endpoint and app.serveSession and app.serveSession:getStatus() == "Connecting" do
		if os.clock() >= deadline then
			app:endSession()
			return failure(app, "Timed out connecting to Rojo")
		end
		task.wait(0.1)
	end
	if app.agentEndpoint ~= endpoint and app.state.appStatus ~= "Error" then
		return failure(app, "Agent connection was cancelled")
	end
	return status(app)
end

local function waitForSync(app, options)
	local endpoint = app.agentEndpoint
	local session = app.serveSession
	if not endpoint or options.checkoutId ~= endpoint.checkoutId or options.projectName ~= endpoint.projectName then
		return failure(app, "Wrong Rojo checkout")
	end
	local timeout = options.timeout or 10
	if
		type(timeout) ~= "number"
		or not (timeout >= 0 and timeout <= 30)
		or type(options.revision) ~= "string"
		or options.revision == ""
	then
		return failure(app, "Expected a revision and a timeout between 0 and 30 seconds")
	end
	local deadline = os.clock() + timeout
	while true do
		if not session or app.serveSession ~= session or session:getStatus() ~= "Connected" then
			return failure(app, "Rojo session changed during verification")
		end
		local sync = endpoint.sync
		if sync.unappliedChanges > 0 then
			sync.lastError = "Rojo could not apply all changes. Reconnect to retry."
			return status(app)
		end
		-- Replacement fallback can yield on HTTP after a patch has started.
		local ok, err = false, "Waiting for the Rojo patch to finish"
		if (sync.applying or 0) == 0 then
			ok, err = AgentSync.verify(game, options.scripts, options.roots)
		end
		if app.serveSession ~= session then
			return failure(app, "Rojo session changed during verification")
		end
		if sync == endpoint.sync then
			sync.ready = ok
			sync.lastError = err
			sync.appliedRevision = if ok then options.revision else nil
			if ok then
				return status(app)
			end
		end
		if os.clock() >= deadline then
			return status(app)
		end
		task.wait(0.1)
	end
end

function AgentControl.invoke(app, command, options)
	if command == "status" then
		return status(app)
	end
	if type(options) ~= "table" then
		return failure(app, "This command requires checkout options")
	end
	if command == "connect" then
		return connect(app, options)
	elseif command == "waitForSync" then
		return waitForSync(app, options)
	elseif command == "disconnect" then
		if not app.agentEndpoint or app.agentEndpoint.checkoutId ~= options.checkoutId then
			return failure(app, "Cannot disconnect a session owned by another checkout or user")
		end
		app:endSession()
		return status(app)
	end
	return failure(app, "Unknown RojoAgentControl command")
end

return AgentControl
