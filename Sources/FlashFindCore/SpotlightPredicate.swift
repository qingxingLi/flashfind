import Foundation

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
                let byContent = combine(.and, terms.map {
                    NSPredicate(format: "%K LIKE[cd] %@", "kMDItemTextContent", "*" + escaped($0) + "*")
                })
                clauses.append(NSCompoundPredicate(orPredicateWithSubpredicates: [byName, byContent]))
            } else {
                clauses.append(byName)
            }
        }

        if !extensions.isEmpty {
            let choices = extensions.map { ext in
                NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*." + escaped(ext))
            }
            clauses.append(choices.count == 1 ? choices[0] : NSCompoundPredicate(orPredicateWithSubpredicates: choices))
        }

        return combine(.and, clauses)
    }

    static func combine(_ type: NSCompoundPredicate.LogicalType, _ predicates: [NSPredicate]) -> NSPredicate {
        predicates.count == 1 ? predicates[0] : NSCompoundPredicate(type: type, subpredicates: predicates)
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "?", with: "\\?")
    }
}
