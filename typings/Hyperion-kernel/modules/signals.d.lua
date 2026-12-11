---@meta

---@class HyperionOS.types.SignalHandle
---@field error string Error message if the handler fails
---@field active boolean Whether the signal handler is active

---@class HyperionOS.userspace.syscall
local syscall

---Sends a signal to a process.
---@param pid number|string Process ID
---@param sig number Signal number (0–256)
function syscall.sigsend(pid, sig) end

---Registers a signal handler for the current process.
---@param handler fun(sig: number) Signal callback
---@return HyperionOS.types.SignalHandle handle Signal handler state
function syscall.sigcatch(handler) end

---Removes the current process's signal handler and pending signals.
function syscall.sigignore() end

---@class HyperionOS.kernel.signal
local signal={}

---Sends a signal to a process.
---@param pid number|string Process ID
---@param sig number Signal number (0–256)
function signal.sigsend(pid, sig) end

---Registers a signal handler for the current process.
---@param handler fun(sig: number) Signal callback
---@return HyperionOS.types.SignalHandle handle Signal handler state
function signal.sigcatch(handler) end

---Removes the current process's signal handler and pending signals.
function signal.sigignore() end