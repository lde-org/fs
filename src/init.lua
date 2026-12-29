local path = require("path")

---@class fs.Stat
---@field size number # Size in bytes
---@field accessTime number
---@field modifyTime number
---@field changeTime number? # With fractions of a second, and nobody can set it (Unix only)
---@field type fs.Stat.Type?
---@field mode number? # Permission bits (Unix only)

---@alias fs.Stat.Type fs.DirEntry.Type
---@alias fs.DirEntry.Type "file" | "dir" | "symlink" | "unknown"

---@class fs.DirEntry
---@field name string
---@field type fs.DirEntry.Type

---@alias fs.WatchEvent "create" | "modify" | "delete" | "rename"

---@class fs.Watcher
---@field poll fun()
---@field wait fun()
---@field close fun()

---@class fs.LockOptions
---@field timeout number? # Seconds to wait for whoever has the lock. 0 only tries. Without it, it waits as long as it takes.

---@class fs.raw
---@field takeLock fun(file: string): any, string?, boolean?
---@field dropLock fun(handle: any, file: string)
---@field sleep fun(milliseconds: integer)
---@field exists fun(p: string): boolean
---@field isdir fun(p: string): boolean
---@field islink fun(p: string): boolean
---@field realpath fun(p: string): string? # Where it really is, without any links on the way. nil if it does not exist
---@field isfile fun(p: string): boolean
---@field readdir fun(p: string): (fun(): fs.DirEntry?)?
---@field mkdir fun(p: string): boolean
---@field mklink fun(src: string, dest: string): boolean
---@field rmlink fun(p: string): boolean
---@field stat fun(p: string): fs.Stat?
---@field lstat fun(p: string): fs.Stat?
---@field copyFile fun(src: string, dest: string): boolean
---@field chmod fun(p: string, mode: number): boolean
---@field watch fun(p: string, callback: fun(event: fs.WatchEvent, name: string), opts: { recursive: boolean? }?): fs.Watcher?

local rawfs ---@type fs.raw
if jit.os == "Windows" then
	rawfs = require("fs.raw.windows")
elseif jit.os == "Linux" then
	rawfs = require("fs.raw.linux")
elseif jit.os == "OSX" then
	rawfs = require("fs.raw.macos")
elseif jit.os == "BSD" then
	rawfs = require("fs.raw.bsd")
elseif jit.arch == "wasm32" then
	rawfs = require("fs.raw.web")
else
	error("Unsupported OS: " .. jit.os)
end

---@class fs: fs.raw
local fs = {}

for k, v in pairs(rawfs) do
	fs[k] = v
end

--- Deletes a file, clearing the read-only attribute first on Windows
--- (git marks files read-only there, and DeleteFileA refuses them).
---@param p string
---@return boolean
local function removeFile(p)
	local rm = rawfs.removeFile
	return (rm and rm(p)) or (os.remove(p) ~= nil)
end

---@param p string
---@return string|nil
function fs.read(p)
	local file = io.open(p, "rb")
	if not file then
		return nil
	end

	local content = file:read("*a")
	file:close()

	return content
end

---@param p string
---@param content string
---@return boolean
function fs.write(p, content)
	local file = io.open(p, "wb")
	if not file then
		return false
	end

	file:write(content)
	file:close()

	return true
end

---@param src string
---@param dest string
---@return boolean
function fs.copy(src, dest)
	if fs.isfile(src) then
		return rawfs.copyFile(src, dest)
	end

	local iter = fs.readdir(src)
	if not iter then return false end
	if not fs.isdir(dest) and not fs.mkdir(dest) then return false end

	while true do
		local entry = iter()
		if not entry then break end
		local srcPath = path.join(src, entry.name)
		local destPath = path.join(dest, entry.name)

		local r = fs.copy(srcPath, destPath)
		if not r then
			return false
		end
	end

	return true
end

--- Copy a single file atomically: write to a temp file beside the
--- destination, then rename over it. Unlike fs.copy, an existing destination
--- is never truncated underneath a process that has it open/dlopen'd (mmap'd)
--- — the old inode stays valid until the rename swaps it, so a live mapping
--- is never corrupted by the replacement. Slightly more expensive (an extra
--- rename) and replaces a symlinked destination instead of writing through
--- it, so it's opt-in for callers replacing files that may be in use (native
--- build outputs), not the default copy. On POSIX the swap is fully atomic;
--- on Windows rename cannot replace an existing file, so the destination is
--- removed first (a brief window where it is absent, but never partial).
---@param src string
---@param dest string
---@return boolean
local tmpCounter = 0

