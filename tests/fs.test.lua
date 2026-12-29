local test = require("lde-test")
local fs = require("fs")
local env = require("env")
local path = require("path")

local tmpBase = path.join(env.tmpdir(), "lde-fs-pkg-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

-- helpers
local function tmp(name)
	return path.join(tmpBase, name)
end

--
-- exists / isfile / isdir
--

test.it("exists returns false for missing path", function()
	test.falsy(fs.exists(tmp("no-such-file")))
end)

test.it("write creates a file and exists returns true", function()
	local p = tmp("hello.txt")
	test.truthy(fs.write(p, "hello"))
	test.truthy(fs.exists(p))
	test.truthy(fs.isfile(p))
	test.falsy(fs.isdir(p))
end)

test.it("read returns written content", function()
	local p = tmp("read-test.txt")
	fs.write(p, "content123")
	test.equal(fs.read(p), "content123")
end)

test.it("read returns nil for missing file", function()
	test.falsy(fs.read(tmp("missing.txt")))
end)

--
-- mkdir / isdir
--

test.it("mkdir creates a directory", function()
	local d = tmp("mydir")
	test.truthy(fs.mkdir(d))
	test.truthy(fs.isdir(d))
	test.falsy(fs.isfile(d))
end)

--
-- stat
--

test.it("stat returns size and modifyTime for a file", function()
	local p = tmp("stat-test.txt")
	fs.write(p, "abcde")
	local s = fs.stat(p)
	test.truthy(s)
	test.equal(s.size, 5)
	test.truthy(s.modifyTime)
	test.equal(s.type, "file")
end)

test.it("stat returns type=dir for a directory", function()
	local d = tmp("stat-dir")
	fs.mkdir(d)
	local s = fs.stat(d)
	test.truthy(s)
	test.equal(s.type, "dir")
end)

test.it("stat returns nil for missing path", function()
	test.falsy(fs.stat(tmp("nope")))
end)

--
-- delete
--

test.it("delete removes a file", function()
	local p = tmp("del-me.txt")
	fs.write(p, "bye")
	test.truthy(fs.delete(p))
	test.falsy(fs.exists(p))
end)

--
-- rmdir
--

test.it("rmdir removes a directory recursively", function()
	local d = tmp("rmdir-test")
	fs.mkdir(d)
	fs.write(path.join(d, "a.txt"), "a")
	fs.mkdir(path.join(d, "sub"))
	fs.write(path.join(d, "sub", "b.txt"), "b")
	test.truthy(fs.rmdir(d))
	test.falsy(fs.exists(d))
end)

--
-- copy
--

test.it("copy copies a file", function()
	local src = tmp("copy-src.txt")
	local dst = tmp("copy-dst.txt")
	fs.write(src, "copied!")
	test.truthy(fs.copy(src, dst))
	test.equal(fs.read(dst), "copied!")
end)

test.it("copy copies a directory recursively", function()
	local src = tmp("copy-dir-src")
	local dst = tmp("copy-dir-dst")
	fs.mkdir(src)
	fs.write(path.join(src, "f.txt"), "hi")
	fs.mkdir(path.join(src, "sub"))
	fs.write(path.join(src, "sub", "g.txt"), "there")
	test.truthy(fs.copy(src, dst))
	test.equal(fs.read(path.join(dst, "f.txt")), "hi")
	test.equal(fs.read(path.join(dst, "sub", "g.txt")), "there")
end)

--
-- move
--

test.it("move renames a file", function()
	local src = tmp("move-src.txt")
	local dst = tmp("move-dst.txt")
	fs.write(src, "moved")
	test.truthy(fs.move(src, dst))
	test.falsy(fs.exists(src))
	test.equal(fs.read(dst), "moved")
end)

test.it("move removes source directory after moving", function()
	local src = tmp("move-dir-src")
	local dst = tmp("move-dir-dst")
	fs.mkdir(src)
	fs.write(path.join(src, "file.txt"), "content")
	test.truthy(fs.move(src, dst))
	test.falsy(fs.exists(src))
	test.equal(fs.read(path.join(dst, "file.txt")), "content")
end)

--
-- readdir
--

test.it("readdir iterates directory entries", function()
	local d = tmp("readdir-test")
	fs.mkdir(d)
	fs.write(path.join(d, "one.txt"), "")
	fs.write(path.join(d, "two.txt"), "")

	local names = {}
	local iter = assert(fs.readdir(d))
	while true do
		local entry = iter()
		if not entry then break end
		names[#names + 1] = entry.name
	end
	table.sort(names)
	test.equal(#names, 2)
	test.equal(names[1], "one.txt")
	test.equal(names[2], "two.txt")
end)

test.it("readdir returns nil for missing directory", function()
	test.falsy(fs.readdir(tmp("no-dir")))
end)

-- Names outside ASCII, and outside any single Windows code page: Latin, CJK and an emoji beyond
-- the Basic Multilingual Plane, which UTF-16 spells as a surrogate pair.
local unicodeName = "Ant\195\180nio \230\151\165\230\156\172 \240\159\142\181"

-- The same name as Windows stores it. A file made through fs alone would pass even with the
-- narrow calls: they misread the UTF-8 the same way going in and coming out. One made by the wide
-- call is the file Explorer or a download leaves behind.
local unicodeNameW = table.concat({
	"A\0n\0t\0\244\0n\0i\0o\0 \0", -- "Antônio "
	"\229\101\44\103 \0", -- U+65E5 U+672C, then a space
	"\60\216\181\223", -- U+1F3B5 as the surrogates D83C DFB5
	".\0t\0x\0t\0\0\0",
})

--- Creates `dir`/<unicodeName>.txt through CreateFileW, holding `content`.
---@param dir string
---@param content string
local function createWide(dir, content)
	local ffi = require("ffi")
	local kernel32 = ffi.load("kernel32")
	pcall(ffi.cdef, [[ int WriteFile(void* hFile, const void* lpBuffer, uint32_t nNumberOfBytesToWrite,
		uint32_t* lpNumberOfBytesWritten, void* lpOverlapped); ]])
	local dirW = {}
	for at = 1, #dir do dirW[at] = dir:sub(at, at) .. "\0" end
	local full = table.concat(dirW) .. "\\\0" .. unicodeNameW
	local GENERIC_WRITE, CREATE_ALWAYS = 0x40000000, 2
	local handle = kernel32.CreateFileW(ffi.cast("const uint16_t*", full), GENERIC_WRITE, 0, nil, CREATE_ALWAYS, 0, nil)
	assert(handle ~= ffi.cast("void*", -1), "CreateFileW failed")
	kernel32.WriteFile(handle, content, #content, ffi.new("uint32_t[1]"), nil)
	kernel32.CloseHandle(handle)
end

test.skipIf(jit.os ~= "Windows")("readdir hands back a name Windows stores as UTF-8", function()
	local d = tmp("readdir-unicode")
	fs.rmdir(d)
	fs.mkdir(d)
	createWide(d, "tone")

	local iter = assert(fs.readdir(d))
	local entry = assert(iter())
	test.equal(entry.name, unicodeName .. ".txt")
	test.equal(entry.type, "file")
	test.equal(iter(), nil)
	fs.rmdir(d)
end)

test.skipIf(jit.os ~= "Windows")("every call and io.open take the UTF-8 path a listing hands back", function()
	local d = tmp("unicode-ops")
	fs.rmdir(d)
	fs.mkdir(d)
	createWide(d, "tone")

	local file = path.join(d, unicodeName .. ".txt")
	test.truthy(fs.exists(file))
	test.truthy(fs.isfile(file))
	test.equal(fs.read(file), "tone", "io.open opens it too")
	test.equal(assert(fs.stat(file)).size, 4)

	local sub = path.join(d, unicodeName)
	test.truthy(fs.mkdir(sub))
	test.truthy(fs.isdir(sub))

	local copied = path.join(sub, unicodeName .. " copy.txt")
	test.truthy(fs.copy(file, copied))
	test.equal(fs.read(copied), "tone")

	local moved = path.join(sub, unicodeName .. " moved.txt")
	test.truthy(fs.move(copied, moved))
	test.falsy(fs.exists(copied))
	test.equal(fs.read(moved), "tone")

	test.truthy(fs.delete(moved))
	test.falsy(fs.exists(moved))
	test.truthy(fs.delete(file))
	test.truthy(fs.rmdir(d))
	test.falsy(fs.exists(d))
end)

--
-- symlinks
--

test.it("mklink creates a symlink and islink detects it", function()
	local target = tmp("link-target.txt")
	local link   = tmp("link-itself")
	fs.write(target, "target")
	test.truthy(fs.mklink(target, link))
	-- On Windows, file symlinks fall back to hard links when Developer Mode is
	-- disabled. Hard links are not reparse points, so islink returns false.
	if jit.os ~= "Windows" then
		test.truthy(fs.islink(link))
	else
		test.truthy(fs.exists(link))
	end
end)

test.it("islink is false for a regular file and a directory", function()
	local file = tmp("islink-plain.txt")
	local dir  = tmp("islink-dir")
	fs.write(file, "plain")
	fs.mkdir(dir)
	test.falsy(fs.islink(file))
	test.falsy(fs.islink(dir))
end)

test.it("rmlink removes a symlink", function()
	local target = tmp("rmlink-target.txt")
	local link   = tmp("rmlink-link")
	fs.write(target, "t")
	fs.mklink(target, link)
	test.truthy(fs.rmlink(link))
	test.falsy(fs.exists(link))
end)

test.it("dangling directory link reports as missing", function()
	-- Directory links are junctions on Windows and symlinks on POSIX; both
	-- are reparse points whose target can disappear underneath them.
	local target = tmp("dangling-dir-target")
	local link   = tmp("dangling-dir-link")
	fs.rmdir(target)
	fs.rmdir(link)
	fs.mkdir(target)
	fs.write(path.join(target, "f.txt"), "x")
	test.truthy(fs.mklink(target, link))

	-- A valid link resolves through to its target.
	test.truthy(fs.exists(link))
	test.truthy(fs.isdir(link))
	test.truthy(fs.stat(link))

	-- Wipe the target so the link dangles. GetFileAttributesA reports the link
	-- itself without following, which used to make a dangling junction look
	-- like a valid directory; exists/isdir/stat must see the missing target
	-- (regression: installIsIntact treated a wiped dep as still installed).
	fs.rmdir(target)
	test.truthy(fs.islink(link)) -- the link itself is still there
	test.falsy(fs.exists(link))
	test.falsy(fs.isdir(link))
	test.falsy(fs.stat(link))
	test.falsy(fs.isfile(link))

	fs.rmlink(link)
end)

test.skipIf(jit.os == "Windows")("dangling file symlink reports as missing", function()
	-- Windows file links fall back to hard links without Developer Mode, which
	-- keep the data alive instead of dangling, so this is POSIX-only.
	local target = tmp("dangling-file-target")
	local link   = tmp("dangling-file-link")
	fs.write(target, "x")
	test.truthy(fs.mklink(target, link))
	test.truthy(fs.exists(link))
	test.truthy(fs.isfile(link))

	os.remove(target)
	test.truthy(fs.islink(link))
	test.falsy(fs.exists(link))
	test.falsy(fs.isfile(link))
	test.falsy(fs.stat(link))

	fs.rmlink(link)
end)

--
-- scan
--

---@param cwd string
---@param glob string
---@param opts? { absolute: boolean?, followSymlinks: boolean?, ignore: (fun(name: string): boolean?)? }
local function scan(cwd, glob, opts)
	---@type string[]
	local found = {}
	for p in fs.scan(cwd, glob, opts) do found[#found + 1] = assert(p) --[[@as string]] end
	return found
end

test.it("scan finds files matching glob", function()
	local d = tmp("scan-test")
	fs.mkdir(d)
	fs.mkdir(path.join(d, "sub"))
	fs.write(path.join(d, "a.lua"), "")
	fs.write(path.join(d, "b.txt"), "")
	fs.write(path.join(d, "sub", "c.lua"), "")

	local results = scan(d, "**.lua")
	test.equal(#results, 2)
end)

--
-- watch
--

test.it("watch returns a watcher for an existing directory", function()
	local d = tmp("watch-test")
	fs.mkdir(d)
	local w = fs.watch(d, function() end)
	test.truthy(w)
	w.close()
end)

test.it("watch detects file creation via poll", function()
	local d = tmp("watch-create")
	fs.mkdir(d)

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end)
	test.truthy(w)

	fs.write(path.join(d, "new.txt"), "hello")

	-- Give the OS a moment to register the event, then poll
	local deadline = os.clock() + 1
	while #events == 0 and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.truthy(#events > 0)
	test.equal(events[1].event, "create")
end)

test.it("watch reports a non-ASCII name as UTF-8", function()
	local d = tmp("watch-unicode")
	fs.mkdir(d)

	local names = {}
	local w = assert(fs.watch(d, function(_, name) names[#names + 1] = name end))
	fs.write(path.join(d, unicodeName .. ".txt"), "hello")

	local deadline = os.clock() + 1
	while #names == 0 and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.equal(names[1], unicodeName .. ".txt")
end)

test.it("watch detects file modification via poll", function()
	local d = tmp("watch-modify")
	fs.mkdir(d)
	local p = path.join(d, "mod.txt")
	fs.write(p, "v1")

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end)
	test.truthy(w)

	fs.write(p, "v2")

	local deadline = os.clock() + 1
	while #events == 0 and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.truthy(#events > 0)
end)

test.it("watch detects each file which is moved over another one", function()
	local d = tmp("watch-replace")
	fs.mkdir(d)
	fs.write(path.join(d, "a.txt"), "1")
	local names = {}
	local w = assert(fs.watch(d, function(_, name) names[name] = true end))
	for i = 2, 3 do
		local new = path.join(tmpBase, "watch-replace-new")
		fs.write(new, tostring(i))
		fs.move(new, path.join(d, "a.txt"))
		names = {}
		local deadline = os.time() + 3
		while not names["a.txt"] and os.time() < deadline do w.poll() end
		test.truthy(names["a.txt"], "version " .. i)
	end
	w.close()
end)

test.it("watch detects file deletion via poll", function()
	local d = tmp("watch-delete")
	fs.mkdir(d)
	local p = path.join(d, "gone.txt")
	fs.write(p, "bye")

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end)
	test.truthy(w)

	fs.delete(p)

	local deadline = os.clock() + 1
	while #events == 0 and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.truthy(#events > 0)
	test.equal(events[1].event, "delete")
end)

test.it("wait blocks until file creation", function()
	local d = tmp("wait-create")
	fs.mkdir(d)

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end)
	test.truthy(w)

	-- Write in a coroutine so wait() can block the main thread
	local co = coroutine.create(function()
		fs.write(path.join(d, "new.txt"), "hello")
	end)

	-- Issue the write before wait() so the event is queued
	coroutine.resume(co)
	w.wait()

	w.close()
	test.truthy(#events > 0)
	test.equal(events[1].event, "create")
end)

test.it("wait blocks until file modification", function()
	local d = tmp("wait-modify")
	fs.mkdir(d)
	local p = path.join(d, "mod.txt")
	fs.write(p, "v1")

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end)
	test.truthy(w)

	fs.write(p, "v2")
	w.wait()

	w.close()
	test.truthy(#events > 0)
end)

test.it("wait blocks until file deletion", function()
	local d = tmp("wait-delete")
	fs.mkdir(d)
	local p = path.join(d, "gone.txt")
	fs.write(p, "bye")

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end)
	test.truthy(w)

	fs.delete(p)
	w.wait()

	w.close()
	test.truthy(#events > 0)
	test.equal(events[1].event, "delete")
end)

--
-- watch recursive
--

test.it("watch recursive detects file creation in subdirectory via poll", function()
	local d = tmp("watch-rec-create")
	local sub = path.join(d, "sub")
	fs.mkdir(d)
	fs.mkdir(sub)

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end, { recursive = true })
	test.truthy(w)

	fs.write(path.join(sub, "deep.txt"), "hello")

	local deadline = os.clock() + 1
	while #events == 0 and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.truthy(#events > 0)
	test.equal(events[1].event, "create")
end)

test.it("watch recursive detects file modification in subdirectory via poll", function()
	local d = tmp("watch-rec-modify")
	local sub = path.join(d, "sub")
	fs.mkdir(d)
	fs.mkdir(sub)
	local p = path.join(sub, "mod.txt")
	fs.write(p, "v1")

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end, { recursive = true })
	test.truthy(w)

	fs.write(p, "v2")

	local deadline = os.clock() + 1
	while #events == 0 and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.truthy(#events > 0)
end)

test.it("watch recursive detects creation in newly created subdirectory", function()
	local d = tmp("watch-rec-newdir")
	fs.mkdir(d)

	local events = {}
	local w = fs.watch(d, function(event, name)
		events[#events + 1] = { event = event, name = name }
	end, { recursive = true })
	test.truthy(w)

	local sub = path.join(d, "newdir")
	fs.mkdir(sub)

	-- Block on the mkdir event so the watcher can register the new subdir
	w.wait()

	local before = #events
	fs.write(path.join(sub, "file.txt"), "hi")

	local deadline = os.clock() + 1
	while #events == before and os.clock() < deadline do
		w.poll()
	end

	w.close()
	test.truthy(#events > before)
end)


--
-- rmdir edge cases
--

test.it("rmdir returns false for non-existent directory", function()
	test.falsy(fs.rmdir(tmp("rmdir-missing")))
end)

test.it("rmdir removes an empty directory", function()
	local d = tmp("rmdir-empty")
	fs.mkdir(d)
	test.truthy(fs.rmdir(d))
	test.falsy(fs.exists(d))
end)

test.it("rmdir removes deeply nested directories", function()
	local d = tmp("rmdir-deep")
	local deep = path.join(d, "a", "b", "c")
	-- mkdir only creates one level, so build manually
	fs.mkdir(d)
	fs.mkdir(path.join(d, "a"))
	fs.mkdir(path.join(d, "a", "b"))
	fs.mkdir(deep)
	fs.write(path.join(deep, "leaf.txt"), "x")
	test.truthy(fs.rmdir(d))
	test.falsy(fs.exists(d))
end)

test.it("rmdir on a symlink to a directory removes only the link", function()
	local target = tmp("rmdir-link-target")
	local link   = tmp("rmdir-link-itself")
	fs.mkdir(target)
	fs.mklink(target, link)
	test.truthy(fs.rmdir(link))
	test.falsy(fs.exists(link))
	test.truthy(fs.exists(target)) -- target must survive
	fs.rmdir(target)
end)

--
-- delete edge cases
--

test.it("delete returns false for non-existent file", function()
	test.falsy(fs.delete(tmp("delete-missing.txt")))
end)

--
-- mkdirAll
--

test.it("mkdirAll creates nested directories", function()
	local d = tmp("mkdirall-nested/a/b/c")
	fs.mkdirAll(d)
	test.truthy(fs.isdir(d))
end)

test.it("mkdirAll is idempotent on an existing directory", function()
	local d = tmp("mkdirall-exist")
	fs.mkdir(d)
	fs.mkdirAll(d) -- should not error
	test.truthy(fs.isdir(d))
end)

test.it("mkdirAll creates a single missing directory", function()
	local d = tmp("mkdirall-single")
	fs.mkdirAll(d)
	test.truthy(fs.isdir(d))
end)

--
-- mkdir edge cases
--

test.it("mkdir is idempotent on an existing directory", function()
	local d = tmp("mkdir-idempotent")
	fs.mkdir(d)
	-- second call should not error and directory still exists
	fs.mkdir(d)
	test.truthy(fs.isdir(d))
end)

--
-- write / read edge cases
--

test.it("write overwrites existing file content", function()
	local p = tmp("overwrite.txt")
	fs.write(p, "first")
	fs.write(p, "second")
	test.equal(fs.read(p), "second")
end)

test.it("write handles empty string content", function()
	local p = tmp("empty-write.txt")
	test.truthy(fs.write(p, ""))
	test.equal(fs.read(p), "")
end)

test.it("write handles binary / multi-line content", function()
	local p = tmp("binary.txt")
	local content = "line1\nline2\nline3"
	fs.write(p, content)
	test.equal(fs.read(p), content)
end)

--
-- copy edge cases
--

test.it("copy returns false for missing source", function()
	test.falsy(fs.copy(tmp("copy-no-src.txt"), tmp("copy-no-dst.txt")))
end)

test.it("copy overwrites an existing destination file", function()
	local src = tmp("copy-over-src.txt")
	local dst = tmp("copy-over-dst.txt")
	fs.write(src, "new")
	fs.write(dst, "old")
	test.truthy(fs.copy(src, dst))
	test.equal(fs.read(dst), "new")
end)

test.it("copy copies large binary content exactly", function()
	local src = tmp("copy-binary-src.bin")
	local dst = tmp("copy-binary-dst.bin")
	-- 256KB spanning null bytes, larger than the internal copy buffer
	local chunks = {}
	for i = 1, 4096 do
		chunks[i] = string.char(i % 256) .. "\0\255\1" .. string.rep("x", 60)
	end
	local content = table.concat(chunks)
	fs.write(src, content)
	test.truthy(fs.copy(src, dst))
	test.equal(fs.read(dst), content)
end)

test.skipIf(jit.os == "Windows")("copy preserves the source file mode", function()
	local src = tmp("copy-mode-src.txt")
	local dst = tmp("copy-mode-dst.txt")
	fs.write(src, "x")
	test.truthy(fs.chmod(src, 0x180)) -- 0600
	test.truthy(fs.copy(src, dst))
	test.equal(assert(fs.stat(dst)).mode, 0x180)
end)

--
-- copyAtomic
--

test.it("copyAtomic copies a file", function()
	local src = tmp("atomic-src.txt")
	local dst = tmp("atomic-dst.txt")
	fs.write(src, "atomic!")
	test.truthy(fs.copyAtomic(src, dst))
	test.equal(fs.read(dst), "atomic!")
end)

test.it("copyAtomic overwrites an existing destination file", function()
	local src = tmp("atomic-over-src.txt")
	local dst = tmp("atomic-over-dst.txt")
	fs.write(src, "new")
	fs.write(dst, "old")
	test.truthy(fs.copyAtomic(src, dst))
	test.equal(fs.read(dst), "new")
end)

test.it("copyAtomic returns false for a missing source", function()
	test.falsy(fs.copyAtomic(tmp("atomic-no-src.txt"), tmp("atomic-no-dst.txt")))
end)

test.it("copyAtomic returns false for a directory source", function()
	local src = tmp("atomic-dir-src")
	fs.mkdir(src)
	test.falsy(fs.copyAtomic(src, tmp("atomic-dir-dst")))
end)

test.it("copyAtomic leaves no temp files behind", function()
	local d = tmp("atomic-clean")
	fs.mkdir(d)
	local src = path.join(d, "src.txt")
	local dst = path.join(d, "dst.txt")
	fs.write(src, "data")
	test.truthy(fs.copyAtomic(src, dst))
	test.falsy(fs.copyAtomic(tmp("atomic-missing-src"), path.join(d, "gone.txt")))
	local names = {}
	local iter = assert(fs.readdir(d))
	while true do
		local entry = iter()
		if not entry then break end
		names[#names + 1] = entry.name
	end
	table.sort(names)
	test.equal(#names, 2)
	test.equal(names[1], "dst.txt")
	test.equal(names[2], "src.txt")
end)

--
-- move edge cases
--

test.it("move overwrites an existing destination file", function()
	local src = tmp("move-over-src.txt")
	local dst = tmp("move-over-dst.txt")
	fs.write(src, "winner")
	fs.write(dst, "loser")
	test.truthy(fs.move(src, dst))
	test.falsy(fs.exists(src))
	test.equal(fs.read(dst), "winner")
end)

--
-- stat / lstat edge cases
--

test.it("lstat on a symlink returns type=symlink", function()
	local target = tmp("lstat-target.txt")
	local link   = tmp("lstat-link")
	fs.write(target, "t")
	fs.mklink(target, link)
	local s = fs.lstat(link)
	test.truthy(s)
	test.equal(s.type, "symlink")
end)

test.it("stat on a symlink follows it and returns type=file", function()
	local target = tmp("stat-link-target.txt")
	local link   = tmp("stat-link-itself")
	fs.write(target, "t")
	fs.mklink(target, link)
	local s = fs.stat(link)
	test.truthy(s)
	test.equal(s.type, "file")
end)

--
-- readdir entry types
--

test.it("readdir reports correct entry types", function()
	local d      = tmp("readdir-types")
	local sub    = path.join(d, "subdir")
	local file   = path.join(d, "file.txt")
	local target = path.join(d, "link-target.txt")
	local link   = path.join(d, "link")
	fs.mkdir(d)
	fs.mkdir(sub)
	fs.write(file, "x")
	fs.write(target, "t")
	fs.mklink(target, link)

	local types = {}
	local iter = assert(fs.readdir(d))
	while true do
		local entry = iter()
		if not entry then break end
		types[entry.name] = entry.type
	end

	test.equal(types["subdir"], "dir")
	test.equal(types["file.txt"], "file")
	-- symlink type may be "symlink" or resolved depending on OS; just check it exists
	test.truthy(types["link"])
end)

--
-- scan edge cases
--

test.it("scan yields nothing when no files match", function()
	local d = tmp("scan-nomatch")
	fs.mkdir(d)
	fs.write(path.join(d, "a.txt"), "")
	test.equal(#scan(d, "**.lua"), 0)
end)

test.it("scan yields nothing and ends for an empty directory", function()
	local d = tmp("scan-empty")
	fs.mkdir(d)
	local nextPath = fs.scan(d, "**")
	test.equal(nextPath(), nil)
end)

test.it("scan does not walk past where a caller stopped", function()
	local d = tmp("scan-lazy")
	fs.mkdir(d)
	fs.write(path.join(d, "a.lua"), "")
	fs.write(path.join(d, "b.lua"), "")
	local seen = 0
	for _ in fs.scan(d, "**.lua", { ignore = function() seen = seen + 1 return false end }) do
		break
	end
	test.equal(seen, 1, "only the first entry may be read before a caller stops")
end)

test.it("scan matches a glob that names a directory", function()
	local d = tmp("scan-dirglob")
	fs.mkdir(d)
	fs.mkdir(path.join(d, "sub"))
	fs.write(path.join(d, "sub", "lde.json"), "")
	fs.write(path.join(d, "lde.json"), "")
	test.equal(#scan(d, "**/lde.json"), 2)
end)

test.it("scan does not descend into a name the ignore predicate refuses", function()
	local d = tmp("scan-ignore")
	fs.mkdir(d)
	fs.mkdir(path.join(d, "target"))
	fs.write(path.join(d, "a.lua"), "")
	fs.write(path.join(d, "target", "b.lua"), "")
	local results = scan(d, "**.lua", { ignore = function(name) return name == "target" end })
	test.equal(#results, 1)
	test.equal(results[1], "a.lua")
end)

test.it("scan with absolute option returns absolute paths", function()
	local d = tmp("scan-absolute")
	fs.mkdir(d)
	fs.write(path.join(d, "x.lua"), "")
	local results = scan(d, "**.lua", { absolute = true })
	test.equal(#results, 1)
	-- absolute path must start with the base dir
	test.truthy(results[1]:sub(1, #d) == d)
end)

test.it("scan finds files in nested directories with ** glob", function()
	local d = tmp("scan-nested")
	fs.mkdir(d)
	fs.mkdir(path.join(d, "a"))
	fs.mkdir(path.join(d, "a", "b"))
	fs.write(path.join(d, "root.lua"), "")
	fs.write(path.join(d, "a", "mid.lua"), "")
	fs.write(path.join(d, "a", "b", "deep.lua"), "")
	local results = scan(d, "**.lua")
	test.equal(#results, 3)
end)

test.it("scan follows a symlinked directory when asked", function()
	local d = tmp("scan-link")
	fs.mkdir(d)
	fs.mkdir(path.join(d, "real"))
	fs.write(path.join(d, "real", "a.lua"), "")
	fs.mklink(path.join(d, "real"), path.join(d, "link"))
	test.equal(#scan(d, "**.lua"), 1, "a link is not walked into by default")
	test.equal(#scan(d, "**.lua", { followSymlinks = true }), 2)
end)

test.it("scan errors on a non-directory path", function()
	local p = tmp("scan-notdir.txt")
	fs.write(p, "x")
	local ok = pcall(fs.scan, p, "**")
	test.falsy(ok)
end)

--
-- globToPattern
--

test.it("globToPattern matches exact filename", function()
	local pat = fs.globToPattern("foo.lua")
	test.truthy(string.find("foo.lua", pat))
	test.falsy(string.find("bar.lua", pat))
end)

test.it("globToPattern * does not cross path separators", function()
	local pat = fs.globToPattern("*.lua")
	test.truthy(string.find("hello.lua", pat))
	test.falsy(string.find("a/hello.lua", pat))
end)

test.it("globToPattern ** crosses path separators", function()
	local pat = fs.globToPattern("**.lua")
	test.truthy(string.find("hello.lua", pat))
	test.truthy(string.find("a/b/hello.lua", pat))
end)

test.it("globToPattern ? matches single non-separator character", function()
	local pat = fs.globToPattern("fo?.lua")
	test.truthy(string.find("foo.lua", pat))
	test.falsy(string.find("fo.lua", pat))
end)

test.it("scan takes / on every platform, and \\ on Windows only", function()
	local d = tmp("scan-slash")
	fs.mkdirAll(path.join(d, "one", "two"))
	fs.write(path.join(d, "one", "two", "a.lua"), "")
	local function count(glob)
		local n = 0
		for file in fs.scan(d, glob) do
			test.equal(file, path.join("one", "two", "a.lua"))
			n = n + 1
		end
		return n
	end
	test.equal(count("**/two/*.lua"), 1)
	test.equal(count("**\\two\\*.lua"), path.separator == "\\" and 1 or 0)
end)

-- locks

test.it("a lock is had once, and leaves no file behind", function()
	local target = path.join(tmpBase, "locked")
	local lock = assert(fs.lock(target))
	local other, err = fs.lock(target, { timeout = 0 })
	test.falsy(other)
	test.truthy(err:find("locked by somebody else", 1, true))
	assert(fs.lock(target .. "2", { timeout = 0 })):unlock()
	lock:unlock()
	lock:unlock()
	test.falsy(fs.exists(target .. ".lock"))

	fs.mkdir(target)
	local again = assert(fs.lock(target .. path.separator, { timeout = 0 }))
	fs.rmdir(target)
	test.falsy(fs.lock(target, { timeout = 0 }), "also if the directory is gone")
	again:unlock()
	test.falsy(fs.lock(path.join(tmpBase, "no", "such", "place")))
end)

--- Runs Lua code in another process.
---@param code string
---@return file*
local function start(code)
	local file = path.join(tmpBase, "lock-" .. tostring({}):sub(8) .. ".lua")
	fs.write(file, ("package.path = %q package.cpath = %q "):format(package.path, package.cpath) .. code)
	local command = '"' .. env.execPath() .. '" --lua "' .. file .. '"'
	return assert(io.popen(path.separator == "\\" and '"' .. command .. '"' or command))
end

test.it("many processes take turns", function()
	local counter = path.join(tmpBase, "counter")
	fs.write(counter, "0")
	local code = ([[
		local fs = require("fs")
		for _ = 1, 40 do
			local lock = assert(fs.lock(%q))
			local value = tonumber(fs.read(%q))
			fs.write(%q, tostring(value + 1))
			lock:unlock()
		end
	]]):format(counter, counter, counter)
	local children = {}
	for i = 1, 6 do children[i] = start(code) end
	for _, child in ipairs(children) do test.equal(child:read("*a"), "") child:close() end
	test.equal(fs.read(counter), "240")
	test.falsy(fs.exists(counter .. ".lock"))
end)

test.it("the lock of a process which is gone is free", function()
	local target = path.join(tmpBase, "abandoned")
	local child = start(([[
		local lock = assert(require("fs").lock(%q))
		io.write("has it") io.stdout:flush()
		require("ffi").cdef("void _exit(int code);")
		require("ffi").C._exit(1)
	]]):format(target))
	test.equal(child:read("*a"), "has it")
	child:close()
	local lock = assert(fs.lock(target, { timeout = 5 }))
	lock:unlock()
	test.falsy(fs.exists(target .. ".lock"))
end)

test.it("realpath leads through links, and knows nothing about what is not there", function()
	local dir = path.join(env.tmpdir(), "realpath")
	fs.rmdir(dir)
	fs.mkdirAll(path.join(dir, "real"))
	fs.write(path.join(dir, "real", "file"), "x")
	test.truthy(fs.mklink(path.join(dir, "real"), path.join(dir, "link")))
	local real = fs.realpath(path.join(dir, "real", "file"))
	test.truthy(real)
	test.equal(fs.realpath(path.join(dir, "link", "file")), real)
	test.equal(fs.realpath(path.join(dir, "link", "..", "real", "file")), real)
	test.equal(fs.realpath(path.join(dir, "none")), nil)
	fs.rmdir(dir)
end)

test.skipIf(jit.os == "Windows")("changeTime shows a change which size and modifyTime hide", function()
	local file, new = tmp("change-time"), tmp("change-time-new")
	fs.write(file, "1")
	local before = assert(fs.stat(file))
	-- The clock of a file system may stand still for some milliseconds.
	local startedAt = os.clock()
	while os.clock() - startedAt < 0.05 do end
	fs.copy(file, new) -- Keeps the time of the last change.
	fs.move(new, file)
	local after = assert(fs.stat(file))
	test.equal(tonumber(after.modifyTime), tonumber(before.modifyTime))
	test.truthy(after.changeTime > before.changeTime)
end)
