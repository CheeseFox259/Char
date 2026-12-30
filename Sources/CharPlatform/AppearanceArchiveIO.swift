import CharCore
import Foundation

/// Safe directory and ZIP archive staging for zero-compile `.charpet` and `.charpreset` packages.
/// Delegates archive validation and extraction to `PackageArchiveIO` and translates errors into `PetSkinError`.
public enum AppearanceArchiveIO {
    public static func withPreparedRoot<T>(
        at source: URL,
        maxBytes: Int,
        maxEntries: Int,
        markerFile: String,
        body: (URL) throws -> T
    ) throws -> T {
        do {
            return try PackageArchiveIO.withPreparedRoot(
                at: source,
                maxBytes: maxBytes,
                maxEntries: maxEntries,
                markerFile: markerFile,
                body: body
            )
        } catch let error as PackageArchiveError {
            throw PetSkinError.invalid(error.reason)
        }
    }

    public static func createZip(from directory: URL, to destinationZip: URL) throws {
        do {
            try PackageArchiveIO.createZip(from: directory, to: destinationZip)
        } catch let error as PackageArchiveError {
            throw PetSkinError.invalid(error.reason)
        }
    }
}
