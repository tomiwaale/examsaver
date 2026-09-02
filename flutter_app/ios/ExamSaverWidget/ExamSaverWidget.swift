// ExamSaverWidget — home screen widget: streak + a practice question.
//
// This file is NOT yet wired into an Xcode target. To finish Phase 4:
//   1. In Xcode: File > New > Target > Widget Extension, name it
//      "ExamSaverWidget", uncheck "Include Configuration Intent".
//   2. Delete the placeholder Swift file Xcode generates for that target and
//      add this file to it instead (or copy this file's contents in).
//   3. Give both the Runner target and the new ExamSaverWidget target the
//      "App Groups" capability, both pointing at
//      "group.com.examsaverapp.app.widget" (must match
//      HomeWidgetBridge._appGroupId in
//      lib/core/services/home_widget_bridge.dart). This requires a paid
//      Apple Developer account to register the group ID.
//   4. Confirm the widget extension's deployment target is >= 16.0 (Runner's
//      was already bumped from 13.0 to match WidgetKit's minimum).
//
// Kind string below ("ExamSaverWidget") must match the `iOSName` passed to
// HomeWidget.updateWidget(...) in HomeWidgetBridge.syncNow().

import SwiftUI
import WidgetKit

private let appGroupId = "group.com.examsaverapp.app.widget"

// Mirrors lib/core/theme/app_colors.dart — kept in sync by hand since a
// widget extension can't read the Flutter theme at runtime.
private enum WidgetColors {
  static let primary = Color(red: 0x2D / 255, green: 0x31 / 255, blue: 0x86 / 255)
  static let streakFire = Color(red: 0xFF / 255, green: 0x6B / 255, blue: 0x35 / 255)
  static let accent = Color(red: 0x00 / 255, green: 0xE5 / 255, blue: 0xCC / 255)
  static let background = Color(red: 0xF0 / 255, green: 0xF4 / 255, blue: 0xF8 / 255)
  static let textPrimary = Color(red: 0x1A / 255, green: 0x1D / 255, blue: 0x3D / 255)
}

// MARK: - Timeline entry

struct ExamSaverEntry: TimelineEntry {
  let date: Date
  let streak: Int
  let studiedToday: Bool
  let questionText: String?
  let materialId: String?
  let studySetId: String?

  /// examsaver://practice?setId=<materialId>&studySetId=<studySetId>
  var deepLinkURL: URL? {
    guard let materialId else { return nil }
    var components = URLComponents()
    components.scheme = "examsaver"
    components.host = "practice"
    var items = [URLQueryItem(name: "setId", value: materialId)]
    if let studySetId {
      items.append(URLQueryItem(name: "studySetId", value: studySetId))
    }
    components.queryItems = items
    return components.url
  }

  static let placeholder = ExamSaverEntry(
    date: Date(), streak: 0, studiedToday: false,
    questionText: "Loading…", materialId: nil, studySetId: nil)
}

// MARK: - Timeline provider

struct ExamSaverProvider: TimelineProvider {
  func placeholder(in context: Context) -> ExamSaverEntry {
    .placeholder
  }

  func getSnapshot(in context: Context, completion: @escaping (ExamSaverEntry) -> Void) {
    completion(readEntry())
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<ExamSaverEntry>) -> Void) {
    let entry = readEntry()
    // WidgetKit budgets refreshes system-wide (roughly tens per day); one
    // entry per computation plus a same-day fallback reload is enough — the
    // app itself calls WidgetCenter.shared.reloadTimelines whenever
    // HomeWidgetBridge.syncNow() writes fresh data, which is the real
    // "refresh on activity" path.
    let nextReload = Calendar.current.date(byAdding: .hour, value: 4, to: entry.date) ?? entry.date
    completion(Timeline(entries: [entry], policy: .after(nextReload)))
  }

  private func readEntry() -> ExamSaverEntry {
    let prefs = UserDefaults(suiteName: appGroupId)
    return ExamSaverEntry(
      date: Date(),
      streak: prefs?.integer(forKey: "widget_streak") ?? 0,
      studiedToday: prefs?.bool(forKey: "widget_studied_today") ?? false,
      questionText: prefs?.string(forKey: "widget_question_text"),
      materialId: prefs?.string(forKey: "widget_material_id"),
      studySetId: prefs?.string(forKey: "widget_question_set_id")
    )
  }
}

// MARK: - View

struct ExamSaverWidgetEntryView: View {
  @Environment(\.widgetFamily) private var family
  let entry: ExamSaverEntry

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      streakRow
      if family == .systemMedium {
        Text(entry.questionText ?? "Practice a quiz to see it here")
          .font(.system(size: 13))
          .foregroundColor(WidgetColors.textPrimary)
          .lineLimit(3)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color.white)
    .widgetURL(entry.deepLinkURL)
  }

  private var streakRow: some View {
    HStack(spacing: 6) {
      Image(systemName: entry.studiedToday ? "checkmark.circle.fill" : "flame.fill")
        .foregroundColor(entry.studiedToday ? WidgetColors.accent : WidgetColors.streakFire)
      Text(entry.streak > 0 ? "\(entry.streak) day\(entry.streak == 1 ? "" : "s")" : "Start your streak")
        .font(.system(size: 15, weight: .bold))
        .foregroundColor(WidgetColors.textPrimary)
    }
  }
}

// MARK: - Widget

struct ExamSaverWidget: Widget {
  let kind: String = "ExamSaverWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: ExamSaverProvider()) { entry in
      ExamSaverWidgetEntryView(entry: entry)
    }
    .configurationDisplayName("Streak & Practice")
    .description("See your streak and jump into a practice question.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

@main
struct ExamSaverWidgetBundle: WidgetBundle {
  var body: some Widget {
    ExamSaverWidget()
  }
}
