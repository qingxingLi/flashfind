import Foundation

@MainActor public protocol MyNASBridgeTransport: AnyObject {
    func request(_ command:String,sourceID:String,queryID:String,fields:[String:Any],event:(([String:Any])->Void)?) async throws -> [String:Any]

    var processGeneration: Int { get }

    var observeProtocol: (([String: Any]) -> Void)? { get set }

    func shutdown()
}
public extension MyNASBridgeTransport {

    var processGeneration: Int { 0 }

    var observeProtocol: (([String: Any]) -> Void)? {
        get { nil }
        set { }
    }
    func shutdown() {}

    func command(_ command:String,sourceID:String,queryID:String="none",fields:[String:Any]=[:],event:(([String:Any])->Void)?=nil) async throws -> [String:Any] {
        try await request(command,sourceID:sourceID,queryID:queryID,fields:fields,event:event)
    }
}
@MainActor public final class MyNASProcessBridge: MyNASBridgeTransport {
    public var observeProtocol: (([String:Any])->Void)?
    private let executable: URL
    private let stateDirectory: URL
    private var process: Process?
    private var input: FileHandle?
    private var pending: [String: CheckedContinuation<[String:Any],Error>] = [:]
    private var commands: [String:String] = [:]
    private var events: [String: ([String:Any])->Void] = [:]

    private var earlyPayloads: [String: [String:Any]] = [:]

    private var resolvedExecutable: URL?

    public private(set) var processGeneration: Int = 0

    public convenience init(executable: URL, stateDirectory: URL) {
        self.init(executable: executable, stateDirectory: stateDirectory, watchdogSeconds: 180)
    }

    public init(executable: URL, stateDirectory: URL, watchdogSeconds: Double) {
        self.executable = executable
        self.stateDirectory = stateDirectory
        self.watchdogSeconds = watchdogSeconds
    }
    private let watchdogSeconds: Double

