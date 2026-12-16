import XCTest
import SwiftUI
@testable import SwiftyCrop

final class CropViewModelLayoutTests: XCTestCase {
  private func makeViewModel(
    maskShape: MaskShape = .circle,
    maskRadius: CGFloat = 130,
    maxMagnificationScale: CGFloat = 4
  ) -> CropViewModel {
    CropViewModel(
      maskRadius: maskRadius,
      maxMagnificationScale: maxMagnificationScale,
      maskShape: maskShape,
      rectAspectRatio: 4 / 3
    )
  }

  private func assertRect(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 0.5, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.minX, b.minX, accuracy: accuracy, "minX", file: file, line: line)
    XCTAssertEqual(a.minY, b.minY, accuracy: accuracy, "minY", file: file, line: line)
    XCTAssertEqual(a.width, b.width, accuracy: accuracy, "width", file: file, line: line)
    XCTAssertEqual(a.height, b.height, accuracy: accuracy, "height", file: file, line: line)
  }

  func testPortraitPhotoCropsTheCenteredMaskRegion() {
    let viewModel = makeViewModel()
    let imageSize = CGSize(width: 3000, height: 4000)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)

    XCTAssertEqual(viewModel.imageSizeInView.width, 390, accuracy: 0.01)
    XCTAssertEqual(viewModel.imageSizeInView.height, 520, accuracy: 0.01)
    XCTAssertEqual(viewModel.maskSize, CGSize(width: 260, height: 260))
    XCTAssertEqual(viewModel.scale, 1)

    // 260 pt of a 390 pt wide image = 2000 of 3000 px, centered.
    assertRect(viewModel.calculateCropRect(imageSize: imageSize), CGRect(x: 500, y: 1000, width: 2000, height: 2000))
  }

  func testVeryWideImageKeepsFullSizeMaskAndCoversIt() {
    let viewModel = makeViewModel()
    let imageSize = CGSize(width: 4000, height: 1000)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)

    // The mask is not shrunk to the 97.5 pt tall image any more…
    XCTAssertEqual(viewModel.maskSize, CGSize(width: 260, height: 260))
    // …the image starts scaled up so that it covers the mask.
    let (minScale, maxScale) = viewModel.calculateMagnificationGestureMaxValues()
    XCTAssertEqual(minScale, 260 / 97.5, accuracy: 0.001)
    XCTAssertEqual(viewModel.scale, minScale, accuracy: 0.001)
    XCTAssertGreaterThan(maxScale, minScale)

    assertRect(viewModel.calculateCropRect(imageSize: imageSize), CGRect(x: 1500, y: 0, width: 1000, height: 1000))
  }

  func testVeryTallImageKeepsFullSizeMask() {
    let viewModel = makeViewModel(maskShape: .square)
    let imageSize = CGSize(width: 600, height: 6000)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)

    XCTAssertEqual(viewModel.maskSize, CGSize(width: 260, height: 260))
    let cropRect = viewModel.calculateCropRect(imageSize: imageSize)
    XCTAssertEqual(cropRect.width, 600, accuracy: 0.5)
    XCTAssertEqual(cropRect.height, 600, accuracy: 0.5)
    XCTAssertEqual(cropRect.midY, 3000, accuracy: 0.5)
  }

  func testMaskFitsSmallContainers() {
    let viewModel = makeViewModel()
    // e.g. a folded foldable in landscape: little height left between the instructions and the buttons
    viewModel.updateLayout(containerSize: CGSize(width: 560, height: 230), imageSize: CGSize(width: 1000, height: 1000))

    XCTAssertEqual(viewModel.maskSize.height, 230 - CropViewModel.maskMargin * 2, accuracy: 0.01)
    XCTAssertEqual(viewModel.maskSize.width, viewModel.maskSize.height)
  }

  func testContainerSizeChangeKeepsTheSameRegionInsideTheMask() {
    let viewModel = makeViewModel()
    let imageSize = CGSize(width: 3000, height: 4000)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)

    viewModel.scale = 2
    viewModel.offset = viewModel.clampedOffset(CGSize(width: 80, height: -120))
    viewModel.lastScale = viewModel.scale
    viewModel.lastOffset = viewModel.offset
    let before = viewModel.calculateCropRect(imageSize: imageSize)

    // rotate to landscape
    viewModel.updateLayout(containerSize: CGSize(width: 800, height: 300), imageSize: imageSize)
    assertRect(viewModel.calculateCropRect(imageSize: imageSize), before, accuracy: 1)

    // and back (e.g. unfold / fold)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)
    assertRect(viewModel.calculateCropRect(imageSize: imageSize), before, accuracy: 1)
  }

  func testOffsetIsClampedSoTheMaskStaysOnTheImage() {
    let viewModel = makeViewModel()
    let imageSize = CGSize(width: 3000, height: 4000)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)

    let clamped = viewModel.clampedOffset(CGSize(width: 10_000, height: -10_000))
    XCTAssertEqual(clamped.width, (390 - 260) / 2, accuracy: 0.01)
    XCTAssertEqual(clamped.height, -(520 - 260) / 2, accuracy: 0.01)
  }

  func testCropRectNeverLeavesTheImage() {
    let viewModel = makeViewModel()
    let imageSize = CGSize(width: 3000, height: 4000)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: imageSize)
    // An offset outside the limits (e.g. set before a layout change) must not produce a rect outside the image.
    viewModel.offset = CGSize(width: 500, height: 500)

    let rect = viewModel.calculateCropRect(imageSize: imageSize)
    XCTAssertGreaterThanOrEqual(rect.minX, 0)
    XCTAssertGreaterThanOrEqual(rect.minY, 0)
    XCTAssertLessThanOrEqual(rect.maxX, imageSize.width + 0.001)
    XCTAssertLessThanOrEqual(rect.maxY, imageSize.height + 0.001)
    XCTAssertEqual(rect.width, rect.height, accuracy: 0.001)
  }

  func testRectangleMaskKeepsItsAspectRatio() {
    let viewModel = makeViewModel(maskShape: .rectangle)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: CGSize(width: 1200, height: 900))

    XCTAssertEqual(viewModel.maskSize.width / viewModel.maskSize.height, 4 / 3, accuracy: 0.001)
  }

  func testCroppedImageMatchesTheMaskRegion() throws {
    // A 400×200 image: left half red, right half blue.
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
      UIColor.blue.setFill()
      context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
    }
    let viewModel = makeViewModel(maskShape: .square)
    viewModel.updateLayout(containerSize: CGSize(width: 390, height: 600), imageSize: image.size)
    // Move the image all the way right: the mask shows its left (red) end.
    viewModel.offset = viewModel.clampedOffset(CGSize(width: 10_000, height: 0))

    let cropped = try XCTUnwrap(viewModel.cropToSquare(image))
    XCTAssertEqual(cropped.size.width, 200, accuracy: 1)
    XCTAssertEqual(cropped.size.height, 200, accuracy: 1)
    let cgImage = try XCTUnwrap(cropped.cgImage)
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = try XCTUnwrap(CGContext(
      data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(cgImage, in: CGRect(x: -100, y: -100, width: cgImage.width, height: cgImage.height))
    XCTAssertGreaterThan(pixel[0], 200, "expected red")
    XCTAssertLessThan(pixel[2], 50, "expected red")
  }
}
