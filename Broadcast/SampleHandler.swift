import ReplayKit
import CoreMedia

// No retained buffers, networking, encoder, disk writes, or private APIs.
// The system starts and stops capture only through its user-facing broadcast UI.
final class SampleHandler: RPBroadcastSampleHandler {
    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {}
    override func broadcastPaused() {}
    override func broadcastResumed() {}
    override func broadcastFinished() {}
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        // Return immediately; the buffer is never copied, read, or retained.
    }
}
