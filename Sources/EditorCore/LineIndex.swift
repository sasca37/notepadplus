import Foundation

/// 각 줄의 시작 위치(UTF-16 오프셋) 목록. 편집할 때마다 바뀐 부분만 갱신한다.
/// 줄바꿈은 "\n"만 센다 (편집기 내부 텍스트는 항상 LF로 통일되어 있다).
public final class LineIndex {
    public private(set) var starts: [Int] = [0]

    public init() {}

    public init(_ string: NSString) {
        rebuild(string)
    }

    public var lineCount: Int { starts.count }

    public func rebuild(_ string: NSString) {
        starts = [0] + Self.newlinePositions(in: string, range: NSRange(location: 0, length: string.length)).map { $0 + 1 }
    }

    /// NSTextStorage의 didProcessEditing 정보로 갱신한다.
    /// - Parameters:
    ///   - editedRange: 새 문자열 기준으로 바뀐 범위
    ///   - delta: 길이 변화량
    public func update(_ string: NSString, editedRange: NSRange, changeInLength delta: Int) {
        let loc = editedRange.location
        let oldEnd = NSMaxRange(editedRange) - delta
        // 옛 범위 [loc, oldEnd) 안의 줄바꿈이 만든 줄 시작은 (loc, oldEnd] 에 있다.
        let lo = upperBound(loc)
        let hi = upperBound(oldEnd)
        if delta != 0 {
            for i in hi..<starts.count { starts[i] += delta }
        }
        let inserted = Self.newlinePositions(in: string, range: editedRange).map { $0 + 1 }
        starts.replaceSubrange(lo..<hi, with: inserted)
    }

    /// 0부터 시작하는 줄 번호.
    public func lineNumber(at location: Int) -> Int {
        max(0, upperBound(location) - 1)
    }

    /// 줄 전체 범위 (끝의 "\n" 포함).
    public func range(ofLine line: Int, length: Int) -> NSRange {
        let l = min(max(0, line), starts.count - 1)
        let start = starts[l]
        let end = l + 1 < starts.count ? starts[l + 1] : length
        return NSRange(location: start, length: max(0, end - start))
    }

    /// starts에서 value보다 큰 첫 원소의 인덱스.
    private func upperBound(_ value: Int) -> Int {
        var lo = 0
        var hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func newlinePositions(in string: NSString, range: NSRange) -> [Int] {
        var result: [Int] = []
        let chunk = 8192
        var buffer = [unichar](repeating: 0, count: chunk)
        var pos = range.location
        let end = NSMaxRange(range)
        while pos < end {
            let n = min(chunk, end - pos)
            buffer.withUnsafeMutableBufferPointer { ptr in
                string.getCharacters(ptr.baseAddress!, range: NSRange(location: pos, length: n))
            }
            for i in 0..<n where buffer[i] == 10 {
                result.append(pos + i)
            }
            pos += n
        }
        return result
    }
}
