import EventKit
import Foundation
import Observation

/// Keeps the household's grocery list and a list in Reminders the same, both ways.
///
/// Each reminder the sync makes carries a link to the grocery on the Norish web app
/// (`<server>/groceries?item=<id>`), which is how a reminder is known as a grocery's, also on
/// another device of the same iCloud account. A snapshot of the last pass is the common
/// ancestor that says which side changed: a reminder ticked in Reminders ticks the grocery, a
/// grocery ticked in Norish ticks the reminder, and a deletion on one side deletes on the other
/// only for a line the other side is known to have had. A reminder added in Reminders (or by
/// Siri) becomes a grocery. Names go one way, from Norish: its rename parses the text into
/// foods and can split a line, which a reminder's free text should not set off.
///
/// It runs while the app is open: on launch, on each change to the list, and on each change to
/// Reminders. In the background the system wakes the app now and then to run a pass
/// (`BackgroundRefresh`).
@Observable
final class RemindersSync {
    enum Status: Equatable {
        case off
        case denied
        case noList
        case syncing
        case synced(Date)
        case failed(String)
    }

    struct ListOption: Identifiable, Hashable {
        let id: String
        let title: String
        let source: String
    }

    private(set) var status = Status.off
    private(set) var lists: [ListOption] = []
    private(set) var listID: String? {
        didSet { defaults.set(listID, forKey: Keys.listID) }
    }
    private(set) var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }

    private let store = EKEventStore()
    private let groceries: GroceriesModel
    private let server: URL
    private let defaults = UserDefaults.standard
    private var running = false
    private var again = false
    private var pending: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    /// The newest sync, so a background wake-up reuses the open app's rather than starting a
    /// second one over the same list.
    private(set) static weak var current: RemindersSync?

    private enum Keys {
        static let enabled = "reminders.enabled"
        static let listID = "reminders.listID"
        static let snapshot = "reminders.snapshot"
    }

    init(groceries: GroceriesModel, server: URL) {
        self.groceries = groceries
        self.server = server
        isEnabled = defaults.bool(forKey: Keys.enabled)
        listID = defaults.string(forKey: Keys.listID)
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule() }
        }
        if isEnabled { schedule() }
        Self.current = self
    }

    var hasAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    /// The list chosen, by name.
    var listTitle: String? { listID.flatMap { store.calendar(withIdentifier: $0)?.title } }

    // MARK: Settings

    /// Asks for Reminders, then picks the list that looks like a shopping list unless one is chosen.
    func enable() async {
        do {
            guard try await store.requestFullAccessToReminders() else {
                status = .denied
                return
            }
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        store.refreshSourcesIfNecessary()
        loadLists()
        if listID == nil || listTitle == nil {
            listID = ReminderListMatcher.bestMatch(in: lists.map(\.title)).map { lists[$0].id }
        }
        isEnabled = true
        schedule()
    }

    func disable() {
        isEnabled = false
        pending?.cancel()
        status = .off
        BackgroundRefresh.cancel()
        // While off, either side may change freely; turning it on again starts afresh, merging
        // and deleting nothing, rather than reading what was tidied away meanwhile as deletions.
        Self.forgetSnapshots()
        lastSynced = nil
    }

    /// Drops every pass's snapshot (on turning sync off, and on signing out).
    static func forgetSnapshots(in defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Keys.snapshot + ".") {
            defaults.removeObject(forKey: key)
        }
    }

    func choose(_ id: String) {
        guard id != listID else { return }
        listID = id
        // A snapshot belongs to one list: another list starts afresh, merging and deleting nothing.
        snapshot = [:]
        schedule()
    }

    /// Makes a list for the groceries where new reminders go by default (iCloud, usually).
    func createList(named title: String) {
        let calendar = EKCalendar(for: .reminder, eventStore: store)
        calendar.title = title
        guard let source = store.defaultCalendarForNewReminders()?.source
            ?? store.sources.first(where: { $0.sourceType == .calDAV || $0.sourceType == .local }) else {
            status = .failed(String(localized: "Reminders has no account to make a list in."))
            return
        }
        calendar.source = source
        do {
            try store.saveCalendar(calendar, commit: true)
            loadLists()
            choose(calendar.calendarIdentifier)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func loadLists() {
        guard hasAccess else { return }
        // A list the app may not write to (a subscribed or read-only one) would never hold the
        // reminders a pass makes.
        lists = store.calendars(for: .reminder)
            .filter(\.allowsContentModifications)
            .map { ListOption(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: Sync

    /// Runs a pass soon. Changes that come close together (a burst of realtime events, the
    /// Reminders notification for our own save) share one pass.
    /// The list changed in Norish: a pass is due only if something a reminder shows changed
    /// (a row's version bump, say, changes nothing in Reminders).
    func groceriesChanged() {
        guard isEnabled, signature() != lastSynced else { return }
        schedule()
    }

    func schedule() {
        guard isEnabled else { return }
        // Only the wait is cancelled: a pass under way finishes, its requests with it, and runs again.
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            Task { await self.sync() }
        }
    }

    /// Reads the list again and runs a pass now, returning when it is done: for a background
    /// wake-up, which has only seconds.
    func refresh() async {
        guard isEnabled else { return }
        pending?.cancel()
        await groceries.load()
        await sync()
    }

    private func sync() async {
        if running {
            again = true
            return
        }
        running = true
        defer { running = false }
        repeat {
            again = false
            await pass()
        } while again && isEnabled
    }

    private func pass() async {
        guard hasAccess else {
            status = .denied
            return
        }
        guard let listID, let calendar = store.calendar(withIdentifier: listID) else {
            status = .noList
            return
        }
        // Never against a list that did not load: an empty one would read as everything deleted.
        guard groceries.state == .loaded else { return }
        status = .syncing
        let synced = signature()

        // A fetch that failed says nothing about the list: read as empty, it would delete every grocery.
        guard let reminders = await Self.reminders(in: calendar, from: store) else {
            status = .failed(String(localized: "Couldn't read the Reminders list."))
            return
        }
        var base = snapshot
        var next: [String: Snapshot] = [:]
        var mine: [String: EKReminder] = [:]
        var strangers: [EKReminder] = []
        var changed = false

        // Two devices that made a reminder for one grocery at once must keep the same one, or
        // each removes the other's and the grocery reads as deleted: order by an identifier the
        // reminder has on every device.
        let ordered = reminders.sorted { Self.stableID(of: $0) < Self.stableID(of: $1) }
        for reminder in ordered {
            if let id = groceryID(of: reminder) {
                if mine[id] == nil {
                    mine[id] = reminder
                } else {
                    try? store.remove(reminder, commit: false)
                    changed = true
                }
            } else if !reminder.isCompleted {
                strangers.append(reminder)
            }
        }

        var ticks: [(Grocery, Bool)] = []
        var deletions: [(grocery: Grocery, before: Snapshot)] = []
        for grocery in groceries.items {
            let text = Self.text(for: grocery, recipe: groceries.recipeName(for: grocery))
            let before = base.removeValue(forKey: grocery.id)
            guard let reminder = mine.removeValue(forKey: grocery.id) else {
                if let before {
                    // Deleted in Reminders.
                    deletions.append((grocery, before))
                } else {
                    let reminder = EKReminder(eventStore: store)
                    reminder.calendar = calendar
                    apply(text, to: reminder)
                    reminder.url = link(to: grocery.id)
                    reminder.isCompleted = grocery.isDone
                    // Only a reminder that was saved is recorded: one recorded but never made
                    // would read as deleted in Reminders on the next pass.
                    if (try? store.save(reminder, commit: false)) != nil {
                        changed = true
                        next[grocery.id] = Snapshot(text: text, isDone: grocery.isDone)
                    }
                }
                continue
            }

            var isDone = grocery.isDone
            if let before, reminder.isCompleted != before.isDone, grocery.isDone == before.isDone {
                // Ticked or unticked in Reminders.
                isDone = reminder.isCompleted
                ticks.append((grocery, isDone))
            } else if reminder.isCompleted != grocery.isDone {
                reminder.isCompleted = grocery.isDone
                changed = true
            }
            // Norish's text wins when it changed, or when the pair is new to this device.
            if before?.text != text, reminder.title != text.title || reminder.notes != text.notes {
                apply(text, to: reminder)
                changed = true
            }
            if reminder.hasChanges, (try? store.save(reminder, commit: false)) == nil {
                // Unrecorded, the pair is new to the next pass, which writes Norish's side again.
                continue
            }
            next[grocery.id] = Snapshot(text: text, isDone: isDone)
        }

        // Most of the open list gone from Reminders at once looks like a list that didn't sync
        // rather than one a person cleared by hand: leave those groceries be, and let the next
        // pass make their reminders again. Done lines may go (that is "clear completed").
        let openGone = deletions.filter { !$0.grocery.isDone }
        let openCount = groceries.items.lazy.filter { !$0.isDone }.count
        if openGone.count >= 3, openGone.count * 2 > openCount {
            deletions.removeAll { !$0.grocery.isDone }
        }

        // A reminder whose grocery is gone was deleted in Norish (or on another device).
        for reminder in mine.values {
            try? store.remove(reminder, commit: false)
            changed = true
        }

        do {
            if changed { try store.commit() }
        } catch {
            store.reset()
            status = .failed(error.localizedDescription)
            return
        }

        // Reminders added in Reminders become groceries, each then linked to its grocery.
        var imported = false
        for reminder in strangers {
            let title = reminder.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }
            guard let id = try? await groceries.create(named: title).first else { continue }
            reminder.url = link(to: id)
            try? store.save(reminder, commit: true)
            next[id] = Snapshot(text: Text(title: title, notes: reminder.notes), isDone: false)
            imported = true
        }

        // A tick the server refused stays unrecorded, so the next pass tries it again rather
        // than reading the unticked grocery as Norish's change and unticking the reminder.
        for (grocery, isDone) in ticks where !(await groceries.setDone(grocery, isDone)) {
            if let entry = next[grocery.id] { next[grocery.id] = Snapshot(text: entry.text, isDone: !isDone) }
        }
        // A deletion the server refused stays recorded, so the next pass tries it again rather
        // than making the reminder the person deleted again.
        if !deletions.isEmpty, !(await groceries.delete(deletions.map(\.grocery))) {
            for (grocery, before) in deletions { next[grocery.id] = before }
        }
        snapshot = next
        if imported { await groceries.load() }
        lastSynced = synced
        status = .synced(.now)
    }

    /// What reminders show of the list, to tell a change worth a pass from one that isn't.
    private var lastSynced: Int?

    private func signature() -> Int {
        var hasher = Hasher()
        for grocery in groceries.items {
            hasher.combine(grocery.id)
            hasher.combine(grocery.isDone)
            hasher.combine(Self.text(for: grocery, recipe: groceries.recipeName(for: grocery)).title)
            hasher.combine(groceries.recipeName(for: grocery))
        }
        return hasher.finalize()
    }

    /// The same on every device of the account (the CalDAV item's own id), where there is one.
    private static func stableID(of reminder: EKReminder) -> String {
        reminder.calendarItemExternalIdentifier ?? reminder.calendarItemIdentifier
    }

    // MARK: Pieces

    struct Text: Codable, Equatable {
        let title: String
        let notes: String?
    }

    private struct Snapshot: Codable {
        let text: Text
        let isDone: Bool
    }

    /// "Flour (200 g)", with the recipe it is for in the notes.
    static func text(for grocery: Grocery, recipe: String?) -> Text {
        let title = grocery.quantity.map { "\(grocery.displayName) (\($0))" } ?? grocery.displayName
        return Text(title: title, notes: recipe.map { String(localized: "For \($0)") })
    }

    private func apply(_ text: Text, to reminder: EKReminder) {
        reminder.title = text.title
        reminder.notes = text.notes
    }

    private func link(to id: String) -> URL? {
        var components = URLComponents(url: server.appending(path: "groceries"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "item", value: id)]
        return components?.url
    }

    /// The grocery a reminder was made for, if it links to one on this server.
    private func groceryID(of reminder: EKReminder) -> String? {
        guard let url = reminder.url, url.host() == server.host(), url.path().hasSuffix("/groceries"),
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "item" })?.value, !id.isEmpty else { return nil }
        return id
    }

    /// The last pass, per server and list.
    private var snapshot: [String: Snapshot] {
        get {
            guard let data = defaults.data(forKey: snapshotKey) else { return [:] }
            return (try? JSONDecoder().decode([String: Snapshot].self, from: data)) ?? [:]
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: snapshotKey)
        }
    }

    private var snapshotKey: String {
        "\(Keys.snapshot).\(server.host() ?? server.absoluteString).\(listID ?? "")"
    }

    /// Made on EventKit's own queue, so it must not belong to the main actor (the module's
    /// default): a main-actor initializer called there traps.
    private nonisolated struct Fetched: @unchecked Sendable { let reminders: [EKReminder] }

    /// The list's reminders, or nil when EventKit could not read them.
    private static func reminders(in calendar: EKCalendar, from store: EKEventStore) async -> [EKReminder]? {
        let predicate = store.predicateForReminders(in: [calendar])
        let fetched = await withCheckedContinuation { (continuation: CheckedContinuation<Fetched?, Never>) in
            store.fetchReminders(matching: predicate) { @Sendable reminders in
                continuation.resume(returning: reminders.map { Fetched(reminders: $0) })
            }
        }
        return fetched?.reminders
    }
}

