---@meta

---@class HyperionOS.types.TaskInfo
---@field name string Task name or executable path
---@field status string Current task state (R=running, S=sleeping, D=waiting for I/O, T=stopped, ST=stopped while sleeping, Z=exited)
---@field pid number Unique process/task identifier
---@field tgid number Thread group identifier
---@field username string|nil Username associated with the task's real UID
---@field uid number Real user ID
---@field euid number Effective user ID used for permission checks
---@field exit number|nil Exit code, if the task has exited
---@field sleep number Sleep deadline in milliseconds
---@field ivs number Internal virtual scheduling value
---@field vs number Virtual scheduling value
---@field children number[] PIDs of child tasks
---@field siblings number[] PIDs of tasks sharing the same parent
---@field parent number PID of the parent task
---@field cwd string Current working directory

---Create a new task running a Lua function.
---@param func fun(...: any): any Function executed by the new task
---@param name? string Task name; defaults to an automatically generated name
---@param envars? table<string, any> Environment variables inherited by the task
---@param args? any[] Arguments passed to the function
---@param tgid? number Thread group ID; defaults to the current task's group
---@param clearFds? boolean If true, do not inherit the current task's file descriptors
---@return number pid PID of the newly created task
function syscall.spawn(func, name, envars, args, tgid, clearFds) end

---Create a new task by loading and executing a Lua executable file.
---@param path string Path to the executable
---@param name? string Task name; defaults to the executable path
---@param envars? table<string, any> Environment variables for the new task
---@param args? any[] Arguments passed to the executable
---@param tgid? number Thread group ID; defaults to the current task's group
---@param keepFds? boolean If true, inherit the current task's file descriptors
---@return number pid PID of the newly created task
function syscall.execspawn(path, name, envars, args, tgid, keepFds) end

---Replace the current task's program with another executable.
---@param path string Path to the executable
---@param args? any[] Arguments passed to the executable
---@param envars? table<string, any> Environment variables for the executable
---@param clearFds? boolean If true, close file descriptors greater than 2 before execution
function syscall.exec(path, args, envars, clearFds) end

---Suspend the current task for the specified number of seconds.
---@param seconds number Duration to sleep
function syscall.sleep(seconds) end

---Retrieve information about a task by its PID.
---@param pid number PID of the task to inspect
---@return HyperionOS.types.TaskInfo|nil task Task information, or nil if the task does not exist
function syscall.getTask(pid) end

---Collect the exit status of a child task that has finished.
---@param pid number PID of the child task
---@return boolean success Whether collection succeeded
---@return number|string|nil exitCodeOrError Exit code on success, or an error message on failure
function syscall.collect(pid) end

---Terminate a task.
---@param pid number PID of the task to terminate
---@param force? boolean Allow termination of a task waiting for I/O
---@return boolean success Whether the task was terminated
---@return string|nil error Error message if termination failed
function syscall.kill(pid, force) end

---Stop a running or sleeping task.
---@param pid number PID of the task to stop
---@return boolean success Whether the task was stopped
---@return string|nil error Error message if stopping failed
function syscall.stop(pid) end

---Resume a previously stopped task.
---@param pid number PID of the task to resume
---@return boolean success Whether the task was resumed
---@return string|nil error Error message if resuming failed
function syscall.continue(pid) end

---Get the PID of the currently running task.
---@return number pid Current task PID
function syscall.getpid() end

---Get the PID of the current task's parent.
---@return number pid Parent task PID
function syscall.getppid() end

---Get the PIDs of all currently tracked tasks.
---@return number[] pids List of task PIDs
function syscall.getTasks() end

---Retrieve an environment variable from the current task.
---@param key string Environment variable name
---@return any value Environment variable value, or nil if unset
function syscall.getEnviron(key) end

---Set an environment variable for the current task.
---@param key string Environment variable name
---@param value any Value to assign
function syscall.setEnviron(key, value) end

---Exit the current task.
---@param code? number Optional numeric exit code
function syscall.exit(code) end

---Set the real and effective user IDs of the current task.
---@param uid number User ID to assign; requires effective root privileges unless setting the real UID to its existing value
function syscall.setuid(uid) end

---Get the real user ID of the current task.
---@return number uid Current task's real UID
function syscall.getuid() end

---Get the effective user ID of the current task.
---@return number euid Current task's effective UID
function syscall.geteuid() end