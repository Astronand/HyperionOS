---@meta

---Binds a Unix-domain socket to a local filesystem path.
---
---The socket must have been created with:
---  syscall.socket("unix", "stream")
---
---Example:
---  syscall.bind(fd, "unix:///tmp/example.sock")
---
---The parent directory must exist and the socket path
---must not already be in use.
---@param fd number Unix socket file descriptor
---@param address string Local socket path or unix:// address
---@return boolean|nil success
---@return string|nil error Error code on failure
function syscall.bind(fd, address) end

---Marks a bound Unix-domain socket as listening.
---
---Connections are queued until accepted.
---The backlog controls the maximum number of pending connections.
---@param fd number Bound Unix socket file descriptor
---@param backlog? number Maximum pending connections, clamped to 1–128
---@return boolean|nil success
---@return string|nil error Error code on failure
function syscall.listen(fd, backlog) end

---Accepts a pending connection from a listening Unix socket.
---
---Returns a new socket file descriptor for the connection.
---The listening socket remains open.
---
---This operation is currently nonblocking.
---If no connections are pending, returns nil, "EAGAIN".
---@param fd number Listening Unix socket file descriptor
---@return number|nil client Accepted socket file descriptor
---@return string|nil address Peer address on success, or error code on failure
function syscall.accept(fd) end

---Creates two connected, unnamed Unix-domain stream sockets.
---
---Data written to one socket can be read from the other.
---
---Example:
---  local a, b = syscall.socketpair()
---  syscall.send(a, "hello")
---  print(syscall.recv(b, 5))
---@return number|nil fd1 First socket file descriptor
---@return number|nil fd2 Second socket file descriptor on success
---@return string|nil error Error code on failure
function syscall.socketpair() end