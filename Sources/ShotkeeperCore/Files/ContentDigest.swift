import Foundation

/// A digest of a file's whole content, for grouping exact copies in Clean Up (clean-up spec "Exact duplicates").
/// Sibling of `ContentFingerprint`, which is not good enough here: it includes the modification time (so a `cp` or a
/// sync-conflict copy doesn't match) and covers only the first 64 KiB.
///
/// FNV-1a 64 over every byte, read in 1 MiB chunks. Not SHA-256 for the same reason as the fingerprint: plain
/// Foundation has none on Linux and core takes no dependencies. The digest only groups files: two different files
/// with equal size and digest are at worst listed together. Before a copy is moved to the Trash it is compared byte
/// for byte with its kept copy (ticket 07); that comparison is the guarantee, not this digest. Nothing is stored.
public enum ContentDigest {
    static let chunkSize = 1024 * 1024

    public static func compute(for url: URL) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = ContentFingerprint.fnv1a64Seed
        var more = true
        while more {
            try drainingAutoreleased {
                if let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
                    hash = ContentFingerprint.fnv1a64(chunk, continuing: hash)
                } else {
                    more = false
                }
            }
        }
        return hash
    }

    /// Whether `a` and `b` hold exactly the same bytes: the guarantee before Clean Up moves a duplicate to the Trash
    /// (clean-up spec "Exact duplicates", step 4). Streamed in 1 MiB chunks, so neither file is read whole; stops at
    /// the first difference. A file that can't be read throws.
    public static func identical(_ a: URL, _ b: URL) throws -> Bool {
        let first = try FileHandle(forReadingFrom: a)
        defer { try? first.close() }
        let second = try FileHandle(forReadingFrom: b)
        defer { try? second.close() }
        var same = true
        var more = true
        while more, same {
            try drainingAutoreleased {
                let x = try first.read(upToCount: chunkSize) ?? Data()
                let y = try second.read(upToCount: chunkSize) ?? Data()
                if x != y { same = false } else if x.isEmpty { more = false }
            }
        }
        return same
    }

    /// On Darwin, each 1 MiB chunk `FileHandle` returns can be autoreleased: a walk of thousands of files on a
    /// detached task would hold them all until it ends. A pool per chunk frees each one as soon as it is hashed.
    private static func drainingAutoreleased(_ body: () throws -> Void) rethrows {
        #if canImport(Darwin)
        try autoreleasepool(invoking: body)
        #else
        try body()
        #endif
    }
}
