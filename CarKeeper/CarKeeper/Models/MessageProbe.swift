import Foundation

struct MessageProbe: Identifiable {
    var id: String { title }
    let title: String
    let url: String
    let status: Int?
    let bytes: Int
    let keys: [String]
    let declared: Int?
    let pages: Int?
    let parsed: Int
    let newest: String?
    let oldest: String?
    let note: String
}
