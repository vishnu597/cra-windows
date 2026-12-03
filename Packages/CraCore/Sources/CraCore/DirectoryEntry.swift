import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A folder entry that `readdir` returned.
public enum DirectoryEntry {
    /// The entry's name, read as far as its length and no further. readdir packs entries only as long as their names, so
    /// `d_name` is rarely its declared 1024 bytes: copying it whole read past the last entry of readdir's buffer, which
    /// crashed when that buffer ended at the end of mapped memory.
    #if canImport(Darwin) || canImport(Glibc)
    public static func name(_ entry: UnsafePointer<dirent>) -> String {
        #if canImport(Darwin)
        let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + MemoryLayout<dirent>.offset(of: \dirent.d_name)!,
                                           count: Int(entry.pointee.d_namlen))
        return String(decoding: bytes, as: UTF8.self)
        #else
        // Linux has no d_namlen: bound the NUL-terminated name by this entry, not the declared tuple.
        let offset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
        let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + offset,
                                           count: max(0, Int(entry.pointee.d_reclen) - offset))
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        #endif
    }
    #endif
}
