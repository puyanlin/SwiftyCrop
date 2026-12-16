import SwiftUI
import UIKit

class CropViewModel: ObservableObject {
    private let maskRadius: CGFloat
    private let maxMagnificationScale: CGFloat // The maximum allowed scale factor for image magnification.
    private let maskShape: MaskShape // The shape of the mask used for cropping.
    private let rectAspectRatio: CGFloat // The aspect ratio for rectangular masks.

    /// Space kept between the mask and the edges of the crop area.
    static let maskMargin: CGFloat = 16

    var imageSizeInView: CGSize = .zero // The size of the image as displayed in the view (aspect fit, before `scale`).
    private(set) var containerSize: CGSize = .zero // The size of the area the image and the mask are laid out in.
    @Published var maskSize: CGSize = .zero // The size of the mask used for cropping. This is updated based on the mask shape and available space.
    @Published var scale: CGFloat = 1.0 // The current scale factor of the image.
    @Published var lastScale: CGFloat = 1.0 // The previous scale factor of the image.
    @Published var offset: CGSize = .zero // The current offset of the image.
    @Published var lastOffset: CGSize = .zero // The previous offset of the image.
    @Published var angle: Angle = Angle(degrees: 0) // The current rotation angle of the image.
    @Published var lastAngle: Angle = Angle(degrees: 0) // The previous rotation angle of the image.

    init(
        maskRadius: CGFloat,
        maxMagnificationScale: CGFloat,
        maskShape: MaskShape,
        rectAspectRatio: CGFloat
    ) {
        self.maskRadius = maskRadius
        self.maxMagnificationScale = maxMagnificationScale
        self.maskShape = maskShape
        self.rectAspectRatio = rectAspectRatio
    }

    /**
     Updates the mask size based on the space available for cropping.
     The mask is not limited by the size of the displayed image: a very wide or very tall image
     is scaled up until it covers the mask instead of shrinking the mask (see `calculateMagnificationGestureMaxValues`).
     - Parameter size: The size of the crop area.
     */
    private func updateMaskSize(for size: CGSize) {
        let availableWidth = max(1, size.width - Self.maskMargin * 2)
        let availableHeight = max(1, size.height - Self.maskMargin * 2)
        switch maskShape {
        case .circle, .square:
            let diameter = min(maskRadius * 2, availableWidth, availableHeight)
            maskSize = CGSize(width: diameter, height: diameter)
        case .rectangle:
            let maxWidth = min(availableWidth, maskRadius * 2)
            let maxHeight = min(availableHeight, maskRadius * 2)
            if maxWidth / maxHeight > rectAspectRatio {
                maskSize = CGSize(width: maxHeight * rectAspectRatio, height: maxHeight)
            } else {
                maskSize = CGSize(width: maxWidth, height: maxWidth / rectAspectRatio)
            }
        }
    }

    /**
     Updates the image and mask dimensions for a new crop area size: on first layout, on rotation,
     when a foldable device folds or unfolds, or when an iPad window is resized.
     The part of the image that was inside the mask stays inside the mask.
     - Parameters:
       - containerSize: The size of the area the image and the mask are laid out in.
       - imageSize: The size of the image to crop (in points, orientation applied).
     */
    func updateLayout(containerSize: CGSize, imageSize: CGSize) {
        guard containerSize.width > 0, containerSize.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return }
        guard containerSize != self.containerSize || imageSizeInView == .zero else { return }

        // The region inside the mask before the change, relative to the displayed image
        // (center as a fraction of the image size from its center, width as a fraction of its width).
        let previousRegion: (centerX: CGFloat, centerY: CGFloat, width: CGFloat)?
        if imageSizeInView.width > 0, imageSizeInView.height > 0, maskSize.width > 0, scale > 0 {
            let displayedWidth = imageSizeInView.width * scale
            let displayedHeight = imageSizeInView.height * scale
            previousRegion = (
                centerX: -offset.width / displayedWidth,
                centerY: -offset.height / displayedHeight,
                width: maskSize.width / displayedWidth
            )
        } else {
            previousRegion = nil
        }

        self.containerSize = containerSize
        imageSizeInView = Self.aspectFitSize(of: imageSize, in: containerSize)
        updateMaskSize(for: containerSize)

