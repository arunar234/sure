import SwiftUI
import WidgetKit

/// What the app last knew (widgetSnapshot in lib/v2/home_screen.dart). A widget
/// can't reach the server itself: that needs Tailscale and a sign-in.
struct Snapshot: Decodable {
  struct Due: Decodable, Hashable {
    let name: String
    let due: String
    let amount: Double?
  }

  let net_worth: Double
  let change: Double
  let period: String
  let hidden: Bool
  let updated_at: Double
  let line: [Double]
  let upcoming: [Due]

  static func load() -> Snapshot? {
    guard let json = UserDefaults(suiteName: "group.com.arun.auditor.mobile")?.string(forKey: "snapshot") else { return nil }
    return try? JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
  }

  static let sample = Snapshot(
    net_worth: 125_400, change: 2_300, period: "1M", hidden: false, updated_at: Date.now.timeIntervalSince1970,
    line: [118, 119, 118.5, 120, 121, 120.4, 122, 123.1, 122.6, 124, 125.4],
    upcoming: [Due(name: "Credit card", due: "2027-01-02", amount: 340), Due(name: "Phone", due: "2027-01-05", amount: 85)]
  )
}

struct Entry: TimelineEntry {
  let date: Date
  let snapshot: Snapshot?
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .sample) }

  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    completion(Entry(date: .now, snapshot: Snapshot.load() ?? (context.isPreview ? .sample : nil)))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    // The app reloads this when it has something new. Midnight only moves
    // "in 3 days" along.
    let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400))
    completion(Timeline(entries: [Entry(date: .now, snapshot: Snapshot.load())], policy: .after(midnight)))
  }
}

private let teal = Color(red: 0.18, green: 0.83, blue: 0.75)

private func money(_ value: Double, hidden: Bool) -> String {
  hidden ? "••••" : value.formatted(.currency(code: "USD").precision(.fractionLength(0)))
}

struct Line: Shape {
  let values: [Double]

  func path(in rect: CGRect) -> Path {
    guard values.count > 1, let low = values.min(), let high = values.max() else { return Path() }
    let span = max(high - low, 0.0001)
    return Path { path in
      for (i, value) in values.enumerated() {
        let point = CGPoint(x: rect.width * CGFloat(i) / CGFloat(values.count - 1), y: rect.height * (1 - CGFloat((value - low) / span)))
        i == 0 ? path.move(to: point) : path.addLine(to: point)
      }
    }
  }
}

struct Worth: View {
  let snapshot: Snapshot

  var body: some View {
    let up = snapshot.change >= 0
    VStack(alignment: .leading, spacing: 2) {
      Text("Net worth").font(.caption).foregroundStyle(.secondary)
      Text(money(snapshot.net_worth, hidden: snapshot.hidden))
        .font(.title2.weight(.bold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).privacySensitive()
      Text("\(up ? "▲" : "▼") \(money(abs(snapshot.change), hidden: snapshot.hidden)) \(snapshot.period)")
        .font(.caption.weight(.medium)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
        .foregroundStyle(up ? Color.green : Color.red).privacySensitive()
      Line(values: snapshot.line)
        .stroke(teal, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .padding(.vertical, 4).accessibilityHidden(true)
      Text(updated).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }
  }

  private var updated: String {
    let date = Date(timeIntervalSince1970: snapshot.updated_at)
    return "As of " + (Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month().day()))
  }
}

struct Upcoming: View {
  let snapshot: Snapshot
  let today: Date

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Coming up").font(.caption).foregroundStyle(.secondary)
      ForEach(rows, id: \.item) { row in
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 0) {
            Text(row.item.name).font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            Text(row.when).font(.caption2).foregroundStyle(row.days <= 3 ? Color.orange : .secondary)
          }
          Spacer(minLength: 4)
          if let amount = row.item.amount {
            Text(money(amount, hidden: snapshot.hidden)).font(.caption).monospacedDigit().privacySensitive()
          }
        }
      }
      if rows.isEmpty { Text("Nothing due soon").font(.caption) }
      Spacer(minLength: 0)
    }
  }

  private var rows: [(item: Snapshot.Due, when: String, days: Int)] {
    let calendar = Calendar.current
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.dateFormat = "yyyy-MM-dd"
    return snapshot.upcoming.compactMap { item in
      guard let due = parser.date(from: item.due) else { return nil }
      let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: due).day ?? 0
      // Paid or not, the app hasn't said since; don't call it late.
      guard days >= 0 else { return nil }
      return (item, days == 0 ? "Today" : days == 1 ? "Tomorrow" : "In \(days) days", days)
    }
  }
}

struct AuditorWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: Entry

  var body: some View {
    Group {
      if let snapshot = entry.snapshot {
        switch family {
        case .accessoryRectangular:
          VStack(alignment: .leading) {
            Text("Net worth").font(.caption2)
            Text(money(snapshot.net_worth, hidden: snapshot.hidden)).font(.headline).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
            Text("\(snapshot.change >= 0 ? "▲" : "▼") \(money(abs(snapshot.change), hidden: snapshot.hidden)) \(snapshot.period)").font(.caption2).lineLimit(1)
          }
          .privacySensitive()
          .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
          HStack(spacing: 16) {
            Worth(snapshot: snapshot).frame(maxWidth: .infinity, alignment: .leading)
            Upcoming(snapshot: snapshot, today: entry.date).frame(maxWidth: .infinity, alignment: .leading)
          }
        default:
          Worth(snapshot: snapshot)
        }
      } else {
        Text("Open Auditor to fill this in").font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
      }
    }
    .containerBackground(.background, for: .widget)
  }
}

@main
struct AuditorWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "AuditorWidget", provider: Provider()) { AuditorWidgetView(entry: $0) }
      .configurationDisplayName("Net worth")
      .description("Your net worth, how it moved, and what is due.")
      .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
  }
}
