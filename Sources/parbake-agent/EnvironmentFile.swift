// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

/// The file that carries a process's environment from the root agent to the agent re-executed as the
/// target account, so the entries never appear in an argument vector.
enum EnvironmentFile {
    /// The system directory the environment directory lives under; it is trusted as given.
    static let base = "/var/run"

    /// The components below `base` that hold the files; every one is verified, and created when missing.
    static let components = ["parbake-agent", "env"]

    /// The largest environment file the agent writes or reads, in bytes.
    static let sizeLimit = 1 << 20

    /// The first argument of the agent's re-exec mode that reads such a file.
    static let flag = "--exec-environment"

    /// Writes `environment`, each entry ended by a NUL byte, to a new file in the directory
    /// `components` below `base`, owned by `owner` and `group`, mode 0400, and returns its path.
    /// Every component must be a directory owned by the effective uid and not a symbolic link, else
    /// this throws `AgentError.failedPrecondition` before creating anything below it; a missing component
    /// is created with mode 0755 and the last one is set to mode 1733. `base` itself is trusted as given.
    /// Throws `AgentError.invalidArgument` for an entry with a NUL byte or an empty key, or when the
    /// encoded environment exceeds `sizeLimit`, before anything is created.
    static func write(
        _ environment: [String], owner: uid_t, group: gid_t, base: String = base, components: [String] = components
    ) throws(AgentError) -> String {
        for entry in environment {
            if entry.utf8.contains(0) {
                throw AgentError.invalidArgument("environment entry contains a NUL byte")
            }
            if entry.utf8.first == nil || entry.utf8.first == UInt8(ascii: "=") {
                throw AgentError.invalidArgument("environment entry has an empty key")
            }
        }
        var bytes: [UInt8] = []
        for entry in environment {
            bytes.append(contentsOf: entry.utf8)
            bytes.append(0)
        }
        guard bytes.count <= sizeLimit else {
            throw AgentError.invalidArgument("the environment is \(bytes.count) bytes; the limit is \(sizeLimit)")
        }

        // Descriptors, not paths: a path can be swapped for a symbolic link between a check and its use.
        let directoryDescriptor = try openVerified(base: base, components: components, create: true)
        defer { close(directoryDescriptor) }
        let directory = ([base] + components).joined(separator: "/")
        // fchmod, not the creation mode, so the umask cannot weaken the sticky directory.
        guard fchmod(directoryDescriptor, 0o1733) == 0 else {
            throw AgentError.posix("fchmod \(directory)", errno)
        }

        let name = UUID().uuidString
        let path = directory + "/" + name
        let descriptor = openat(directoryDescriptor, name, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw AgentError.posix("open \(path)", errno)
        }
        do throws(AgentError) {
            try writeAll(bytes, to: descriptor)
            guard fchown(descriptor, owner, group) == 0 else {
                throw AgentError.posix("fchown \(path)", errno)
            }
            guard fchmod(descriptor, 0o400) == 0 else {
                throw AgentError.posix("fchmod \(path)", errno)
            }
        } catch {
            close(descriptor)
            unlinkat(directoryDescriptor, name, 0)
            throw error
        }
        guard close(descriptor) == 0 else {
            let error = errno
            unlinkat(directoryDescriptor, name, 0)
            throw AgentError.posix("close \(path)", error)
        }
        return path
    }

