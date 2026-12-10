//
//  MediaStore.swift
//  HopChat-1
//
//  Images and avatars live as individual protected files, never inside the JSON
//  thread files. Avatars are named by SHA-256 of the phone so no phone number
//  ever appears in a filename.
//

import Foundation
import CryptoKit
import ImageIO
import CoreGraphics
import os


/// A photo's upright size in pixels, read from its header only (no decode).
nonisolated enum ImagePixelSize {
    static func of(_ data: Data) -> CGSize? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(read)
    }

    static func of(fileAt url: URL) -> CGSize? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(read)
    }

    private static func read(_ source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0
        else { return nil }
        // EXIF orientations 5–8 are rotated a quarter turn.
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}

nonisolated struct MediaStore: Sendable {

    let mediaDirectory: URL
    let avatarsDirectory: URL

    private var fm: FileManager { .default }

    init(root: URL) {
        self.mediaDirectory = root.appendingPathComponent("media", isDirectory: true)
        self.avatarsDirectory = root.appendingPathComponent("avatars", isDirectory: true)
    }

    // MARK: - Hashing

    static func sha256Hex(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Directories

    func ensureDirectories() {
        for dir in [mediaDirectory, avatarsDirectory] {
            guard !fm.fileExists(atPath: dir.path) else { continue }
            do {
                try fm.createDirectory(at: dir,
                                       withIntermediateDirectories: true,
                                       attributes: StorageProtection.directoryAttributes)
            } catch {
                Log.store.error("could not create media directory: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: - Message images

    /// Writes `data` as `media/<id>.jpg` and returns the filename.
    @discardableResult
    func saveImage(_ data: Data, id: String) throws -> String {
        ensureDirectories()
        let filename = "\(id).jpg"
        try data.write(to: mediaDirectory.appendingPathComponent(filename),
                       options: StorageProtection.writingOptions)
        return filename
    }

    func imageURL(_ filename: String) -> URL {
        mediaDirectory.appendingPathComponent(filename)
    }

    func deleteImage(_ filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        try? fm.removeItem(at: imageURL(filename))
    }

    @discardableResult
    func saveAudio(_ data: Data, id: String) throws -> String {
        ensureDirectories()
        let filename = "\(Self.sha256Hex(id)).m4a"
        try data.write(to: mediaDirectory.appendingPathComponent(filename),
                       options: StorageProtection.writingOptions)
        return filename
    }

    func audioURL(_ filename: String) -> URL {
        mediaDirectory.appendingPathComponent(filename)
    }

    func deleteAudio(_ filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        do {
            try fm.removeItem(at: audioURL(filename))
        } catch {
            Log.store.error("Could not delete audio: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Avatars

    /// Writes an avatar JPEG named by SHA-256 of the phone; returns the filename.
    @discardableResult
    func saveAvatar(_ data: Data, phone: String) throws -> String {
        ensureDirectories()
        let filename = "\(MediaStore.sha256Hex(phone).prefix(16))-\(MediaStore.sha256Hex(data.base64EncodedString()).prefix(8)).jpg"
        try data.write(to: avatarsDirectory.appendingPathComponent(filename),
                       options: StorageProtection.writingOptions)
        return filename
    }

    func avatarURL(_ filename: String) -> URL {
        avatarsDirectory.appendingPathComponent(filename)
    }

    func deleteAvatar(_ filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        try? fm.removeItem(at: avatarURL(filename))
    }
}
