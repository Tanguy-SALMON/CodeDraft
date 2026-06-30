public enum PieceSource { case original, add }

public struct Piece {
    var source: PieceSource
    var start: Int
    var length: Int
    var newlineCount: Int
}
