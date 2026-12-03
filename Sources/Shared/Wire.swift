import Foundation

// Typed payloads the app sends back over the socket and the CLI decodes. Both sides compile this file, so the shape
// lives in one place.

/// One answer box and what the user typed into it.
struct AnswerItem: Codable, Equatable {
    var path: String
    var id: String
    var question: String
    var text: String
    var sent: Bool
}

/// The highlight comments on one open document.
struct CommentDoc: Codable, Equatable {
    var path: String
    var notes: [Note]
    var submitted: Bool
}

/// The comments in one open git review.
struct ReviewDoc: Codable, Equatable {
    var path: String
    var branch: String
    var notes: [ReviewNote]
    var submitted: Bool
}
