--!strict
-- The window half: the palette row and chord that open the block, and the route that opens a
-- list file (`*.prs.json`) in it.

local KIND = "prs.list"

-- Where hermes-tern writes the list of pull requests a Hermes pane's session linked, by Tern pane id.
local function hermes_list(pane: number): string?
	local home = tern.getenv("HERMES_HOME") or ""
	if home == "" then
		local user = tern.getenv("HOME")
		if not user then
			return nil
		end
		home = user .. "/.hermes"
	end
	local path = home .. "/plugin-data/hermes-tern/panes/" .. pane .. ".prs.json"
	return if tern.fs.exists(path) then path else nil
end

-- The block this window opened for each host + target (list file path or remote pane id), so
-- opening it again focuses that block (which re-reads the file and opens its newly selected pull
-- request) instead of adding another.
local opened: { [string]: number } = {}

local function open_key(host: string, target_key: string): string
	return string.lower(host) .. "\0" .. target_key
end

-- Maps a Hermes pane's list file (`.../panes/<id>.prs.json`) to the same key `open_list` uses
-- (`pane:<id>`), so opening via Cmd+K and clicking the PR pill never spawn duplicate blocks.
local function canonical_target(path: string): string
	local pane_id = string.match(string.lower(path), "/panes/(%d+)%.prs%.json$")
	return if pane_id then "pane:" .. pane_id else path
end

local function is_current_host(req_host: string, current: ManagedHost): boolean
	if req_host == "" then
		return true
	end
	local h = string.lower(req_host)
	return h == string.lower(current.name) or (h == "local" and current.kind == "local")
end

-- Focuses the block showing `target_key` on `host`, or opens one to the right of `target`; its pane.
local function show_list(cx: WindowCx, host: string, target_key: string, args: { string }, target: number?): number?
	local key = open_key(host, target_key)
	local pane = opened[key]
	for _, p in cx.session:panes() do
		if pane and p.pane == pane and p.block == KIND and not p.parked then
			cx.layout:focus(pane)
			return pane
		end
	end
	local new = cx:new_block(KIND, args, "beside", { target = target, dir = "right", ratio = 0.45 })
	if new then
		opened[key] = new
	end
	return new
end

local function open_list(cx: WindowCx)
	local focused = cx.session:focused()
	local host = cx.hosts:current()
	-- From a local Hermes pane: a block for its session's pull requests, to its right.
	local list = if focused and host.kind == "local" then hermes_list(focused) else nil
	if focused and list then
		show_list(cx, host.name, canonical_target(list), { list }, focused)
		return
	end
	-- From a remote host (e.g. VM): the window cannot stat the remote filesystem, so hand the
	-- focused pane id to the remote host half to resolve `$HERMES_HOME/.../panes/<pane>.prs.json`.
	if focused and host.kind == "remote" then
		if show_list(cx, host.name, "pane:" .. focused, { "--pane=" .. focused }, focused) == nil then
			cx:toast("error", "Pull requests is not loaded on " .. host.name, "Install the plugin on the remote host: tern plugin install github.com/alt-glitch/tern-plugins/prs")
		end
		return
	end
	-- Anywhere else: the block already open in this window (each open block polls GitHub), else a new one.
	for _, pane in cx.session:panes() do
		if pane.block == KIND and not pane.parked then
			cx.layout:focus(pane.pane)
			return
		end
	end
	if cx:new_block(KIND, nil, "beside", { dir = "right", ratio = 0.45 }) == nil then
		cx:toast("error", "Pull requests is not loaded on this host", "Install the plugin where your panes run.")
	end
end

tern.command({
	id = "open",
	title = "Pull requests",
	icon = "merge",
	keys = { "alt+shift+cmd+p" },
	run = open_list,
})

-- `tern open <file>.prs.json` from a program shows its list to the right of the focused pane (the
-- program's, when it asked from a click there), once per file.
tern.route.open(function(req: OpenRequest, cx: WindowCx): RouteDecision?
	if string.sub(string.lower(req.path), -9) ~= ".prs.json" then
		return nil
	end
	local current = cx.hosts:current()
	local host_key = if req.host == "" then current.name else req.host
	-- Only use `cx:new_block` when the file lives on the window's current host; otherwise let Tern
	-- open the block directly on `req.host`.
	if is_current_host(req.host, current) and show_list(cx, host_key, canonical_target(req.path), { req.path }, cx.session:focused()) then
		return { handled = true }
	end
	return { block = KIND, args = { req.path } }
end)
