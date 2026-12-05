import Foundation

public enum SpotlightIndexState: String, Sendable { case available, disabled, unavailable }
public struct SpotlightAvailability: Sendable {
    public let state: SpotlightIndexState
    public let message: String

    public var attentionMessage: String? {
        state == .available ? nil : message
    }
    public static func parse(_ output: String, exitCode: Int32) -> SpotlightAvailability {
        let text = output.lowercased()
        if text.contains("spotlight server is disabled") || text.contains("indexing disabled") {
            return SpotlightAvailability(state: .disabled, message: "系统 Spotlight 索引已关闭。请在本机设置选择“已选文件夹”模式并添加具体文件夹；不会自动开启系统索引。")
        }
        if exitCode == 0 && text.contains("indexing enabled") {
            return SpotlightAvailability(state: .available, message: "Spotlight 索引已启用；查询结果仍取决于系统已收录的目录")
        }
        return SpotlightAvailability(state: .unavailable, message: "无法确认此卷的 Spotlight 索引状态，请选择“已选文件夹”模式或检查系统索引设置")
    }
    /// 取消时立即终止 mdutil 子进程，不让逐字输入时的旧查询占满 2 秒。
    /// `cancelled` 与 `process.run()` 在同一把锁下完成，消除跨线程竞态：
    /// 取消若发生在启动前，启动方会看到 cancelled 而不启动进程；
    /// 取消若发生在启动后，则必定能 terminate 到已运行的进程。
    private final class InspectionBox: @unchecked Sendable {
        private let lock = NSLock()
        let process = Process()
        private var cancelled = false

        func start() throws -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !cancelled else { return false }
            try process.run()
            return true
        }

        func isCancelled() -> Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        func cancelAndTerminate() {
            lock.lock(); defer { lock.unlock() }
            cancelled = true
            if process.isRunning { process.terminate() }
        }
    }

    public static func inspect(volumePath: String = "/") async -> SpotlightAvailability {
        let box = InspectionBox()
        let process = box.process
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdutil")
        process.arguments = ["-s", volumePath]
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<SpotlightAvailability, Never>) in
                Task.detached {
                    do {
                        guard try box.start() else {
                            continuation.resume(returning: SpotlightAvailability(
                                state: .unavailable, message: "Spotlight 状态检测已取消"))
                            return
                        }
                        let deadline = ProcessInfo.processInfo.systemUptime + 2
                        while process.isRunning && !box.isCancelled() &&
                              ProcessInfo.processInfo.systemUptime < deadline {
                            try await Task.sleep(nanoseconds: 20_000_000)
                        }
                        let wasCancelled = box.isCancelled()
                        if wasCancelled || process.isRunning {
                            process.terminate()
                            continuation.resume(returning: SpotlightAvailability(
                                state: .unavailable,
                                message: wasCancelled ? "Spotlight 状态检测已取消"
                                                      : "Spotlight 状态检测超时，请选择“已选文件夹”模式"))
                            return
                        }
                        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(),
                                            encoding: .utf8) ?? ""
                        continuation.resume(returning: parse(output, exitCode: process.terminationStatus))
                    } catch {
                        if process.isRunning { process.terminate() }
                        continuation.resume(returning: SpotlightAvailability(
                            state: .unavailable,
                            message: "无法读取系统索引状态：" + error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            box.cancelAndTerminate()
        }
    }
}
