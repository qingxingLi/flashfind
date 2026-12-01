import Foundation

/// Spotlight 查询谓词的构造（纯函数，可断言）。
///
/// 为什么单独抽出来：内容搜索是**一个 OR 分支**，而格式限制必须留在 OR 外面
/// 继续 AND —— 正确形状是 `(名字 OR 内容) AND 格式`。写成
/// `名字 OR (内容 AND 格式)` 会让「名字命中但格式不符」的行漏进来，
/// 而界面上只表现为「偶尔多几条」，肉眼几乎查不出来。
///
/// `LIKE` 里 `*`、`?`、`\` 是通配符，用户输入里的字面量必须先转义，
/// 否则搜 `100%`、`a*b` 会变成一条匹配一切的模式。
public enum SpotlightPredicate {

    public static func build(terms: [String], extensions: [String],
                             includeContent: Bool) -> NSPredicate? {
        guard !terms.isEmpty || !extensions.isEmpty else { return nil }
        var clauses: [NSPredicate] = []

        if !terms.isEmpty {
            let byName = combine(.and, terms.map {
                NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*" + escaped($0) + "*")
            })
            if includeContent {
                // 内容侧同样要求**每个词都出现**：与名字侧的口径一致，
                // 否则「报告 2026」会在内容里分别命中两个词的两份文件上穿透。
                let byContent = combine(.and, terms.map {
                    NSPredicate(format: "%K LIKE[cd] %@", "kMDItemTextContent", "*" + escaped($0) + "*")
                })
                clauses.append(NSCompoundPredicate(orPredicateWithSubpredicates: [byName, byContent]))
            } else {
                clauses.append(byName)
            }
        }

        if !extensions.isEmpty {
            // 多个扩展名之间是「或」：`测试报告 ppt` 要同时出 .ppt 与 .pptx。
            let choices = extensions.map { ext in
                NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*." + escaped(ext))
            }
            clauses.append(choices.count == 1 ? choices[0] : NSCompoundPredicate(orPredicateWithSubpredicates: choices))
        }

        return combine(.and, clauses)
    }

    /// 只有一个子句时**直接返回它**，不要包一层单子节点的 compound。
    ///
    /// ★ 不是洁癖：单子节点的 `NSCompoundPredicate` 交给 `NSMetadataQuery`
    ///   会让测试进程直接 SIGABRT（`freed pointer was not the last allocation`，
    ///   2026-11-28 实测，仅在 Spotlight 查询这条路上）。原实现「单条就返回
    ///   比较谓词、多条才 compound」的形状必须原样保留。
    static func combine(_ type: NSCompoundPredicate.LogicalType, _ predicates: [NSPredicate]) -> NSPredicate {
        predicates.count == 1 ? predicates[0] : NSCompoundPredicate(type: type, subpredicates: predicates)
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "?", with: "\\?")
    }
}
