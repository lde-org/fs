local ffi = require("ffi")

-- The C library is Emscripten's. Its files are in memory, and gone when the page is loaded again, except
-- for those in /data.

-- fs.raw.posix declares this one with a time of 32 bits, unless it is already there.
ffi.cdef([[
	struct timespec {
		long long tv_sec;
		long      tv_nsec;
	};
	struct stat {
		unsigned int       st_dev;
		unsigned int       st_mode;
		unsigned int       st_nlink;
		unsigned int       st_uid;
		unsigned int       st_gid;
		unsigned int       st_rdev;
		long long          st_size;
		int                st_blksize;
		int                st_blocks;
		struct timespec    st_atim;
		struct timespec    st_mtim;
		struct timespec    st_ctim;
		unsigned long long st_ino;
	};
	struct dirent {
		unsigned long long d_ino;
		long long          d_off;
		unsigned short     d_reclen;
		unsigned char      d_type;
		char               d_name[256];
	};
]])

---@class fs.raw.web: fs.raw.posix
local fs = require("fs.raw.posix")(function(s, modeToStatType)
	return {
		size = tonumber(s.st_size),
		modifyTime = tonumber(s.st_mtim.tv_sec),
		accessTime = tonumber(s.st_atim.tv_sec),
		changeTime = assert(tonumber(s.st_ctim.tv_sec)) + assert(tonumber(s.st_ctim.tv_nsec)) / 1e9,
		type = modeToStatType[bit.band(s.st_mode, 0xF000)],
		mode = bit.band(s.st_mode, 0x1FF),
	}
end)

--- There is no other process.
function fs.takeLock() return 0 end
---@param p string
function fs.realpath(p) return p end
function fs.dropLock() end

--- There is nobody else who could change a file.
function fs.watch()
	return nil
end

return fs