/// Which Reminders list is the shopping list, by its name.
///
/// Reminders gives lists no kind an app can read (the Groceries list type is not in EventKit),
/// so the name is all there is: a list called one of the usual names in a handful of languages
/// wins, then one whose name has a shopping word in it.
nonisolated enum ReminderListMatcher {
    static let names: Set<String> = [
        "shopping list", "shopping", "groceries", "grocery list", "grocery", "groceries list", "grocery shopping",
        "norish",
        "einkaufsliste", "einkaufen", "einkauf",
        "nakupni seznam", "nakupy", "nakup", "nakupni list",
        "nakupny zoznam",
        "liste de courses", "courses",
        "lista de la compra", "la compra", "compra", "compras", "lista de compras",
        "lista della spesa", "spesa",
        "boodschappen", "boodschappenlijst",
        "inkopslista", "handleliste", "indkobsliste", "ostoslista",
        "lista zakupow", "zakupy",
        "bevasarlolista",
    ]

    static let stems = ["shop", "grocer", "einkauf", "nakup", "courses", "compra", "spesa", "boodschap", "zakup", "inkop"]

    /// The index of the list that is most likely the shopping list, if any looks like one.
    static func bestMatch(in titles: [String]) -> Int? {
        var best: (index: Int, score: Int)?
        for (index, title) in titles.enumerated() {
            let score = score(title)
            // The first of equals wins.
            if score > (best?.score ?? 0) { best = (index, score) }
        }
        return best?.index
    }

    static func score(_ title: String) -> Int {
        let name = normalize(title)
        if names.contains(name) { return 2 }
        if stems.contains(where: name.contains) { return 1 }
        return 0
    }

    /// Lower case, without accents, emoji or punctuation: "🛒 Nákupní seznam!" is "nakupni seznam".
    static func normalize(_ title: String) -> String {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        var letters = ""
        for scalar in folded.unicodeScalars {
            letters.unicodeScalars.append(CharacterSet.letters.contains(scalar) ? scalar : " ")
        }
        return letters.split(separator: " ").joined(separator: " ")
    }
}