        let (minScale, maxScale) = calculateMagnificationGestureMaxValues()
        if let previousRegion, previousRegion.width > 0 {
            scale = min(max(maskSize.width / (previousRegion.width * imageSizeInView.width), minScale), maxScale)
            offset = CGSize(
                width: -previousRegion.centerX * imageSizeInView.width * scale,
                height: -previousRegion.centerY * imageSizeInView.height * scale
            )
        } else {
            scale = min(max(1, minScale), maxScale)
            offset = .zero
        }
        offset = clampedOffset(offset)
        lastScale = scale
        lastOffset = offset
    }

    static func aspectFitSize(of size: CGSize, in container: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let factor = min(container.width / size.width, container.height / size.height)
        return CGSize(width: size.width * factor, height: size.height * factor)
    }

    /**
     Calculates the maximum allowed offset for dragging the image.
     - Returns: A CGPoint representing the maximum x and y offsets.
     */
    func calculateDragGestureMax() -> CGPoint {
        let xLimit = max(0, ((imageSizeInView.width / 2) * scale) - (maskSize.width / 2))
        let yLimit = max(0, ((imageSizeInView.height / 2) * scale) - (maskSize.height / 2))
        return CGPoint(x: xLimit, y: yLimit)
    }

    /// The offset moved back inside the limits, so the mask never shows anything outside the image.
    func clampedOffset(_ offset: CGSize) -> CGSize {
        let maxOffset = calculateDragGestureMax()
        return CGSize(
            width: min(max(offset.width, -maxOffset.x), maxOffset.x),
            height: min(max(offset.height, -maxOffset.y), maxOffset.y)
        )
    }

    /**
     Calculates the minimum and maximum allowed scale values for image magnification.
     The minimum makes the image cover the mask. When that is already more than `maxMagnificationScale`
     (very wide or very tall images), the image can still be magnified `maxMagnificationScale` times from there.
     - Returns: A tuple containing the minimum and maximum scale values.
     */
    func calculateMagnificationGestureMaxValues() -> (CGFloat, CGFloat) {
        guard imageSizeInView.width > 0, imageSizeInView.height > 0 else { return (1, maxMagnificationScale) }
        let minScale = max(maskSize.width / imageSizeInView.width, maskSize.height / imageSizeInView.height)
        let maxScale = max(maxMagnificationScale, minScale * maxMagnificationScale)
        return (minScale, maxScale)
    }

    /**
     Crops the given image to a rectangle based on the current mask size and position.
     - Parameter image: The UIImage to crop.
     - Returns: A cropped UIImage, or nil if cropping fails.
     */
    func cropToRectangle(_ image: UIImage) -> UIImage? {
        cropToMaskBounds(image)
    }

    /**
     Crops the given image to a square based on the current mask size and position.
     - Parameter image: The UIImage to crop.
     - Returns: A cropped UIImage, or nil if cropping fails.
     */
    func cropToSquare(_ image: UIImage) -> UIImage? {
        cropToMaskBounds(image)
    }

    private func cropToMaskBounds(_ image: UIImage) -> UIImage? {
        guard let orientedImage = image.correctlyOriented else { return nil }

        let cropRect = calculateCropRect(orientedImage)
        let pixelScale = orientedImage.scale
        let pixelRect = CGRect(
            x: cropRect.origin.x * pixelScale,
            y: cropRect.origin.y * pixelScale,
            width: cropRect.width * pixelScale,
            height: cropRect.height * pixelScale
        ).integral

        guard let cgImage = orientedImage.cgImage,
              let result = cgImage.cropping(to: pixelRect) else {
            return nil
        }

        return UIImage(cgImage: result, scale: pixelScale, orientation: .up)
    }

    /**
     Crops the given image to a circle based on the current mask size and position.
     - Parameter image: The UIImage to crop.
     - Returns: A cropped UIImage, or nil if cropping fails.
     */
    func cropToCircle(_ image: UIImage) -> UIImage? {
        guard let orientedImage = image.correctlyOriented else { return nil }

        let cropRect = calculateCropRect(orientedImage)

        let imageRendererFormat = orientedImage.imageRendererFormat
        imageRendererFormat.opaque = false

        let circleCroppedImage = UIGraphicsImageRenderer(
            size: cropRect.size,
            format: imageRendererFormat).image { _ in
                let drawRect = CGRect(origin: .zero, size: cropRect.size)
                UIBezierPath(ovalIn: drawRect).addClip()
                let drawImageRect = CGRect(
                    origin: CGPoint(x: -cropRect.origin.x, y: -cropRect.origin.y),
                    size: orientedImage.size
                )
                orientedImage.draw(in: drawImageRect)
            }

        return circleCroppedImage
    }

    /**
     Rotates the given image by the specified angle.
     - Parameter image: The UIImage to rotate.
     - Parameter angle: The Angle to rotate the image by.
     - Returns: A rotated UIImage, or nil if rotation fails.
     */
    func rotate(_ image: UIImage, _ angle: Angle) -> UIImage? {
        guard let orientedImage = image.correctlyOriented,
              let cgImage = orientedImage.cgImage else { return nil }

        let ciImage = CIImage(cgImage: cgImage)

        guard let filter = CIFilter.straightenFilter(image: ciImage, radians: angle.radians),
              let output = filter.outputImage else { return nil }

        let context = CIContext()
        guard let result = context.createCGImage(output, from: output.extent) else { return nil }

        return UIImage(cgImage: result)
    }

    /**
     Calculates the rectangle to use for cropping the image based on the current mask size, scale, and offset.
     - Parameter orientedImage: The correctly oriented UIImage to calculate the crop rect for.
     - Returns: A CGRect representing the area to crop from the original image (in points of `orientedImage`).
     */
    func calculateCropRect(_ orientedImage: UIImage) -> CGRect {
        calculateCropRect(imageSize: orientedImage.size)
    }

    /// The crop rectangle for an image of `imageSize`. It is kept inside the image, so rounding can
    /// never make the result smaller than the mask or change its aspect ratio.
    func calculateCropRect(imageSize: CGSize) -> CGRect {
        guard imageSizeInView.width > 0, imageSizeInView.height > 0, scale > 0,
              maskSize.width > 0, maskSize.height > 0 else {
            return CGRect(origin: .zero, size: imageSize)
        }
        let factor = min(
            (imageSize.width / imageSizeInView.width),
            (imageSize.height / imageSizeInView.height)
        )
        let centerInOriginalImage = CGPoint(
            x: imageSize.width / 2,
            y: imageSize.height / 2
        )

        var cropSizeInOriginalImage = CGSize(
            width: (maskSize.width * factor) / scale,
            height: (maskSize.height * factor) / scale
        )
        // Never larger than the image (keeping the mask's aspect ratio).
        let shrink = min(
            1,
            imageSize.width / cropSizeInOriginalImage.width,
            imageSize.height / cropSizeInOriginalImage.height
        )
        cropSizeInOriginalImage = CGSize(
            width: cropSizeInOriginalImage.width * shrink,
            height: cropSizeInOriginalImage.height * shrink
        )

        let offsetX = offset.width * factor / scale
        let offsetY = offset.height * factor / scale

        let cropRectX = (centerInOriginalImage.x - cropSizeInOriginalImage.width / 2) - offsetX
        let cropRectY = (centerInOriginalImage.y - cropSizeInOriginalImage.height / 2) - offsetY

        return CGRect(
            origin: CGPoint(
                x: min(max(cropRectX, 0), imageSize.width - cropSizeInOriginalImage.width),
                y: min(max(cropRectY, 0), imageSize.height - cropSizeInOriginalImage.height)
            ),
            size: cropSizeInOriginalImage
        )
    }
}

private extension UIImage {
    /**
     A UIImage instance with corrected orientation.
     If the instance's orientation is already `.up`, it simply returns the original.
     - Returns: An optional UIImage that represents the correctly oriented image.
     */
    var correctlyOriented: UIImage? {
        if imageOrientation == .up { return self }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

private extension CIFilter {
    /**
     Creates the straighten filter.
     - Parameters:
     - inputImage: The CIImage to use as an input image
     - radians: An angle in radians
     - Returns: A generated CIFilter.
     */
    static func straightenFilter(image: CIImage, radians: Double) -> CIFilter? {
        let angle: Double = radians != 0 ? -radians : 0
        guard let filter = CIFilter(name: "CIStraightenFilter") else {
            return nil
        }
        filter.setDefaults()
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(angle, forKey: kCIInputAngleKey)
        return filter
    }
}
