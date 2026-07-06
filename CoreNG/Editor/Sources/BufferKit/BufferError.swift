import Foundation

public enum BufferError: Error, Equatable {
    case cannotOpen(URL)
    case mapFailed
    case rangeOutOfBounds(Range<Int>)
    case notText
    /// A revision-guarded apply was rejected because the buffer changed since the caller
    /// captured its revision — the edit's ranges would be stale. See `DocumentBuffer.revision`.
    case staleRevision
}
