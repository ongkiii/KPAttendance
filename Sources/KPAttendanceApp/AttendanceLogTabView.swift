import SwiftUI
import KPAttendanceCore

struct AttendanceLogTabView: View {
    @Bindable var store: AttendanceStore

    enum FilterKind: String, CaseIterable, Identifiable {
        case all = "All"
        case workdays = "Workdays"
        case met = "Target Met"
        case short = "Short / Deficit"
        case issues = "Absent / Partial"
        case offDays = "Off Days"

        var id: String { rawValue }
    }

    @State private var filter: FilterKind = .all
    @State private var searchText: String = ""

    private var filteredDays: [AttendanceDay] {
        store.activeDays.filter { day in
            let matchesFilter: Bool = {
                switch filter {
                case .all:
                    return true
                case .workdays:
                    return day.status.isWorkdayStatus
                case .met:
                    return day.inDate != nil && day.meetsTarget(policy: store.policy, mode: store.mode(for: day), at: store.now)
                case .short:
                    return day.inDate != nil && !day.meetsTarget(policy: store.policy, mode: store.mode(for: day), at: store.now)
                case .issues:
                    return day.status == .absent || day.status == .partial
                case .offDays:
                    return day.status == .sunday || day.status == .holiday
                }
            }()

            guard matchesFilter else { return false }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return true }
            return day.dateString.lowercased().contains(query)
                || TimeFormatting.fullDate(day.date).lowercased().contains(query)
                || day.status.label.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterHeader
            Divider()

            if filteredDays.isEmpty {
                ContentUnavailableView(
                    "No Matching Entries",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("Try switching the filter or selecting another month.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                tableHeader
                Divider()
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredDays) { day in
                            DaySummaryRow(
                                day: day,
                                policy: store.policy,
                                mode: store.mode(for: day),
                                now: store.now,
                                onSelectMode: { newMode in
                                    store.setMode(newMode, for: day)
                                }
                            )
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private var filterHeader: some View {
        HStack(spacing: 12) {
            Picker("Filter", selection: $filter) {
                ForEach(FilterKind.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search date or status…", text: $searchText)
                    .textFieldStyle(.plain)
                    .frame(width: 170)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var tableHeader: some View {
        HStack(spacing: 12) {
            Text("Date")
                .frame(width: 96, alignment: .leading)
            Text("In  →  Out")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Required")
                .frame(width: 74, alignment: .trailing)
            Text("Worked")
                .frame(width: 76, alignment: .trailing)
            Text("Balance")
                .frame(width: 70, alignment: .trailing)
            Text("Status")
                .frame(width: 80, alignment: .trailing)
            Spacer().frame(width: 24)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.02))
    }
}
