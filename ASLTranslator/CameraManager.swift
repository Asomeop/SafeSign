//
//  CameraManager.swift
//  ASLTranslator
//
//  Created by Bryan Miller on 1/8/26.
//

import Foundation
import AVFoundation
import Vision
import Combine
import CoreGraphics
import CoreML

final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var handDetected: Bool = false
    @Published var pointCount: Int = 0
    @Published var points: [CGPoint] = []
    @Published var prediction: String = "-"
    @Published var confidence: Float = 0.0
    @Published var transcript: String = ""
    
    private var lastPred: String = "-"
    private var stableCount: Int = 0

    private var lastCommitted: String = ""
    private var lastCommitTime: Date = .distantPast

    private let videoOutput = AVCaptureVideoDataOutput()
    private let visionQueue = DispatchQueue(label: "vision.queue")
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")
    private var isConfigured = false
    private let handPoseRequest: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()
    private lazy var aslModel: ASLClassifierXY? = {
        do {
            let config = MLModelConfiguration()
            return try ASLClassifierXY(configuration: config)
        } catch {
            print("Failed to load ASLClassifierXY model:", error)
            return nil
        }
    }()

    func start() {
        sessionQueue.async {
            self.configureSession()
            self.session.startRunning()
        }
    }

    func stop() {
        sessionQueue.async {
            self.session.stopRunning()
        }
    }


    private func configureSession() {
            if isConfigured { return }
            session.beginConfiguration()
            session.sessionPreset = .high

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            print("Failed to create camera input")
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: visionQueue)

        guard session.canAddOutput(videoOutput) else {
            print("Failed to add video output")
            session.commitConfiguration()
            return
        }
        session.addOutput(videoOutput)

        // Make orientation consistent
        if let connection = videoOutput.connection(with: .video) {
            if #available(iOS 17.0, *) {
                // Portrait = 90 degrees for the camera buffer
                connection.videoRotationAngle = 90
            } else {
                connection.videoOrientation = .portrait
            }

            // Optional: mirror the front camera so it matches what you see in preview
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = true
            }
        }

        session.commitConfiguration()
        isConfigured = true
    }
    
    private func normalizeTo42(_ pts: [CGPoint]) -> [Float] {
        // pts: 21 normalized points (0..1)
        // match training: center by wrist, scale by max distance, keep x/y only
        let wrist = pts[0]

        var centered: [(Float, Float)] = []
        centered.reserveCapacity(21)

        for p in pts {
            centered.append((Float(p.x - wrist.x), Float(p.y - wrist.y)))
        }

        var maxDist: Float = 0
        for (x, y) in centered {
            let d = sqrt(x*x + y*y)
            if d > maxDist { maxDist = d }
        }
        if maxDist < 1e-6 { maxDist = 1.0 }

        var out: [Float] = []
        out.reserveCapacity(42)
        for (x, y) in centered {
            out.append(x / maxDist)
            out.append(y / maxDist)
        }
        return out
    }
    func commitSpace() {
        DispatchQueue.main.async {
            if !self.transcript.hasSuffix(" ") && !self.transcript.isEmpty {
                self.transcript += " "
            }
        }
    }

    func backspace() {
        DispatchQueue.main.async {
            guard !self.transcript.isEmpty else { return }
            self.transcript.removeLast()
        }
    }

    func clearTranscript() {
        DispatchQueue.main.async {
            self.transcript = ""
        }
    }
    private func commitLetterIfNeeded(_ label: String, confidence conf: Float) {
        let minConfidence: Float = 0.85
        let cooldownSeconds: TimeInterval = 0.6      // general debounce between commits
        let repeatCooldown: TimeInterval = 1.0       // allow same letter again after this

        guard conf >= minConfidence else { return }

        let now = Date()

        // General cooldown so it doesn't spam
        guard now.timeIntervalSince(lastCommitTime) >= cooldownSeconds else { return }

        // If it's the same letter, only allow it again after repeatCooldown
        if label == lastCommitted {
            guard now.timeIntervalSince(lastCommitTime) >= repeatCooldown else { return }
        }

        lastCommitted = label
        lastCommitTime = now

        DispatchQueue.main.async {
            self.transcript += label
        }
    }

//    private func commitLetterIfNeeded(_ label: String, confidence conf: Float) {
//        // Tune these as you like
//        let minConfidence: Float = 0.85
//        let cooldownSeconds: TimeInterval = 0.6
//
//        guard conf >= minConfidence else { return }
//
//        let now = Date()
//        guard now.timeIntervalSince(lastCommitTime) >= cooldownSeconds else { return }
//
//        // Prevent committing the same letter repeatedly while holding it
//        guard label != lastCommitted else { return }
//
//        lastCommitted = label
//        lastCommitTime = now
//
//        DispatchQueue.main.async {
//            self.transcript += label
//        }
//    }
    

}




extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])

        do {
            try handler.perform([handPoseRequest])

            guard let observation = handPoseRequest.results?.first else {
                DispatchQueue.main.async {
                    self.handDetected = false
                    self.pointCount = 0
                    self.points = []
                }
                return
            }

            // Get all recognized points
            let recognized = try observation.recognizedPoints(.all)

            // Fixed ordering: wrist + 4 joints per finger (thumb->pinky) = 21 points
            let orderedKeys: [VNHumanHandPoseObservation.JointName] = [
                .wrist,

                .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
                .indexMCP, .indexPIP, .indexDIP, .indexTip,
                .middleMCP, .middlePIP, .middleDIP, .middleTip,
                .ringMCP, .ringPIP, .ringDIP, .ringTip,
                .littleMCP, .littlePIP, .littleDIP, .littleTip
            ]

            // Build ordered list (normalized coords)
            var orderedPoints: [CGPoint] = []
            orderedPoints.reserveCapacity(21)

            for k in orderedKeys {
                if let p = recognized[k], p.confidence > 0.3 {
                    orderedPoints.append(CGPoint(x: p.location.x, y: p.location.y))
                } else {
                    // If any keypoint missing, skip prediction this frame
                    orderedPoints = []
                    break
                }
            }
            if orderedPoints.count == 21, let model = aslModel {

                // Fix mirroring: flip X because front camera is mirrored
                let adjustedPoints = orderedPoints.map { CGPoint(x: 1 - $0.x, y: 1 - $0.y) }
                let vec = normalizeTo42(adjustedPoints)

                do {
                    let input = try MLMultiArray(shape: [1, 42], dataType: .float32)

                    for i in 0..<42 {
                        input[[0, i] as [NSNumber]] = NSNumber(value: vec[i])
                    }

                    let pred = try model.prediction(landmarks: input)

                    let label = pred.classLabel
                    let conf = Float(pred.classLabel_probs[label] ?? 0)

                    if label == lastPred {
                        stableCount += 1
                    } else {
                        lastPred = label
                        stableCount = 1
                    }

                    if stableCount >= 10{ // increased it to 90, so it takes 3 seconds to get a prediction
                        DispatchQueue.main.async {
                            self.prediction = label
                            self.confidence = conf
                        }

                        // ✅ commit a character when it's stable
                        commitLetterIfNeeded(label, confidence: conf)
                    }


                } catch {
                    // Useful debug if something breaks:
                    // print("CoreML prediction error:", error)
                }
            }



            DispatchQueue.main.async {
                self.handDetected = !orderedPoints.isEmpty
                self.pointCount = orderedPoints.count
                self.points = orderedPoints
            }


        } catch {
            print("Vision error: \(error)")
        }
    }
}
