import SwiftUI
import WidgetKit

/// "Currently reading" on the home screen: the book, its page and progress,
/// and loans. The app writes the text (already in the reader's language) into
/// the shared App Group through the `kitabkhana/widget` channel (see
/// AppDelegate.swift); the widget only shows it and opens the app when
/// tapped. No network. Mirrors Android's ReadingWidgetProvider.
enum WidgetStore {
  static let group = "group.com.kitabkhana.kitabkhana"
  static let keys = ["label", "title", "subtitle", "footer"]
}

struct ReadingEntry: TimelineEntry {
  let date: Date
  let label: String
  let title: String
  let subtitle: String
  let footer: String
  /// 0 to 100, or -1 to hide the bar.
  let progress: Int

  static let placeholder = ReadingEntry(
    date: Date(), label: "Currently reading", title: "Open Kitabkhana to start",
    subtitle: "", footer: "", progress: -1)

  static func load() -> ReadingEntry {
    let d = UserDefaults(suiteName: WidgetStore.group)
    func text(_ key: String) -> String { d?.string(forKey: key) ?? "" }
    let label = text("label")
    let title = text("title")
    return ReadingEntry(
      date: Date(),
      label: label.isEmpty ? placeholder.label : label,
      title: title.isEmpty ? placeholder.title : title,
      subtitle: text("subtitle"),
      footer: text("footer"),
      progress: d?.object(forKey: "progress") as? Int ?? -1)
  }
}

struct ReadingProvider: TimelineProvider {
  func placeholder(in context: Context) -> ReadingEntry { .placeholder }

  func getSnapshot(in context: Context, completion: @escaping (ReadingEntry) -> Void) {
    completion(context.isPreview ? .placeholder : .load())
  }

  /// No periodic refresh: the app asks for a reload whenever the text changes.
  func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingEntry>) -> Void) {
    completion(Timeline(entries: [.load()], policy: .never))
  }
}

// The app's paper colours, like the Android widget.
private let terracotta = Color(red: 0xB4 / 255, green: 0x53 / 255, blue: 0x2A / 255)
private let ink = Color(red: 0x1F / 255, green: 0x1B / 255, blue: 0x16 / 255)
private let muted = Color(red: 0x6B / 255, green: 0x62 / 255, blue: 0x59 / 255)
private let teal = Color(red: 0x1F / 255, green: 0x5C / 255, blue: 0x5B / 255)
private let paper = Color(red: 0xFB / 255, green: 0xF7 / 255, blue: 0xF0 / 255)

struct ReadingWidgetView: View {
  let entry: ReadingEntry

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(entry.label.uppercased())
        .font(.system(size: 11, weight: .bold))
        .tracking(1.3)
        .foregroundColor(terracotta)
        .lineLimit(1)
      Text(entry.title)
        .font(.system(size: 18, weight: .bold, design: .serif))
        .foregroundColor(ink)
        .lineLimit(2)
        .padding(.top, 4)
      if !entry.subtitle.isEmpty {
        Text(entry.subtitle)
          .font(.system(size: 13))
          .foregroundColor(muted)
          .lineLimit(1)
          .padding(.top, 2)
      }
      if (0...100).contains(entry.progress) {
        ProgressView(value: Double(entry.progress), total: 100)
          .progressViewStyle(.linear)
          .tint(terracotta)
          .padding(.top, 10)
      }
      if !entry.footer.isEmpty {
        Text(entry.footer)
          .font(.system(size: 12))
          .foregroundColor(teal)
          .lineLimit(1)
          .padding(.top, 8)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .widgetBackground(paper)
  }
}

extension View {
  /// iOS 17 wants the background declared as the widget's container
  /// background; earlier systems just draw it.
  @ViewBuilder
  func widgetBackground(_ color: Color) -> some View {
    if #available(iOS 17.0, *) {
      containerBackground(color, for: .widget)
    } else {
      padding(16).background(color)
    }
  }
}

struct ReadingWidget: Widget {
  let kind = "ReadingWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: ReadingProvider()) { entry in
      ReadingWidgetView(entry: entry)
    }
    .configurationDisplayName("Currently reading")
    .description("The book you are reading, your page and your loans")
    .supportedFamilies([.systemMedium, .systemSmall])
  }
}

@main
struct ReadingWidgetBundle: WidgetBundle {
  var body: some Widget { ReadingWidget() }
}