--- Returns a temp path next to dest that does not exist yet.
---@param dest string
local function tempCopyPath(dest)
	while true do
		tmpCounter = tmpCounter + 1
		local p = dest .. ".lde-copy-tmp-" .. tostring(os.time()) .. "-" .. tostring(tmpCounter)
		if not fs.exists(p) then return p end
	end
end

--- Safely copies a file from src to dest without leaving any partial reads
---@param src string
---@param dest string
function fs.copyAtomic(src, dest)
	if not fs.isfile(src) then return false end

	local tmp = tempCopyPath(dest)
	if not rawfs.copyFile(src, tmp) then
		fs.delete(tmp) -- remove any partial temp file
		return false
	end

	if os.rename(tmp, dest) then
		return true
	end

	if jit.os == "Windows" and fs.delete(dest) and os.rename(tmp, dest) then
		return true
	end

	fs.delete(tmp)
	return false
end

---@param old string
---@param new string
function fs.move(old, new)
	-- Native rename first: same-device moves are one syscall for files and
	-- dirs alike (on Windows, MoveFileExA also handles cross-volume natively).
	local ok, err = rawfs.moveFile(old, new)
	if ok then return true end

	-- An actual error occurred
	if err ~= "exdev" then
		return false, err
	end

	-- Fall back to methods to avoid cross device move limitations
	local copied
	if fs.isfile(old) then
		copied = fs.copyAtomic(old, new)
	else
		copied = fs.copy(old, new)
	end

	if not copied then
		return false, "Failed to copy"
	end

	local delOk = fs.isdir(old) and fs.rmdir(old) or fs.delete(old)
	if not delOk then
		return false, "Failed to delete"
	end

	return true
end

---@param p string
function fs.delete(p)
	if fs.islink(p) then
		return fs.rmlink(p)
	end
	return removeFile(p)
end

--- Recursively removes a directory and all its contents.
---@param dir string
---@return boolean
function fs.rmdir(dir)
	if not fs.exists(dir) then return false end

	-- Symlinks/junctions: remove the link itself without recursing into the target.
	-- On Windows, junctions require RemoveDirectoryA (not DeleteFileA/os.remove).
	if fs.islink(dir) then
		return fs.rmlink(dir)
	end

		local iter = fs.readdir(dir)

	while true do
		local entry = iter()
		if not entry then break end
		local full = path.join(dir, entry.name)
		if entry.type == "symlink" then
			fs.rmlink(full)
		elseif entry.type == "dir" then
			fs.rmdir(full)
		else
			removeFile(full)
		end
	end

	return fs.rmlink(dir)
end

local sep = string.sub(package.config, 1, 1)
local SLASH = sep == "\\" and "[/\\]" or "/"
local NOT_SLASH = sep == "\\" and "[^/\\]" or "[^/]"

