import Testing
@testable import Norish

struct RemindersTests {
    @Test func picksTheShoppingList() {
        #expect(ReminderListMatcher.bestMatch(in: ["Reminders", "Shopping list", "Work"]) == 1)
        #expect(ReminderListMatcher.bestMatch(in: ["Work", "🛒 Nákupní seznam"]) == 1)
        #expect(ReminderListMatcher.bestMatch(in: ["Einkaufsliste"]) == 0)
    }

    @Test func prefersAnExactNameOverAStem() {
        #expect(ReminderListMatcher.bestMatch(in: ["Shop ideas", "Groceries"]) == 1)
        #expect(ReminderListMatcher.bestMatch(in: ["Shop ideas", "Todo"]) == 0)
    }

    @Test func findsNothingInOtherLists() {
        #expect(ReminderListMatcher.bestMatch(in: ["Reminders", "Work", "Family"]) == nil)
        #expect(ReminderListMatcher.bestMatch(in: []) == nil)
    }

    @Test func normalizes() {
        #expect(ReminderListMatcher.normalize("  Liste de Courses! ") == "liste de courses")
    }
}
