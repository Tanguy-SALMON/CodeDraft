import Foundation

public enum FileKitError: Error, Equatable {
    case notAFile(URL)
    case unreadable(URL, posixErrno: Int32)
    case lossyEncodingRefused(TextEncoding)
    case readOnly(URL)
    case saveFailed(URL, posixErrno: Int32)
    case disappeared(URL)
}
