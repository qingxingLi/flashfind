import Foundation

public struct MCPIntegrationPrompt: Equatable, Sendable {

    public static let toolNames = ["list_sources", "locate", "locate_many",
                                   "search", "get_metadata", "recent"]

    public let helperPath: String

    public init(helperPath: String) {
        self.helperPath = helperPath
    }

    public static func helperPath(forAppAt bundleURL: URL) -> String {
        bundleURL.appendingPathComponent("Contents/Helpers/flashfind-mcp").path
    }

    public var text: String {
        """
        请把闪寻（FlashFind）接入你这边。它是本机的一个文件查找服务，走 MCP，stdio。

        名称：flashfind
        命令：\(helperPath)
        参数：无

        能直接配置就配好，配不了就告诉我最短的手动步骤。

        接好之后按这个顺序做，每步告诉我结果：
        1. 调 list_sources，列出你现在能看到哪些来源。
        2. 调 locate，用一个关键词找一个文件（查找范围由勾选的来源决定，不接受路径参数）。
        3. 调 get_metadata 取它的 size_bytes 与 modified，再调一次 recent。

        工具就是这六个，没有别的：\(Self.toolNames.joined(separator: "、"))。
        闪寻只在用户勾选过的来源里找，不读文件内容，也不上传任何东西。
        只按文件名和路径匹配关键词，不理解整句描述：用户用长句描述需求时，先用 search
        按几个短词广搜候选，再挑关键词用 locate 收窄。结果里 score 为 0 且 reasons 为空
        表示没有命中，不要当成找到了。
        relative_path 是相对各来源自己根目录的路径，不是绝对路径；跨来源比较要连
        source_id 一起看。找不到就说找不到，不要猜路径。
        warnings 里若提示某个来源不可用，请如实转告用户并照里面的步骤排查，
        不要改用命令行全盘扫描兜底。
        """
    }
}

public enum MCPIntegrationText {

    public static let title = "接入 AI 客户端"

    public static let copyButton = "复制接入提示词"
    public static let copied = "已复制"

    public static let saveFirst = "保存之后，这里会出现可以复制给 AI 客户端的接入说明。"

    public static let otherClientsTitle = "换个客户端？"

    public static let otherClientsDetail = """
    各家客户端写法不一样，闪寻这边只提供一个 stdio 程序，需要你填的只有两样：命令填上面那个路径，参数留空。

    具体怎么填以各自文档里讲 MCP 的那一节为准。你不需要在这里选客户端——填进去的永远是同一个路径。
    """

    public static let footer = "把这段整个复制给 AI 客户端，它就知道该启动哪个程序、接完先验证什么。"
}