    /// Returns the entries of the file at `path`, in order. Refuses a symbolic link, a file that is not a
    /// regular file owned by the effective uid, a file larger than `sizeLimit`, and content that does not
    /// end with a NUL byte.
    static func read(_ path: String) throws(AgentError) -> [String] {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw AgentError.posix("open \(path)", errno)
        }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            throw AgentError.posix("fstat \(path)", errno)
        }
        guard status.st_mode & S_IFMT == S_IFREG else {
            throw AgentError.invalidArgument("\(path) is not a regular file")
        }
        guard status.st_uid == geteuid() else {
            throw AgentError.invalidArgument("\(path) is not owned by the effective user")
        }
        guard status.st_size <= sizeLimit else {
            throw AgentError.invalidArgument("\(path) is larger than the limit of \(sizeLimit) bytes")
        }
        let content = try readAll(descriptor, path: path)
        if content.isEmpty {
            return []
        }
        guard content.last == 0 else {
            throw AgentError.invalidArgument("\(path) does not end with a NUL byte")
        }
        var entries: [String] = []
        for slice in content.dropLast().split(separator: 0, omittingEmptySubsequences: false) {
            guard let entry = String(validating: slice, as: UTF8.self) else {
                throw AgentError.invalidArgument("\(path) holds an entry that is not valid UTF-8")
            }
            entries.append(entry)
        }
        return entries
    }

    /// Removes every regular file directly inside the directory `components` below `base`; symbolic
    /// links and subdirectories stay. A missing directory is ignored, and one that is a symbolic link,
    /// not a directory or owned by another uid is left alone and logged.
    static func sweep(base: String = base, components: [String] = components) {
        let descriptor: Int32
        do {
            descriptor = try openVerified(base: base, components: components, create: false)
        } catch {
            if case AgentError.failedPrecondition(let message) = error {
                log("not sweeping the environment directory: \(message)")
            }
            return
        }
        guard let stream = fdopendir(descriptor) else {
            close(descriptor)
            return
        }
        defer { closedir(stream) }
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            var status = stat()
            if name != ".", name != "..", fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0, status.st_mode & S_IFMT == S_IFREG {
                unlinkat(descriptor, name, 0)
            }
        }
    }

    /// Runs the `--exec-environment` mode when `arguments` ask for it: reads the file, removes it and
    /// replaces the agent with the program, whose environment is exactly the file's entries.
    static func runIfRequested(_ arguments: [String]) {
        guard arguments.count > 1, arguments[1] == flag else {
            return
        }
        guard arguments.count > 2 else {
            fail("missing environment file", reason: "usage: --exec-environment FILE -- EXECUTABLE [ARGS]")
        }
        guard arguments.count > 3, arguments[3] == "--" else {
            fail("missing --", reason: "usage: --exec-environment FILE -- EXECUTABLE [ARGS]")
        }
        guard arguments.count > 4 else {
            fail("missing executable", reason: "usage: --exec-environment FILE -- EXECUTABLE [ARGS]")
        }
        let file = arguments[2]
        let entries: [String]
        do {
            entries = try read(file)
        } catch {
            fail("read \(file)", reason: describe(error))
        }
        // The file goes before the exec so the secrets never outlive the launch; a file that stays means no exec.
        guard unlink(file) == 0 else {
            fail("unlink \(file)")
        }
        let command = Array(arguments.dropFirst(4))
        var argv = command.map { strdup($0) }
        argv.append(nil)
        var environment = entries.map { strdup($0) }
        environment.append(nil)
        execve(command[0], &argv, &environment)
        fail("execve \(command[0])")
    }

    /// Returns a descriptor for the last of `components` below `base`. Each component is opened without
    /// following a symbolic link and must be a directory owned by the effective uid. A missing component
    /// is created with mode 0755 when `create` is set and otherwise ends in `AgentError.notFound`.
    private static func openVerified(base: String, components: [String], create: Bool) throws(AgentError) -> Int32 {
        var current = open(base, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard current >= 0 else {
            throw AgentError.posix("open \(base)", errno)
        }
        var path = base
        for component in components {
            path += "/" + component
            do throws(AgentError) {
                let next = try openComponent(component, in: current, path: path, create: create)
                close(current)
                current = next
            } catch {
                close(current)
                throw error
            }
        }
        return current
    }

    private static func openComponent(_ name: String, in parent: Int32, path: String, create: Bool) throws(AgentError) -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var descriptor = openat(parent, name, flags)
        var created = false
        if descriptor < 0, errno == ENOENT {
            guard create else {
                throw AgentError.notFound("\(path) does not exist")
            }
            if mkdirat(parent, name, 0o755) == 0 {
                created = true
            } else if errno != EEXIST {
                throw AgentError.posix("mkdir \(path)", errno)
            }
            descriptor = openat(parent, name, flags)
        }
        guard descriptor >= 0 else {
            if errno == ELOOP || errno == ENOTDIR {
                throw AgentError.failedPrecondition("\(path) is not a directory")
            }
            throw AgentError.posix("open \(path)", errno)
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            let error = errno
            close(descriptor)
            throw AgentError.posix("fstat \(path)", error)
        }
        guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == geteuid() else {
            close(descriptor)
            throw AgentError.failedPrecondition("\(path) is not a directory owned by the effective user")
        }
        if created, fchmod(descriptor, 0o755) != 0 {
            let error = errno
            close(descriptor)
            throw AgentError.posix("fchmod \(path)", error)
        }
        return descriptor
    }

    private static func writeAll(_ bytes: [UInt8], to descriptor: Int32) throws(AgentError) {
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                throw AgentError.posix("write", errno)
            }
            offset += count
        }
    }

    private static func readAll(_ descriptor: Int32, path: String) throws(AgentError) -> [UInt8] {
        var content: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                throw AgentError.posix("read \(path)", errno)
            }
            if count == 0 {
                return content
            }
            content.append(contentsOf: buffer[0..<count])
            guard content.count <= sizeLimit else {
                throw AgentError.invalidArgument("\(path) is larger than the limit of \(sizeLimit) bytes")
            }
        }
    }

    private static func describe(_ error: AgentError) -> String {
        switch error {
        case .posix(let call, let code): "\(call): \(String(cString: strerror(code)))"
        case .invalidArgument(let message): message
        default: "\(error)"
        }
    }

    private static func fail(_ what: String, reason: String? = nil) -> Never {
        let detail = reason ?? String(cString: strerror(errno))
        FileHandle.standardError.write(Data("parbake-agent: \(what): \(detail)\n".utf8))
        Darwin.exit(127)
    }
}
