/**
 The frames the system links while a handler runs, other than the frame
 of the call itself (`TUASFrameType` in AppleScript.framework):

 ```
 kind             linked by            unlinked by
 try              ErrorHandler         EndErrorHandler, or an error
 repeat           LinkRepeat           the test of the loop, or Exit
 tell             Tell                 EndTell
 considerations   Consider             EndConsider
 timeout          BeginTimeout         EndTimeout
 transaction      BeginTransaction     EndTransaction
 ```

 They are a chain, the newest first. An instruction that leaves a block
 does not name it: `Exit` unlinks frames up to the nearest `repeat`,
 an error up to the nearest `try`, and an end instruction takes the
 newest frame for its own. So where such an instruction leads depends on
 the frames linked when it runs, not on where it is in the code.
 */
package enum FrameKind: Sendable {
    case `try`, `repeat`, tell, considerations, timeout, transaction
}

/**
 One linked frame, with the frames linked before it.

 - `resume`: for a `try` and a `repeat`, where the run goes on when the
   frame is unlinked: the handler, or the end of the loop.
 - `depth`: the number of frames of the chain, this one counted.
 */
package final class Frame {
    package let kind: FrameKind
    package let resume: Int?
    package let parent: Frame?
    package let depth: Int

    init(_ kind: FrameKind, resume: Int? = nil, parent: Frame?) {
        self.kind = kind
        self.resume = resume
        self.parent = parent
        self.depth = (parent?.depth ?? 0) + 1
    }

    /** The nearest frame of one kind, this one first. */
    func nearest(_ kind: FrameKind) -> Frame? {
        var frame: Frame? = self
        while let current = frame, current.kind != kind {
            frame = current.parent
        }
        return frame
    }
}

/**
 True when two chains hold the same frames in the same order. Two paths
 that reach one instruction with different chains do not leave the
 blocks around it in the same way.
 */
func sameFrames(_ left: Frame?, _ right: Frame?) -> Bool {
    var left = left
    var right = right
    while let a = left, let b = right {
        if a === b {
            return true
        }
        if a.kind != b.kind || a.resume != b.resume || a.depth != b.depth {
            return false
        }
        left = a.parent
        right = b.parent
    }
    return left == nil && right == nil
}

/**
 How many frames one path can link. Real code links a few; a loop of
 `Tell` would link without end. It is the number of blocks that
 `shapeFindings` accepts one inside the other, so code that has the
 shape of compiled code never reaches it.
 */
let maximumFrameDepth = maximumRegionDepth