    private func locateExecutable() -> URL? {
        if FileManager.default.isExecutableFile(atPath:executable.path) { return executable }
        var roots: [URL] = []
        if let resources = Bundle.main.resourceURL { roots.append(resources) }
        roots.append(Bundle.main.bundleURL)

        var probe = Bundle.main.bundleURL
        for _ in 0..<8 {
            probe.deleteLastPathComponent()
            let candidate = probe.appendingPathComponent("Resources/MyNAS/bin/mynas-core")
            if FileManager.default.isExecutableFile(atPath:candidate.path) { return candidate }
            let nested = probe.appendingPathComponent("client/Resources/MyNAS/bin/mynas-core")
            if FileManager.default.isExecutableFile(atPath:nested.path) { return nested }
        }
        return roots.compactMap { root in
            let candidate = root.appendingPathComponent("MyNAS/bin/mynas-core")
            return FileManager.default.isExecutableFile(atPath:candidate.path) ? candidate : nil
        }.first
    }
    public func start() throws {
        if process?.isRunning == true { return }
        guard let binary = resolvedExecutable ?? locateExecutable() else { throw FlashFindError.message("应用缺少 MyNAS 搜索资源，请重新构建") }
        resolvedExecutable = binary
        try FileManager.default.createDirectory(at:stateDirectory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let p=Process(),i=Pipe(),o=Pipe(),e=Pipe()
        p.executableURL=binary;p.arguments=[]

        p.environment=["PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","FF2_TRUST_DIR":stateDirectory.path]
        p.standardInput=i;p.standardOutput=o;p.standardError=e

        let identity = ObjectIdentifier(p)
        p.terminationHandler={ [weak self] _ in
            Task { @MainActor in
                guard let self, let current = self.process, ObjectIdentifier(current) == identity else { return }
                self.failed()
            }
        }
        try p.run(); process=p;input=i.fileHandleForWriting
        processGeneration += 1

        let generation = processGeneration
        DispatchQueue.global().async { [weak self] in
            var buffered=Data()
            while true {
                let bytes=o.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                buffered.append(bytes)
                while let index=buffered.firstIndex(of:10) {
                    let line=Data(buffered[..<index]);buffered.removeSubrange(...index)

                    if line.count > 2_000_000 {
                        Task { @MainActor [weak self] in
                            guard let self, self.stillCurrent(generation) else { return }
                            self.protocolCorruption("核心输出的一行超过 2 MB")
                        }
                        continue
                    }

                    let decoded = try? JSONSerialization.jsonObject(with: line)
                    Task { @MainActor [weak self] in
                        guard let self, self.stillCurrent(generation) else { return }
                        self.received(decoded)
                    }
                }

                if buffered.count > 2_000_000 {
                    Task { @MainActor [weak self] in
                        guard let self, self.stillCurrent(generation) else { return }
                        self.protocolCorruption("核心输出没有换行分隔，已超过 2 MB")
                    }
                    break
                }
            }
        }

        DispatchQueue.global().async { while !e.fileHandleForReading.availableData.isEmpty {} }
    }

    private func stillCurrent(_ generation: Int) -> Bool { generation == processGeneration }

    private func abortAll(_ error: FlashFindError) {
        let waits=pending;pending.removeAll();events.removeAll();commands.removeAll()
        earlyPayloads.removeAll()

        for task in watchdogs.values { task.cancel() }
        watchdogs.removeAll()
        for c in waits.values { c.resume(throwing:error) }
    }

    private func resetProcessState() {
        input=nil;process=nil
        didCheckRevision=false
        processGeneration += 1
    }

    private func failed() {
        resetProcessState()
        abortAll(.message("MyNAS 搜索进程已断开"))
    }

    private func terminateHelper() {
        let doomed = process
        resetProcessState()
        doomed?.terminate()
    }

    public static let expectedCoreRevision = 10

    private var didCheckRevision = false

    private func checkCoreRevisionOnce(_ m: [String: Any]) {
        guard !didCheckRevision else { return }
        didCheckRevision = true
        let actual = m["coreRevision"] as? Int
        guard actual != Self.expectedCoreRevision else { return }
        let actualText = actual.map(String.init) ?? "未知"
        observeProtocol?(["event": "coreRevisionMismatch",
                          "expected": Self.expectedCoreRevision,
                          "actual": actual ?? -1])

        abortAll(.message("搜索核心与客户端版本不一致（客户端期望 \(Self.expectedCoreRevision)，核心是 \(actualText)）。请重新安装闪寻。"))
        terminateHelper()
    }

    private func protocolCorruption(_ reason: String) {
        observeProtocol?(["event": "protocolCorruption", "reason": reason])
        abortAll(.message("与搜索核心的通讯已损坏（\(reason)）。核心已终止，下次操作时会重新启动，请重试一次。"))
        terminateHelper()
    }

    static func isTerminalEvent(_ event: String, message: [String: Any]) -> Bool {
        let terminal: Set<String> = ["capabilities", "trustState", "scopeState", "searchReturned",
                                     "disconnected", "cancelled", "error",
                                     "certificateTrustRequired", "authChallenge"]
        return event == "terminal" || terminal.contains(event)
            || (event == "authState" && (message["state"] as? String == "authenticated" || message["state"] as? String == "scopeReady"))
            || event == "controlAck"
            || (event == "sourceState" && message["state"] as? String == "disconnected")
            || (event == "batch" && message["queryID"] as? String == "none")
    }

    private func received(_ object: Any?) {

        guard let object else {
            protocolCorruption("核心输出的一行不是合法 JSON")
            return
        }
        guard let m = object as? [String:Any] else {
            protocolCorruption("核心输出的一行不是 JSON 对象")
            return
        }
        guard m["protocolVersion"] as? Int == 1 else {
            protocolCorruption("核心输出的一行协议版本不是 1")
            return
        }
        guard let id = m["requestID"] as? String else {
            protocolCorruption("核心输出的一行缺少 requestID")
            return
        }
        checkCoreRevisionOnce(m)
        observeProtocol?(m)
        events[id]?(m)
        let event=m["event"] as? String ?? ""

        let done = Self.isTerminalEvent(event, message: m)
        if done,let c=pending.removeValue(forKey:id) {
            watchdogs.removeValue(forKey:id)?.cancel()
            let command=commands.removeValue(forKey:id);events.removeValue(forKey:id)

            let early=earlyPayloads.removeValue(forKey:id) ?? [:]
            if event=="error" || (event=="terminal" && command != "search") {

                let payload = m["error"] as? [String: Any]
                let kind = (payload?["kind"] as? String) ?? "NAS 请求失败"
                let reason = payload?["reason"] as? String
                let apiCode = payload?["apiCode"] as? Int
                c.resume(throwing: FlashFindError.coreFailure(kind: kind, reason: reason, apiCode: apiCode))
            }
            else {
                var merged=early
                for (key,value) in m { merged[key]=value }
                c.resume(returning:merged)
            }
        }
        else if !done,commands[id]=="login" {

            earlyPayloads[id,default:[:]].merge(m) { _,latest in latest }
        }
    }
    public func request(_ command: String,sourceID: String,queryID: String="none",fields:[String:Any]=[:],event:(([String:Any])->Void)?=nil) async throws -> [String:Any] {
        try start(); let id=UUID().uuidString
        var m=fields;m["command"]=command;m["protocolVersion"]=1;m["requestID"]=id;m["sourceID"]=sourceID;m["queryID"]=queryID
        let data=try JSONSerialization.data(withJSONObject:m)+Data([10])
        return try await withCheckedThrowingContinuation { continuation in

            guard let input else {
                discard(id)
                continuation.resume(throwing:FlashFindError.message("NAS 控制通道已断开"))
                return
            }
            pending[id]=continuation;events[id]=event;commands[id]=command

            let seconds = watchdogSeconds
            watchdogs[id] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.timeOut(id)
            }
            do { try input.write(contentsOf:data) } catch {
                discard(id)
                continuation.resume(throwing:FlashFindError.message("NAS 控制通道不可用"))
            }
        }
    }

    private var watchdogs: [String: Task<Void, Never>] = [:]

    private func discard(_ id: String) {
        watchdogs.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)
        events.removeValue(forKey: id)
        commands.removeValue(forKey: id)
        earlyPayloads.removeValue(forKey: id)
    }

    private func timeOut(_ id: String) {
        guard let stored = pending[id] else { return }

        observeProtocol?(["event": "watchdogFired", "requestID": id])
        discard(id)
        stored.resume(throwing:FlashFindError.message("NAS 没有响应（\(Int(watchdogSeconds)) 秒）。可在高级诊断里查看协议日志。"))
    }
    public func shutdown() { try? input?.close();terminateHelper() }
}
