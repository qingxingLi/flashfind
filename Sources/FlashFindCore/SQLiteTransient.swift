import CSQLite

enum SQLiteTransient {
    static let destructor: sqlite3_destructor_type = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
