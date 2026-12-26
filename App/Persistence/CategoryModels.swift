import Foundation
import HabitCore
import SwiftData
import SwiftUI

/// A category the owner made for his tasks ("دينية"، "دراسية"...). A task points at it with `categoryID`.
@Model
final class CategoryRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    /// SF Symbol name.
    var symbol: String
    /// `PageAccent` raw value.
    var colorName: String
    var sortOrder: Int = 0
    var createdAt: Date

    init(id: UUID = UUID(), name: String, symbol: String, colorName: String, sortOrder: Int, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorName = colorName
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

@MainActor
enum CategoryActions {
    @discardableResult
    static func create(name: String, symbol: String, colorName: String, existing: [CategoryRecord], context: ModelContext) -> CategoryRecord {
        let order = (existing.map(\.sortOrder).max() ?? -1) + 1
        let record = CategoryRecord(name: name, symbol: symbol, colorName: colorName, sortOrder: order)
        context.insert(record)
        try? context.save()
        return record
    }

    /// Deletes a category. Its tasks stay and simply have no category.
    static func delete(_ category: CategoryRecord, tasks: [TaskRecord], context: ModelContext) {
        let id = category.id
        for task in tasks where task.categoryID == id { task.categoryID = nil }
        context.delete(category)
        try? context.save()
    }

    static func move(_ categories: [CategoryRecord], from source: IndexSet, to destination: Int, context: ModelContext) {
        var reordered = categories
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, category) in reordered.enumerated() { category.sortOrder = index }
        try? context.save()
    }
}
