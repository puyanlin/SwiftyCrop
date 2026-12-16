import SwiftUI
import PhotosUI

struct CropView: View {
  @Environment(\.dismiss) private var dismiss
  @StateObject private var viewModel: CropViewModel

  @State private var isCropping: Bool = false
  // Reset when a gesture ends *or is cancelled* (onEnded is not called on cancellation),
  // so the next gesture never starts from a stale scale or offset.
  @GestureState private var isDragging = false
  @GestureState private var isMagnifying = false

  private let image: UIImage
  private let maskShape: MaskShape
  private let configuration: SwiftyCropConfiguration
  private let onCancel: (() -> Void)?
  private let onComplete: (UIImage?) -> Void
  private let localizableTableName: String

  init(
    image: UIImage,
    maskShape: MaskShape,
    configuration: SwiftyCropConfiguration,
    onCancel: (() -> Void)? = nil,
    onComplete: @escaping (UIImage?) -> Void
  ) {
    self.image = image
    self.maskShape = maskShape
    self.configuration = configuration
    self.onCancel = onCancel
    self.onComplete = onComplete
    _viewModel = StateObject(
      wrappedValue: CropViewModel(
        maskRadius: configuration.maskRadius,
        maxMagnificationScale: configuration.maxMagnificationScale,
        maskShape: maskShape,
        rectAspectRatio: configuration.rectAspectRatio
      )
    )
    localizableTableName = "Localizable"
  }

