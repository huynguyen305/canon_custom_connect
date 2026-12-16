import Foundation
import AVFoundation
import CoreImage

/// Records live view frames into an H.264 .mov on the phone. Video has the live view
/// resolution (about 960x640 on the RP), no audio, and a frame rate set by how fast
/// frames arrive over the cable.
final class LiveViewRecorder {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime: CFTimeInterval = 0
    private let context = CIContext()
    private let queue = DispatchQueue(label: "lv-recorder")
    private(set) var outputURL: URL?
    private(set) var isRecording = false

    func start(width: Int, height: Int) throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("liveview-\(Int(Date().timeIntervalSince1970)).mov")
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        i.expectsMediaDataInRealTime = true
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard w.canAdd(i) else { throw CocoaError(.fileWriteUnknown) }
        w.add(i)
        guard w.startWriting() else { throw w.error ?? CocoaError(.fileWriteUnknown) }
        w.startSession(atSourceTime: .zero)
        writer = w
        input = i
        adaptor = a
        outputURL = url
        startTime = CACurrentMediaTime()
        isRecording = true
    }

    func append(_ image: CIImage) {
        queue.async { [weak self] in
            guard let self, self.isRecording, let input = self.input, let adaptor = self.adaptor,
                  input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let pb = buffer else { return }
            self.context.render(image, to: pb)
            let t = CMTime(seconds: CACurrentMediaTime() - self.startTime, preferredTimescale: 600)
            adaptor.append(pb, withPresentationTime: t)
        }
    }

    func finish() async -> URL? {
        await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            queue.async { [weak self] in
                guard let self, let writer = self.writer, self.isRecording else {
                    cont.resume(returning: nil)
                    return
                }
                self.isRecording = false
                self.input?.markAsFinished()
                writer.finishWriting {
                    cont.resume(returning: writer.status == .completed ? self.outputURL : nil)
                }
            }
        }
    }
}
