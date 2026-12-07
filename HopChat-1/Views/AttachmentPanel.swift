//
//  AttachmentPanel.swift
//  HopChat-1
//


import SwiftUI
import PhotosUI
import UIKit

struct AttachmentPanel: View {

    enum Page { case menu, photos }

    @Binding var page: Page
    /// Photos ticked in the inline grid, in the order they were ticked.
    @Binding var selection: [PhotosPickerItem]
    /// True while the ticked photos load; Send shows a spinner meanwhile.
    var isSending: Bool
    var onSendSelection: () -> Void
    /// The chat's bubble colours, so Send matches the composer's send button.
    var sendFill: Color
    var sendText: Color
    var onCamera: () -> Void
    var onAllPhotos: () -> Void

    /// Most photos that can go in one go.
    static let maxPhotos = 4

    private static let cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)

    var body: some View {
        Group {
            switch page {
            case .menu:
                menu
                    .transition(.blurReplace)
            case .photos:
                photos
                    .transition(.blurReplace)
            }
        }
        .glassPill(cornerRadius: 28)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: Menu

    private var menu: some View {
        VStack(alignment: .leading, spacing: 4) {
            if Self.cameraAvailable {
                row("Camera", icon: "camera", action: onCamera)
            }
            row("Photos", icon: "photo.on.rectangle") {
                withAnimation(.snappy) { page = .photos }
            }
        }
        .padding(10)
        .frame(width: 240, alignment: .leading)
    }

    private func row(_ title: LocalizedStringKey, icon: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body.weight(.medium))
                    .frame(width: 40, height: 40)
                    .background(.primary.opacity(0.08), in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Photos

    private var photos: some View {
        PhotosPicker(selection: $selection, maxSelectionCount: Self.maxPhotos,
                     selectionBehavior: .continuousAndOrdered, matching: .images,
                     preferredItemEncoding: .compatible, photoLibrary: .shared()) {
            Text("Choose photos")
        }
        .photosPickerStyle(.inline)
        .photosPickerDisabledCapabilities([.search, .collectionNavigation,
                                           .stagingArea, .selectionActions])
        .photosPickerAccessoryVisibility(.hidden, edges: .all)
        .frame(height: 340)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            HStack {
                Button {
                    selection = []
                    withAnimation(.snappy) { page = .menu }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .glassCircle()
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Back"))

                Spacer()

                if selection.isEmpty {
                    Button(action: onAllPhotos) {
                        Text("All Photos")
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .glassCapsule()
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onSendSelection) {
                        Label {
                            Text("Send \(selection.count)")
                        } icon: {
                            if isSending {
                                ProgressView().tint(sendText)
                            } else {
                                Image(systemName: "arrow.up")
                            }
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(sendText)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(sendFill, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(10)
            .animation(.snappy, value: selection.isEmpty)
        }
    }
}

// MARK: - Camera

/// The system camera, for one photo. Returns nil when the user cancels.
struct CameraPicker: UIViewControllerRepresentable {

    var onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}
