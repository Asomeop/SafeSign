//
//  ContentView.swift
//  ASLTranslator
//
//  Created by Bryan Miller on 1/8/26.
//
import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @State private var showDebug = false

    var body: some View {
        ZStack {
            // Camera feed
            CameraView(session: camera.session)
                .ignoresSafeArea()

            // Overlay points
            GeometryReader { _ in
                Canvas { context, size in
                    for p in camera.points {
                        let x = p.x * size.width
                        let y = (1 - p.y) * size.height
                        let circle = Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                        context.fill(circle, with: .color(.red))
                    }
                }
                .allowsHitTesting(false)
                .ignoresSafeArea()
            }

            // TOP HUD (single compact card)
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text("Pred: \(camera.prediction)")
                        .font(.headline)
                    Text(String(format: "%.2f", camera.confidence))
                        .font(.subheadline)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.15))
                        .clipShape(Capsule())

                    Spacer()

                    Button {
                        withAnimation { showDebug.toggle() }
                    } label: {
                        Image(systemName: showDebug ? "chevron.up" : "chevron.down")
                            .font(.headline)
                            .padding(8)
                            .background(.white.opacity(0.15))
                            .clipShape(Circle())
                    }
                }

                if showDebug {
                    HStack(spacing: 12) {
                        Label(camera.handDetected ? "Hand: Yes" : "Hand: No",
                              systemImage: camera.handDetected ? "hand.raised.fill" : "hand.raised")
                        .font(.subheadline)

                        Spacer()

                        Text("Landmarks: \(camera.pointCount)")
                            .font(.subheadline)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.top, 10)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 48) // keeps it off the notch
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            // BOTTOM TRANSCRIPT + CONTROLS
            VStack(spacing: 12) {
                Spacer()

                VStack(alignment: .leading, spacing: 10) {
                    Text(camera.transcript.isEmpty ? "Transcript will appear here..." : camera.transcript)
                        .font(.title3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)

                    HStack(spacing: 12) {
                        Button("Space") { camera.commitSpace() }
                        Button("Backspace") { camera.backspace() }
                        Button("Clear") { camera.clearTranscript() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .background(.black.opacity(0.55))
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 18)
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
