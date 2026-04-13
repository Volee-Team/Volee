//
//  PhotoCropView.swift
//  Volee
//
//  Square-crop UI. User pans and pinch-zooms the image behind the crop frame,
//  then taps "Use Photo" to receive a square UIImage back.
//

import SwiftUI

struct PhotoCropView: View {
    let image: UIImage
    var onCrop: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    // The size of the square crop zone on screen
    private let cropSize: CGFloat = 280

    // Gesture state
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @GestureState private var pinchDelta: CGFloat = 1.0
    @GestureState private var dragDelta: CGSize = .zero

    // Initial aspect-fill scale so image fills the crop square on first render
    private var fitScale: CGFloat {
        max(cropSize / image.size.width, cropSize / image.size.height)
    }

    // Scaled dimensions of the image at the current user scale
    private var displayedWidth:  CGFloat { image.size.width  * fitScale * scale }
    private var displayedHeight: CGFloat { image.size.height * fitScale * scale }

    // Max offset so the crop area is always covered
    private var maxOffsetX: CGFloat { max(0, (displayedWidth  - cropSize) / 2) }
    private var maxOffsetY: CGFloat { max(0, (displayedHeight - cropSize) / 2) }

    @State private var isCropping = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {

                // Top bar – high zIndex so gestures below cannot intercept
                HStack {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.white)
                        .font(.system(size: 16))
                        .padding(.leading, 20)
                    Spacer()
                    Text("Move and Scale")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        guard !isCropping else { return }
                        isCropping = true
                        let cropped = cropImage()
                        onCrop(cropped)
                        dismiss()
                    } label: {
                        Text("Use Photo")
                            .foregroundStyle(isCropping ? Color.gray : Color(red: 0.3, green: 0.6, blue: 1.0))
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .disabled(isCropping)
                    .padding(.trailing, 20)
                }
                .frame(height: 48)
                .padding(.top, UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first?.windows.first?.safeAreaInsets.top ?? 50)
                .zIndex(1)

                Spacer()

                // Crop area
                ZStack {
                    // The pannable / zoomable image
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: displayedWidth  * pinchDelta,
                               height: displayedHeight * pinchDelta)
                        .offset(x: clampX(offset.width + dragDelta.width, pinchDelta: pinchDelta),
                                y: clampY(offset.height + dragDelta.height, pinchDelta: pinchDelta))
                        .clipped()
                        .frame(width: cropSize, height: cropSize)

                    // Dimming mask with transparent square hole
                    CropOverlay(cropSize: cropSize)
                        .allowsHitTesting(false)
                }
                .frame(width: cropSize, height: cropSize)
                .contentShape(Circle())
                .clipShape(RoundedRectangle(cornerRadius: 140)) // circle crop
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.85), lineWidth: 2)
                        .allowsHitTesting(false)
                )
                .gesture(
                    SimultaneousGesture(
                        MagnificationGesture()
                            .updating($pinchDelta) { value, state, _ in state = value }
                            .onEnded { value in
                                scale = max(1.0, scale * value)
                                // Clamp offset after scale change
                                offset = CGSize(
                                    width:  clampX(offset.width,  pinchDelta: 1),
                                    height: clampY(offset.height, pinchDelta: 1)
                                )
                            },
                        DragGesture()
                            .updating($dragDelta) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                offset = CGSize(
                                    width:  clampX(offset.width  + value.translation.width,  pinchDelta: 1),
                                    height: clampY(offset.height + value.translation.height, pinchDelta: 1)
                                )
                            }
                    )
                )

                Spacer()

                // Hint
                Text("Pinch to zoom · Drag to reposition")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.bottom, 32)
            }
        }
    }

    // MARK: - Helpers

    private func clampX(_ x: CGFloat, pinchDelta: CGFloat) -> CGFloat {
        let w = displayedWidth * pinchDelta
        let limit = max(0, (w - cropSize) / 2)
        return max(-limit, min(limit, x))
    }

    private func clampY(_ y: CGFloat, pinchDelta: CGFloat) -> CGFloat {
        let h = displayedHeight * pinchDelta
        let limit = max(0, (h - cropSize) / 2)
        return max(-limit, min(limit, y))
    }

    // MARK: - Crop

    /// Renders the visible crop-square region into a square UIImage.
    private func cropImage() -> UIImage {
        let outputSize = CGSize(width: cropSize, height: cropSize)
        let renderer = UIGraphicsImageRenderer(size: outputSize)
        return renderer.image { _ in
            let w = image.size.width  * fitScale * scale
            let h = image.size.height * fitScale * scale
            let x = (cropSize - w) / 2 + offset.width
            let y = (cropSize - h) / 2 + offset.height
            image.draw(in: CGRect(x: x, y: y, width: w, height: h))
        }
    }
}

// MARK: - Crop Overlay

/// Semi-transparent dim layer with a circular transparent hole.
private struct CropOverlay: View {
    let cropSize: CGFloat

    var body: some View {
        // Just a subtle grid overlay
        ZStack {
            // Rule-of-thirds lines
            VStack(spacing: 0) {
                Spacer()
                Rectangle()
                    .fill(Color.white.opacity(0.25))
                    .frame(height: 0.5)
                Spacer()
                Rectangle()
                    .fill(Color.white.opacity(0.25))
                    .frame(height: 0.5)
                Spacer()
            }

            HStack(spacing: 0) {
                Spacer()
                Rectangle()
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 0.5)
                Spacer()
                Rectangle()
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 0.5)
                Spacer()
            }
        }
        .frame(width: cropSize, height: cropSize)
    }
}
