import Foundation

public enum HolidayKind: String, Codable, CaseIterable, Sendable {
    /// Guaranteed national/state gazetted public holidays (non-removable).
    case gazetted = "gazetted"
    /// Academic calendar break or UP restricted holiday (not guaranteed; toggleable).
    case campusOrRestricted = "campusOrRestricted"
    /// User-added custom or local DM holiday (editable/removable).
    case custom = "custom"

    public var label: String {
        switch self {
        case .gazetted: return "Gazetted"
        case .campusOrRestricted: return "Campus / Restricted"
        case .custom: return "Custom"
        }
    }

    public var isGuaranteed: Bool {
        self == .gazetted
    }
}

public struct HolidayEntry: Identifiable, Codable, Equatable, Sendable {
    /// Normalized `dd-MM-yyyy` date string in IST.
    public var id: String { dateString }
    public let dateString: String
    public let name: String
    public let kind: HolidayKind
    public var isEnabled: Bool

    public init(dateString: String, name: String, kind: HolidayKind, isEnabled: Bool) {
        self.dateString = dateString
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
    }
}

/// Built-in 2026-2027 holiday seed data combining:
/// 1) Attached List of Public Holidays 2026 (Gazetted) & Restricted Holidays 2026 (UP)
/// 2) Christ (Deemed to be University) Delhi NCR Campus Academic Calendar 2026-2027
/// 3) Uttar Pradesh 2027 Gazetted Holidays
public enum HolidayCatalog {
    public static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "dd-MM-yyyy"
        return f
    }()

    /// Dates in 2026-2027 where a 3rd Saturday is explicitly marked as a Working Day
    /// in the official Christ University Delhi NCR Academic Calendar 2026-2027.
    public static let officialWorkingThirdSaturdays: Set<String> = [
        "20-03-2027" // Page 8 of Academic Calendar AY 2026-27: "20 (Sat) Working Day"
    ]

    public static func defaultEntries() -> [HolidayEntry] {
        var entries: [HolidayEntry] = []

        // MARK: - 2026 Gazetted Public Holidays (Attached PDF Page 1 & NCR Calendar)
        let public2026: [(String, String)] = [
            ("03-01-2026", "Hazrat Ali Jayanti"),
            ("26-01-2026", "Republic Day"),
            ("15-02-2026", "Maha Shivaratri"),
            ("02-03-2026", "Holika Dahan"),
            ("04-03-2026", "Holi"),
            ("21-03-2026", "Id-ul-Fitr"),
            ("26-03-2026", "Ram Navami"),
            ("31-03-2026", "Mahavir Jayanti"),
            ("03-04-2026", "Good Friday"),
            ("14-04-2026", "Dr. B.R. Ambedkar Jayanti"),
            ("01-05-2026", "Buddha Purnima"),
            ("27-05-2026", "Bakrid / Eid-Ul-Zuha"),
            ("26-06-2026", "Muharram"),
            ("15-08-2026", "Independence Day"),
            ("26-08-2026", "Eid-E-Milad / Barawafat"),
            ("28-08-2026", "Raksha Bandhan"),
            ("04-09-2026", "Janmashtami"),
            ("02-10-2026", "Mahatma Gandhi Jayanti"),
            ("19-10-2026", "Dusshera (Maha Ashtami)"),
            ("20-10-2026", "Dusshera (Maha Navami) / Vijayadashami"),
            ("08-11-2026", "Deepawali"),
            ("09-11-2026", "Govardhan Puja"),
            ("11-11-2026", "Bhai Dooj / Chitragupt Jayanti"),
            ("24-11-2026", "Guru Nanak Jayanti / Kartik Purnima"),
            ("25-12-2026", "Christmas Day")
        ]
        for (date, name) in public2026 {
            entries.append(HolidayEntry(dateString: date, name: name, kind: .gazetted, isEnabled: true))
        }

        // MARK: - 2027 Gazetted Public Holidays (UP Govt & NCR Academic Calendar 2026-2027)
        let public2027: [(String, String)] = [
            ("14-01-2027", "Makar Sankranti (UP)"),
            ("26-01-2027", "Republic Day"),
            ("20-02-2027", "Sant Ravidas Jayanti (UP)"),
            ("06-03-2027", "Maha Shivratri"),
            ("10-03-2027", "Id-ul-Fitr"),
            ("22-03-2027", "Holi"),
            ("26-03-2027", "Good Friday"),
            ("14-04-2027", "Dr. B.R. Ambedkar Jayanti"),
            ("15-04-2027", "Ram Navami"),
            ("19-04-2027", "Mahavir Jayanti"),
            ("27-04-2027", "Buddha Purnima"),
            ("17-05-2027", "Bakrid / Eid-Ul-Zuha"),
            ("15-06-2027", "Muharram (UP)"),
            ("15-08-2027", "Independence Day"),
            ("17-08-2027", "Raksha Bandhan"),
            ("02-10-2027", "Mahatma Gandhi Jayanti"),
            ("25-12-2027", "Christmas Day")
        ]
        for (date, name) in public2027 {
            entries.append(HolidayEntry(dateString: date, name: name, kind: .gazetted, isEnabled: true))
        }

        // MARK: - Academic Calendar Breaks & UP Restricted Holidays (Non-Guaranteed; OFF by default)
        let campusAndRestricted: [(String, String)] = [
            // Christmas Vacation / Winter Break (Academic Calendar p. 5: Dec 23 - Jan 2, excluding Dec 25 & Sundays)
            ("23-12-2026", "Winter Break / Chaudhary Charan Singh Jayanti"),
            ("24-12-2026", "Winter Break / Christmas Eve"),
            ("26-12-2026", "Christmas Vacation / Winter Break"),
            ("28-12-2026", "Christmas Vacation / Winter Break"),
            ("29-12-2026", "Christmas Vacation / Winter Break"),
            ("30-12-2026", "Christmas Vacation / Winter Break"),
            ("31-12-2026", "Christmas Vacation / Winter Break"),
            ("01-01-2027", "Christmas Vacation / New Year's Day"),
            ("02-01-2027", "Christmas Vacation / Winter Break"),

            // Other UP Restricted Holidays 2026 (Attached PDF Pages 2-3, non-overlapping with Public Holidays)
            ("16-11-2026", "Virangana Uda Devi Shahid Diwas (Restricted)"),
            ("16-12-2026", "Hazrat Khawaja Moinuddin Chishti Urs (Restricted)"),

            // Academic Calendar 2027 Non-Gazetted Campus Holidays (p. 9-10)
            ("27-03-2027", "Campus Holiday (Academic Calendar)"),
            ("24-05-2027", "Faculty Vacation (May 24 - Jun 13)"),
            ("25-05-2027", "Faculty Vacation"),
            ("26-05-2027", "Faculty Vacation"),
            ("27-05-2027", "Faculty Vacation")
        ]

        let existing = Set(entries.map(\.dateString))
        for (date, name) in campusAndRestricted where !existing.contains(date) {
            entries.append(HolidayEntry(dateString: date, name: name, kind: .campusOrRestricted, isEnabled: false))
        }

        return entries.sorted { lhs, rhs in
            let lDate = dateFormatter.date(from: lhs.dateString) ?? .distantFuture
            let rDate = dateFormatter.date(from: rhs.dateString) ?? .distantFuture
            return lDate < rDate
        }
    }
}
