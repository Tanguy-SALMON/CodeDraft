import Foundation

public enum BufferError: Error, Equatable {
    case cannotOpen(URL)
    case mapFailed
    case rangeOutOfBounds(Range<Int>)
    case notText
}
