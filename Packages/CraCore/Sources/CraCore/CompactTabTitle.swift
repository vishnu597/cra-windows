import Foundation

/// A local, extractive answer for ResponsiveTitleBoard when a system language
/// model is unavailable. Prefer the subject of a compound title. If the subject
/// is still too long, retain both ends and mark the omission. Never generate
/// new words, edit a tab's saved title or ask a service about the user's pages.
public enum CompactTabTitle {
    public static func answer(for key: ResponsiveTitle.Key, measure: (String) -> Double) -> String? {
        let width = Double(key.widthClass) * ResponsiveTitle.classWidth
        let title = key.title
        guard width > 0, title.utf8.count <= 2048,
              !title.contains(where: \.isNewline), measure(title) > width else { return nil }
        let clean = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        func fits(_ text: String) -> Bool {
            ResponsiveTitle.words(text) >= ResponsiveTitle.fewestWords && measure(text) <= width
        }
        if clean != title, fits(clean) { return clean }
        let separators = [" | ", " — ", " – ", " - ", " · ", " • ", " ｜ ", " :: "]
        var pieces = [clean]
        for separator in separators where clean.contains(separator) {
            pieces = pieces.flatMap { $0.components(separatedBy: separator) }
        }
        let first = pieces.first ?? clean
        var subject = first
        if pieces.count > 1 {
            // A short brand before the page name, e.g. "Docs | Install on Windows".
            // Keep leading counts, issue numbers and other changing status text.
            if ResponsiveTitle.words(first) == 1, first.allSatisfy(\.isLetter),
               ResponsiveTitle.words(pieces[1]) >= ResponsiveTitle.fewestWords {
                subject = pieces[1]
            }
            if fits(subject) { return subject }
        }
        let words = subject.split(separator: " ").map(String.init)
        guard words.count >= 3 || (words.count == 1 && ResponsiveTitle.words(subject) >= 4) else { return nil }
        // In scripts without inter-word spaces, split on grapheme boundaries.
        let compact = words.count == 1
        let units = compact ? subject.map(String.init) : words
        let gap = compact ? "" : " "
        func line(_ count: Int) -> String {
            let right = max(1, count / 3)
            return units.prefix(count - right).joined(separator: gap) + gap + "…" + gap + units.suffix(right).joined(separator: gap)
        }
        guard fits(line(2)) else { return nil }
        var low = 2, high = units.count - 1
        while low < high {
            let n = (low + high + 1) / 2
            if fits(line(n)) { low = n } else { high = n - 1 }
        }
        return line(low)
    }
}