  // MARK: - Body
  // The background fills the whole screen; the controls and the crop area stay inside the safe area,
  // so they never end up under the status bar, the Dynamic Island, the home indicator or a vertical bar.
  // Callers don't need `.ignoresSafeArea()` for a full-screen background.
  var body: some View {
    ZStack {
      configuration.colors.background
        .ignoresSafeArea()
#if compiler(>=6.2) // Use this to prevent compiling of unavailable iOS 26 APIs
      if configuration.usesLiquidGlassDesign,
         #available(iOS 26, visionOS 26.0, *) {
        buildLiquidGlassBody(configuration: configuration)
      } else {
        buildLegacyBody(configuration: configuration)
      }
#else
      buildLegacyBody(configuration: configuration)
#endif
    }
  }

  @available(iOS 26, visionOS 26.0, *)
  private func buildLiquidGlassBody(configuration: SwiftyCropConfiguration) -> some View {
    ZStack {
      VStack(spacing: 0) {
        ToolbarView(
          viewModel: viewModel,
          configuration: configuration,
          dismiss: {
            onCancel?()
            dismiss()
          }
        ) {
          await MainActor.run {
            isCropping = true
          }
          let result = cropImage()
          await MainActor.run {
            onComplete(result)
            dismiss()
            isCropping = false
          }
        }
        .padding(.top, 8)
        .padding(.horizontal, 20)
        .zIndex(1)

        cropImageView
      }

      if isCropping {
        ProgressLayer(configuration: configuration, localizableTableName: localizableTableName)
      }
    }
  }

  private func buildLegacyBody(configuration: SwiftyCropConfiguration) -> some View {
    ZStack {
      VStack(spacing: 0) {
        Legacy_InteractionInstructionsView(configuration: configuration, localizableTableName: localizableTableName)
          .multilineTextAlignment(.center)
          .padding(.top, 12)
          .padding(.horizontal, 20)
          .zIndex(1)

        if configuration.rotateImageWithButtons {
          Legacy_RotateButtonsView(viewModel: viewModel, configuration: configuration)
            .zIndex(1)
        }

        cropImageView

        Legacy_ButtonsView(
          configuration: configuration,
          localizableTableName: localizableTableName,
          dismiss: {
            onCancel?()
            dismiss()
          }
        ) {
          await MainActor.run {
            isCropping = true
          }
          let result = cropImage()
          await MainActor.run {
            onComplete(result)
            dismiss()
            isCropping = false
          }
        }
        .zIndex(1)
      }

      if isCropping {
        Legacy_ProgressLayer(configuration: configuration, localizableTableName: localizableTableName)
      }
    }
  }

  // MARK: - Gestures
  private var magnificationGesture: some Gesture {
    MagnificationGesture()
      .updating($isMagnifying) { _, state, _ in
        state = true
      }
      .onChanged { value in
        let sensitivity: CGFloat = 0.1 * configuration.zoomSensitivity
        let scaledValue = (value.magnitude - 1) * sensitivity + 1

        let maxScaleValues = viewModel.calculateMagnificationGestureMaxValues()
        viewModel.scale = min(max(scaledValue * viewModel.lastScale, maxScaleValues.0), maxScaleValues.1)

        updateOffset()
      }
      .onEnded { _ in
        viewModel.lastScale = viewModel.scale
        viewModel.lastOffset = viewModel.offset
      }
  }

  private var dragGesture: some Gesture {
    DragGesture()
      .updating($isDragging) { _, state, _ in
        state = true
      }
      .onChanged { value in
        viewModel.offset = viewModel.clampedOffset(
          CGSize(
            width: value.translation.width + viewModel.lastOffset.width,
            height: value.translation.height + viewModel.lastOffset.height
          )
        )
      }
      .onEnded { _ in
        viewModel.lastOffset = viewModel.offset
      }
  }

  private var rotationGesture: some Gesture {
    RotationGesture()
      .onChanged { value in
        viewModel.angle = viewModel.lastAngle + value
      }
      .onEnded { _ in
        viewModel.lastAngle = viewModel.angle
      }
  }

  // MARK: - UI Components
  /// The image and the mask. Its size is measured, so the mask and the limits for zooming and dragging
  /// follow rotation, folding and window resizing instead of keeping the size from the first layout.
  private var cropImageView: some View {
    ZStack {
      Image(uiImage: image)
        .resizable()
        .scaledToFit()
        .frame(width: viewModel.imageSizeInView.width, height: viewModel.imageSizeInView.height)
        .rotationEffect(viewModel.angle)
        .scaleEffect(viewModel.scale)
        .offset(viewModel.offset)
        .opacity(0.5)

      Image(uiImage: image)
        .resizable()
        .scaledToFit()
        .frame(width: viewModel.imageSizeInView.width, height: viewModel.imageSizeInView.height)
        .rotationEffect(viewModel.angle)
        .scaleEffect(viewModel.scale)
        .offset(viewModel.offset)
        .mask(
          MaskShapeView(maskShape: maskShape)
            .frame(width: viewModel.maskSize.width, height: viewModel.maskSize.height)
        )
    }
    // minWidth/minHeight 0: the area takes the space it is given, not the size of the image inside it.
    // Without them the area could never get smaller than the image laid out for the previous size,
    // so after rotating or folding it pushed the instructions and the buttons off the screen.
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    .contentShape(Rectangle())
    .clipped()
    .onGeometryChange(for: CGSize.self) { proxy in
      proxy.size
    } action: { newSize in
      viewModel.updateLayout(containerSize: newSize, imageSize: image.size)
    }
    .simultaneousGesture(magnificationGesture)
    .simultaneousGesture(dragGesture)
    .simultaneousGesture(configuration.rotateImage ? rotationGesture : nil)
    .onChange(of: isDragging) { dragging in
      if !dragging { viewModel.lastOffset = viewModel.offset }
    }
    .onChange(of: isMagnifying) { magnifying in
      if !magnifying {
        viewModel.lastScale = viewModel.scale
        viewModel.lastOffset = viewModel.offset
      }
    }
  }

  // MARK: - Helpers
  private func updateOffset() {
    viewModel.offset = viewModel.clampedOffset(viewModel.offset)
    viewModel.lastOffset = viewModel.offset
  }

  private func cropImage() -> UIImage? {
    var editedImage: UIImage = image
    if configuration.rotateImage || configuration.rotateImageWithButtons {
      if let rotatedImage: UIImage = viewModel.rotate(
        editedImage,
        viewModel.lastAngle
      ) {
        editedImage = rotatedImage
      }
    }
    if configuration.cropImageCircular && maskShape == .circle {
      return viewModel.cropToCircle(editedImage)
    } else if maskShape == .rectangle {
      return viewModel.cropToRectangle(editedImage)
    } else {
      return viewModel.cropToSquare(editedImage)
    }
  }

  // MARK: - Mask Shape View
  private struct MaskShapeView: View {
    let maskShape: MaskShape

    var body: some View {
      Group {
        switch maskShape {
        case .circle:
          Circle()
        case .square, .rectangle:
          Rectangle()
        }
      }
    }
  }
}
