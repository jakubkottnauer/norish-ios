import Foundation

/// A named collection of recipes, shared the way recipes are.
nonisolated struct Cookbook: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let version: Int
    /// A cover the owner uploaded; otherwise `coverImages` make a mosaic.
    let image: String?
    let memberCount: Int
    let coverImages: [String]
    let totalMinutes: Int?
}
