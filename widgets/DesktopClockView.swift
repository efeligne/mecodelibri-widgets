import SwiftUI

enum ClockStyle: String, CaseIterable {
    case classic
    case flip

    var title: String {
        switch self {
        case .classic: String(localized: "Classic")
        case .flip: String(localized: "Flip Clock")
        }
    }
}

struct DesktopClockView: View {
    let contrast: WallpaperContrast
    let settings: WidgetSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let locale = Locale(identifier: "en_US")
    private let width: CGFloat = 416

    var body: some View {
        let usingGlass = contrast.state.usesGlass
        let edge = contrast.clockInk.edgeColor(usingGlass: usingGlass)

        TimelineView(.everyMinute) { timeline in
            let date = timeline.date
            let calendar = Calendar.autoupdatingCurrent
            let day = calendar.component(.day, from: date)
            let month = date.formatted(.dateTime.month(.wide).locale(locale))
            let weekday = date.formatted(.dateTime.weekday(.wide).locale(locale)).uppercased()

            VStack(spacing: 10) {
                dateLine(day: day, month: month)
                    .shadow(color: edge, radius: 1)

                switch settings.clockStyle {
                case .classic:
                    ClassicClockTime(reading: ClockReading(date: date, calendar: calendar))
                        .shadow(color: edge, radius: 1)
                case .flip:
                    FlipClockTime(date: date, calendar: calendar, reduceMotion: reduceMotion)
                }

                Text(verbatim: weekday)
                    .font(.system(size: 26, design: .serif))
                    .tracking(4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 12)
                    .shadow(color: edge, radius: 1)
            }
        }
        .foregroundStyle(contrast.clockInk.color(usingGlass: usingGlass))
        .padding(.vertical, 16)
        .frame(width: width)
        .glassEffect(usingGlass ? .regular : .identity, in: .rect(cornerRadius: 16))
    }

    private func dateLine(day: Int, month: String) -> some View {
        let suffix = Text(verbatim: ordinalSuffix(for: day))
            .font(.custom("Snell Roundhand", fixedSize: 20))
            .baselineOffset(10)

        return Text("The \(day)\(suffix) of \(month)")
            .font(.custom("Snell Roundhand", fixedSize: 30))
    }

    private func ordinalSuffix(for day: Int) -> String {
        if (11...13).contains(day % 100) { return "th" }
        switch day % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

}

private struct ClockReading: Equatable {
    let minuteOfDay: Int
    let minuteIndex: Int

    init(date: Date, calendar: Calendar) {
        minuteOfDay = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        minuteIndex = Int(floor(date.timeIntervalSinceReferenceDate / 60))
    }

    var hour: Int { (minuteOfDay / 60 + 11) % 12 + 1 }
    var minute: Int { minuteOfDay % 60 }
    var period: String { minuteOfDay < 720 ? "AM" : "PM" }

    var accessibilityTime: String { String(format: "%d:%02d %@", hour, minute, period) }

    func follows(_ previous: Self) -> Bool {
        minuteIndex == previous.minuteIndex + 1 && minuteOfDay == (previous.minuteOfDay + 1) % 1440
    }
}

private struct ClassicClockTime: View {
    let reading: ClockReading

    private func digit(_ value: Int) -> some View {
        Text(verbatim: String(value))
            .fixedSize()
            .frame(width: 52, height: 80)
    }

    var body: some View {
        HStack(spacing: 12) {
            Rectangle().frame(height: 2)
            HStack(spacing: 0) {
                digit(reading.hour / 10)
                    .overlay(alignment: .top) {
                        Text(verbatim: reading.period)
                            .font(.system(size: 12, weight: .medium, design: .serif))
                            .tracking(1)
                            .offset(y: -14)
                    }
                digit(reading.hour % 10)
                Text(verbatim: ":")
                    .frame(width: 30)
                    .offset(y: -10)
                digit(reading.minute / 10)
                digit(reading.minute % 10)
            }
            .font(.custom("Baskerville", fixedSize: 96))
            .fixedSize()
            Rectangle().frame(height: 2)
        }
        .frame(width: 360, height: 100)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: reading.accessibilityTime))
    }
}

private struct FlipClockTime: View {
    let date: Date
    let calendar: Calendar
    let reduceMotion: Bool

    @State private var previous: ClockReading?

    var body: some View {
        let reading = ClockReading(date: date, calendar: calendar)
        let start = Date(timeIntervalSinceReferenceDate: Double(reading.minuteIndex) * 60)

        TimelineView(.animation(paused: previous == nil || reduceMotion)) { tick in
            let elapsed = tick.date.timeIntervalSince(start)
            let progress = min(1, max(0, elapsed / 0.45))
            let old = reduceMotion || progress >= 1 ? nil : previous
            HStack(spacing: 20) {
                HStack(spacing: 4) {
                    FlipDigitView(digit: reading.hour / 10, old: old.map { $0.hour / 10 }, progress: progress)
                        .overlay(alignment: .topLeading) {
                            Text(verbatim: reading.period)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(white: 0.9))
                                .padding(6)
                        }
                    FlipDigitView(digit: reading.hour % 10, old: old.map { $0.hour % 10 }, progress: progress)
                }
                HStack(spacing: 4) {
                    FlipDigitView(digit: reading.minute / 10, old: old.map { $0.minute / 10 }, progress: progress)
                    FlipDigitView(digit: reading.minute % 10, old: old.map { $0.minute % 10 }, progress: progress)
                }
            }
        }
        .onChange(of: reading) { before, after in
            previous = !reduceMotion && after.follows(before) && Date.now.timeIntervalSince(start) < 0.45 ? before : nil
        }
        .task(id: previous) {
            guard previous != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(460))
                previous = nil
            } catch {}
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: reading.accessibilityTime))
    }
}

private struct FlipDigitView: View {
    let digit: Int
    let old: Int?
    let progress: Double

    var body: some View {
        ZStack {
            if let old, old != digit {
                // The stationary halves are exposed as the hinged leaf falls.
                half(digit, top: true)
                half(old, top: false)
                let angle = 180 * progress * progress
                let top = angle < 90
                half(top ? old : digit, top: top)
                    .brightness(-0.25 * sin(angle * .pi / 180))
                    .rotation3DEffect(.degrees(top ? -angle : 180 - angle),
                                      axis: (x: 1, y: 0, z: 0), perspective: 0.35)
            } else {
                half(digit, top: true)
                half(digit, top: false)
            }
        }
        .frame(width: 76, height: 100)
        .background(Color(white: 0.055))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.32), radius: 3, y: 2)
    }

    private func half(_ value: Int, top: Bool) -> some View {
        let alignment: Alignment = top ? .top : .bottom
        return Text(verbatim: String(value))
            .font(.system(size: 80, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color(red: 0.98, green: 0.96, blue: 0.9))
            .frame(width: 76, height: 100)
            .background(Color(white: top ? 0.19 : 0.15))
            .frame(height: 49, alignment: alignment)
            .clipped()
            .frame(height: 100, alignment: alignment)
    }
}

#Preview {
    let darkInk = WallpaperContrast()
    let _ = darkInk.state = ContrastState(mode: .dark, usesGlass: false)
    VStack(spacing: 0) {
        DesktopClockView(contrast: WallpaperContrast(), settings: WidgetSettings())
            .background(Color(white: 0.14))
        DesktopClockView(contrast: darkInk, settings: WidgetSettings())
            .background(Color(white: 0.92))
    }
}