--- `/` separates on every platform, so one glob does for all of them. Windows takes `\` as well; elsewhere that is
--- a letter which a file name may have.
---@param glob string
function fs.globToPattern(glob)
	local pattern = glob
		:gsub("([%^%$%(%)%%%.%[%]%+%-])", "%%%1")
		:gsub(SLASH, SLASH)
		:gsub("%*%*", "\001")
		:gsub("%*", NOT_SLASH .. "*")
		:gsub("%?", NOT_SLASH)
		:gsub("\001", ".*")

	return "^" .. pattern .. "$"
end

--- The literal characters a glob ends with, which every path it matches has to end with too. A
--- walk asks this of a name before it asks the pattern: a tree holds far more files than a glob
--- matches — a C source tree under a built package, most of all — and a suffix comparison is a
--- fraction of a pattern match.
---@param glob string
---@return string? suffix "" when the glob ends in a wildcard
function fs.globSuffix(glob)
	local start = #glob
	while start > 0 do
		local char = glob:sub(start, start)
		if char == "*" or char == "?" then break end
		start = start - 1
	end

	local suffix = glob:sub(start + 1):match(NOT_SLASH .. "*$")
	if suffix == nil or suffix == "" then
		return nil
	end

	return suffix
end

--- Walks a directory tree and yields the paths matching a glob, in the order a recursive read
--- would meet them.
---
--- Nothing under a directory is read before the paths before it were handed back, so a caller that
--- stops early stops the walk: scanning a tree costs what is yielded, not what is under it.
--- `ignore` is asked about every name before it is read or walked into — a build output, a version
--- control directory, and a link back into a package are most of a tree's file count.
---@param cwd string
---@param glob string
---@param opts { absolute: boolean?, followSymlinks: boolean?, ignore: (fun(name: string): boolean?)? }?
---@return fun(): string? path
function fs.scan(cwd, glob, opts)
	if not fs.isdir(cwd) then
		error("not a directory: '" .. cwd .. "'")
	end

	local absolute = opts and opts.absolute or false
	local followSymlinks = opts and opts.followSymlinks or false
	local ignore = opts and opts.ignore

	local pattern = fs.globToPattern(glob)
	local suffix = fs.globSuffix(glob)
	-- One frame per directory being read, so the walk is the recursion it replaces: a directory's
	-- entries are finished before the one after it is opened, and nothing is left to unwind.
	local stack = { { path = cwd, iter = fs.readdir(cwd) } }

	return function()
		while true do
			local frame = stack[#stack]
			if not frame then return nil end
			local entry = frame.iter and frame.iter()
			if not entry then
				stack[#stack] = nil
			else
				local name = entry.name
				local entryType = entry.type
				-- What a file is named decides most of the walk: a name the glob cannot end with
				-- is not a path it can match, and the whole of the match is left unasked. Only a
				-- file is settled by its name — a link is walked into, whatever it is called.
				local candidate = entryType ~= "file" or suffix == nil or name:sub(-#suffix) == suffix

				if candidate then
					local entryPath = frame.path .. sep .. name

					-- d_type can be DT_UNKNOWN on some filesystems; fall back to lstat
					if entryType == "unknown" then
						local s = fs.lstat(entryPath)
						entryType = s and s.type or "unknown"
					end

					-- Resolve symlinks when followSymlinks is set
					if entryType == "symlink" and followSymlinks then
						local s = fs.stat(entryPath)
						entryType = s and s.type or "unknown"
					end

					if not (ignore and ignore(name)) then
						if entryType == "dir" then
							local inner = fs.readdir(entryPath)
							if inner then
								stack[#stack + 1] = { path = entryPath, iter = inner }
							end
						elseif entryType == "file" and string.find(entryPath, pattern) then
							-- What was put in front of the names above.
							return absolute and entryPath or entryPath:sub(#cwd + #sep + 1)
						end
					end
				end
			end
		end
	end
end

--- A lock between processes, which only one of them has.
---@class fs.Lock
---@field private file string
---@field private handle any
local Lock = {}
Lock.__index = Lock

--- Gives it back. Nothing happens the second time.
function Lock:unlock()
	local handle = self.handle
	self.handle = nil
	if handle ~= nil then fs.dropLock(handle, self.file) end
end

--- How long Windows may take to delete a file.
local DELETE_SECONDS = 2
local MAX_PAUSE = 20

--- Locks a file or a directory, so that no other `fs.lock` of the same path gets it until `unlock`, in this process
--- or in another one. The end of the process unlocks it as well, also if it is killed.
---
--- What is locked is `<path>.lock`, which is only there meanwhile. So the path itself does not have to exist, and may
--- be deleted or replaced. The lock is a promise: who does not ask for it is not kept out.
---@param p string
---@param options fs.LockOptions?
---@return fs.Lock? lock
---@return string? err
function fs.lock(p, options)
	local file = p:gsub(sep == "\\" and "[/\\]+$" or "/+$", "") .. ".lock"
	local timeout = options and options.timeout or math.huge
	local waited, pause = 0, 1
	while true do
		local handle, err, isDeleting = fs.takeLock(file)
		if handle ~= nil then return setmetatable({ file = file, handle = handle }, Lock) end
		if err and not (isDeleting and waited < DELETE_SECONDS) then return nil, "cannot lock " .. p .. ": " .. err end
		if waited >= timeout then return nil, p .. " is locked by somebody else" end
		fs.sleep(pause)
		waited = waited + pause / 1000
		pause = math.min(pause * 2, MAX_PAUSE)
	end
end

---@param dir string
function fs.mkdirAll(dir)
	if fs.isdir(dir) then return end
	fs.mkdirAll(path.dirname(dir))
	fs.mkdir(dir)
end

return fs
