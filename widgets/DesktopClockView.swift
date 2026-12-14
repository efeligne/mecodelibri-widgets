import SwiftUI

struct DesktopClockView: View {
    let contrast: WallpaperContrast

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let locale = Locale(identifier: "en_US")
    private let width: CGFloat = 416

    var body: some View {
        let usingGlass = contrast.state.usesGlass

        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let date = timeline.date
            let calendar = Calendar.autoupdatingCurrent
            let day = calendar.component(.day, from: date)
            let month = date.formatted(.dateTime.month(.wide).locale(locale))
            let weekday = date.formatted(.dateTime.weekday(.wide).locale(locale)).uppercased()

            VStack(spacing: 0) {
                dateLine(day: day, month: month)

                Text(verbatim: weekday)
                    .font(.system(size: 64, design: .serif))
                    .tracking(4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 12)

                timeLine(at: date, calendar: calendar)
                    .frame(width: width * 0.8)
                    .padding(.top, 8)
            }
        }
        .foregroundStyle(contrast.clockInk.color(usingGlass: usingGlass))
        .shadow(color: contrast.clockInk.edgeColor(usingGlass: usingGlass), radius: 1)
        .padding(.vertical, 24)
        .frame(width: width)
        .glassEffect(usingGlass ? .regular : .identity, in: .rect(cornerRadius: 16))
    }

    private func dateLine(day: Int, month: String) -> some View {
        let suffix = Text(verbatim: ordinalSuffix(for: day))
            .font(.custom("Snell Roundhand", fixedSize: 20))
            .baselineOffset(10)

        return Text("The \(day)\(suffix) of \(month)")
            .font(.custom("Snell Roundhand", fixedSize: 32))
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

    private func timeLine(at date: Date, calendar: Calendar) -> some View {
        let hour = calendar.component(.hour, from: date)
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        let minute = String(format: "%02d", calendar.component(.minute, from: date))
        let period = hour < 12 ? "AM" : "PM"

        return HStack(spacing: 16) {
            Rectangle().frame(height: 2)

            HStack(spacing: 0) {
                Text(verbatim: String(displayHour))
                TimelineView(.animation(minimumInterval: 0.05, paused: reduceMotion)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                    Text(":").opacity(reduceMotion ? 1 : abs(2 * phase - 1))
                }
                Text(verbatim: "\(minute) \(period)")
            }
            .font(.custom("Courier New", fixedSize: 32))
            .fixedSize()

            Rectangle().frame(height: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(displayHour):\(minute) \(period)"))
    }
}
