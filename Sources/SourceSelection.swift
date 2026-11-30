import Foundation
import Darwin

func selectSourcesInHelpers(_ ids: [String], executable: URL? = nil,
                            until deadline: TimeInterval = ProcessInfo.processInfo.systemUptime + 0.75, canContinue: () -> Bool) -> Bool {
    let path = (executable ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/SwitchSource")).path
    var waiting: [(pid: pid_t, gate: Int32)] = []
    func stop(_ pid: pid_t) { var status: Int32 = 0; kill(pid, SIGKILL); while waitpid(pid, &status, 0) == -1 && errno == EINTR {} }
    // However this ends, no helper is left to select later.
    defer { for helper in waiting { stop(helper.pid); close(helper.gate) } }
    for id in ids {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return false }
        // Above the standard descriptors: an app started without a stdin would get 0, and a descriptor placed onto
        // itself stays closed in the helper.
        let reader = fcntl(ends[0], F_DUPFD_CLOEXEC, 3)
        close(ends[0])
        guard reader >= 0 else { close(ends[1]); return false }
        _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
        // A helper that died early must not take the app with it.
        _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, reader, STDIN_FILENO)
        let values = [path, id]
        var arguments: [UnsafeMutablePointer<CChar>?] = values.map { value in value.withCString { strdup($0) } } + [nil]
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, path, &actions, nil, &arguments, environ) == 0
        posix_spawn_file_actions_destroy(&actions)
        for argument in arguments { free(argument) }
        close(reader)
        guard spawned else { close(ends[1]); return false }
        waiting.append((pid, ends[1]))
    }
    while let helper = waiting.first {
        guard canContinue() else { return false }
        waiting.removeFirst()
        var go: UInt8 = 1
        _ = write(helper.gate, &go, 1)
        close(helper.gate)
        var status: Int32 = 0
        while true {
            let result = waitpid(helper.pid, &status, WNOHANG)
            if result == helper.pid { break }
            if result == -1 && errno != EINTR { return false }
            guard ProcessInfo.processInfo.systemUptime < deadline, canContinue() else { stop(helper.pid); return false }
            usleep(1_000)
        }
        guard status == 0 else { return false }
    }
    return canContinue()
}

