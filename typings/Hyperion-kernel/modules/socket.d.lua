---@meta

---Creates a new socket file descriptor.
---Defaults to an INET stream socket.
---
---Supported domains:
---  "inet" - Protocol-based sockets, including HTTP/HTTPS
---  "unix" - Local Unix-domain sockets
---
---Supported types:
---  "stream" - Stream socket
---  "dgram"  - Datagram socket (not currently implemented)
---@param domain? "inet"|"unix" Socket address family
---@param socktype? "stream"|"dgram" Socket type
---@param protocol? number Protocol identifier, defaults to 0
---@return number|nil fd Socket file descriptor
---@return string|nil error Error code on failure
function syscall.socket(domain, socktype, protocol) end

---Connects a socket to a remote address.
---
---INET sockets use registered protocol handlers, such as HTTP/HTTPS.
---Unix sockets connect to a local socket path.
---
---Examples:
---  syscall.connect(fd, "http://example.com")
---  syscall.connect(fd, "unix:///tmp/example.sock")
---@param fd number Socket file descriptor
---@param address string Remote address
---@return boolean|nil success Whether the connection succeeded
---@return string|nil error Error code on failure
function syscall.connect(fd, address) end

---Sends data through a connected socket.
---
---For stream sockets, the return value is the number of bytes written.
---@param fd number Socket file descriptor
---@param data string Data to send
---@return number|nil sent Number of bytes sent
---@return string|nil error Error code on failure
function syscall.send(fd, data) end

---Receives data from a connected socket.
---
---Returns up to `amount` bytes.
---An empty string indicates EOF.
---Unix sockets raise EAGAIN when no data is available
---but the connection remains open.
---@param fd number Socket file descriptor
---@param amount? number Maximum bytes to receive
---@return string|nil data Received data, or an empty string on EOF
---@return string|nil error Error code on failure, if returned
function syscall.recv(fd, amount) end

---Shuts down a socket connection in one or both directions.
---
---Shutdown modes:
---  0 or "r"    - Disable receiving
---  1 or "w"    - Disable sending
---  2 or "rw"   - Disable both directions
---  "both"     - Disable both directions
---
---This does not necessarily release the file descriptor.
---Use syscall.close(fd) to close the descriptor.
---@param fd number Socket file descriptor
---@param how? 0|1|2|"r"|"w"|"rw"|"both" Shutdown direction
---@return boolean|nil success
---@return string|nil error Error code on failure
function syscall.sockshutdown(fd, how) end

---Returns the local address associated with a socket.
---@param fd number Socket file descriptor
---@return string|nil address Local address
---@return string|nil error Error code on failure
function syscall.getsockname(fd) end

---Returns the remote address associated with a connected socket.
---@param fd number Socket file descriptor
---@return string|nil address Remote address
---@return string|nil error Error code on failure
function syscall.getpeername(fd) end

---Returns all registered socket protocol prefixes.
---
---Examples may include:
---  "http://"
---  "https://"
---@return string[] endpoints Registered protocol prefixes
function syscall.socketendpoints() end