import Foundation
import os

/// Real-time-safe stereo ring buffer.
/// Audio callback uses `os_unfair_lock_trylock` so it never blocks the IO thread.
public final class StereoRingBuffer: @unchecked Sendable {
    public let capacity: Int
    private var left: [Float]
    private var right: [Float]
    private var writeIndex: Int = 0
    private var lock = os_unfair_lock_s()

    public init(capacity: Int = 16384) {
        self.capacity = capacity
        self.left = [Float](repeating: 0, count: capacity)
        self.right = [Float](repeating: 0, count: capacity)
    }

    /// Push interleaved stereo or mono samples from the audio thread.
    public func pushInterleaved(_ ptr: UnsafePointer<Float>, frameCount: Int, channels: Int) {
        guard frameCount > 0, channels > 0 else { return }
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }

        var idx = writeIndex
        let cap = capacity
        if channels >= 2 {
            for i in 0..<frameCount {
                left[idx] = ptr[i * channels]
                right[idx] = ptr[i * channels + 1]
                idx += 1
                if idx == cap { idx = 0 }
            }
        } else {
            for i in 0..<frameCount {
                let s = ptr[i]
                left[idx] = s
                right[idx] = s
                idx += 1
                if idx == cap { idx = 0 }
            }
        }
        writeIndex = idx
    }

    /// Push non-interleaved (planar) stereo or mono buffers from the audio thread.
    public func pushPlanar(leftPtr: UnsafePointer<Float>, rightPtr: UnsafePointer<Float>?, frameCount: Int) {
        guard frameCount > 0 else { return }
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }

        var idx = writeIndex
        let cap = capacity
        let rPtr = rightPtr ?? leftPtr
        for i in 0..<frameCount {
            left[idx] = leftPtr[i]
            right[idx] = rPtr[i]
            idx += 1
            if idx == cap { idx = 0 }
        }
        writeIndex = idx
    }

    /// Copy the most recent `count` stereo frames into destination buffers.
    public func copyLatest(count: Int, intoLeft dstL: inout [Float], intoRight dstR: inout [Float]) {
        let n = min(count, capacity)
        if dstL.count != n { dstL = [Float](repeating: 0, count: n) }
        if dstR.count != n { dstR = [Float](repeating: 0, count: n) }

        os_unfair_lock_lock(&lock)
        let end = writeIndex
        let cap = capacity
        let start = (end - n + cap) % cap
        if start + n <= cap {
            dstL.withUnsafeMutableBufferPointer { dst in
                left.withUnsafeBufferPointer { src in
                    dst.baseAddress!.update(from: src.baseAddress! + start, count: n)
                }
            }
            dstR.withUnsafeMutableBufferPointer { dst in
                right.withUnsafeBufferPointer { src in
                    dst.baseAddress!.update(from: src.baseAddress! + start, count: n)
                }
            }
        } else {
            let firstPart = cap - start
            let secondPart = n - firstPart
            dstL.withUnsafeMutableBufferPointer { dst in
                left.withUnsafeBufferPointer { src in
                    dst.baseAddress!.update(from: src.baseAddress! + start, count: firstPart)
                    (dst.baseAddress! + firstPart).update(from: src.baseAddress!, count: secondPart)
                }
            }
            dstR.withUnsafeMutableBufferPointer { dst in
                right.withUnsafeBufferPointer { src in
                    dst.baseAddress!.update(from: src.baseAddress! + start, count: firstPart)
                    (dst.baseAddress! + firstPart).update(from: src.baseAddress!, count: secondPart)
                }
            }
        }
        os_unfair_lock_unlock(&lock)
    }
}
