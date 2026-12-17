import AppKit
import ArgumentParser
import Foundation
import SwiftUI
import WorklensCore

/// `worklens render-demo --out <dir>`: the README's pictures, drawn offscreen.
///
/// It builds the same sample week the tour opens (`AppModel.presentSampleWeek(now:)`, which
/// writes only under `DATA_DIR/sample-week`), hosts the real rail with the Today page and then the
/// Weeks page in a borderless window that is never ordered in, and writes each as a PNG at 2x in a
/// window frame. No window server capture and no Screen Recording permission. With `--frames`
/// it also writes every frame of the README's hero loop (`HeroLoop`), stepped one by one with
/// animations off, for `scripts/demo-media.sh` to encode.
///
/// Hidden from `--help`: it is a developer's tool. `make demo-media` runs it under a throwaway
/// home and data folder, which keeps it away from a real install, and pins the date so the
/// pictures come out the same every time.
struct RenderDemoCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "render-demo",
        abstract: "Render the sample week's Today and Weeks pages to PNG files.",
        shouldDisplay: false
    )

    @Option(help: "The folder the PNGs are written to.")
    var out: String

    @Option(help: "The day Today shows, YYYY-MM-DD; Weeks shows its week. Default: last week's Monday.")
    var date: String?

    @Option(help: "Also write the hero loop's frames, frame-000.png on, into this folder.")
    var frames: String?

    @Option(help: "Pixels per point of the hero loop's frames.")
    var frameScale: Double = 1.5

    @Option(help: "Width of the page in points.")
    var width: Double = 1140

    @Option(help: "Height of the page in points.")
    var height: Double = 750

    func run() async throws {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let folder = Config.expandPath(out, cwd: cwd)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let frameFolder = frames.map { Config.expandPath($0, cwd: cwd) }
        if let frameFolder {
            try FileManager.default.createDirectory(at: frameFolder, withIntermediateDirectories: true)
        }
        guard let day = DemoClock.day(date) else {
            throw CLIFailure.config("--date takes a day as YYYY-MM-DD, not \(date ?? "")")
        }
        let job = DemoRenderer.Job(
            day: day, size: CGSize(width: width, height: height),
            folder: folder, frames: frameFolder, frameScale: frameScale
        )
        if let failure = await DemoRenderer.render(job) {
            throw CLIFailure.config(failure)
        }
    }
}

/// Which day the pictures show, and the clock the sample week is built for.
enum DemoClock {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// `text` as a day, or last week's Monday when there is no text. Nil for text that is not one.
    static func day(_ text: String?) -> Date? {
        guard let text else {
            let thisMonday = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
            return calendar.date(byAdding: .day, value: -7, to: thisMonday)
        }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Noon on the Monday after `day`'s week: the sample then holds that week whole, the way the
    /// tour shows last week, and today is the next Monday's morning.
    static func clock(showing day: Date) -> Date {
        let monday = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
        let next = calendar.date(byAdding: .day, value: 7, to: monday) ?? monday
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: next) ?? next
    }
}

@MainActor
private enum DemoRenderer {
    struct Job {
        let day: Date
        let size: CGSize
        let folder: URL
        let frames: URL?
        let frameScale: Double
    }

    /// A page frame long past every rise and fill: the still pictures, and the page a crossfade
    /// leaves.
    static let settled = 60.0

    /// Returns a sentence when something did not draw, nil when every file was written.
    static func render(_ job: Job) async -> String? {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        NSApp.appearance = NSAppearance(named: .aqua)

        let model = AppModel.shared
        let clock = DemoClock.clock(showing: job.day)
        Task { await model.presentSampleWeek(now: clock) }
        // It lands on the real today, which a pinned week does not hold, so wait for its index…
        let loaded = {
            model.isShowingSampleWeek && !model.readerLoading
                && (!model.readerWeeks.isEmpty || model.readerPaging.earlier != nil)
        }
        guard await wait(until: loaded, timeout: 30) else { return "the sample week did not load" }
        // …and page back to it, the way the sidebar's Earlier days row does, when it is weeks ago.
        let day = DayBoundaries.dayString(job.day)
        let holdsDay = { model.readerWeeks.contains { $0.days.map(\.day).contains(day) } }
        while !holdsDay(), model.readerPaging.earlier != nil {
            await model.loadEarlierDays()
        }
        model.select(.day(day))
        guard await wait(until: { isLoaded(model, day: day) }, timeout: 10),
              let chart = model.readerDocument?.waterfall
        else { return "the Today page for \(day) did not load" }
        let bar = chart.momentIndex

        // Today: the still, then the hero's Today frames while the day is the one on show.
        let today = Stage(model: model, place: .today, size: job.size)
        await today.warmUp()
        guard let still = today.draw(DemoFrame(elapsed: settled), scale: 2),
              write(still, chrome: 2, to: job.folder.appendingPathComponent("today.png"))
        else { return "the Today page did not draw" }

        var todayLeaving: CGImage?
        var todayArriving: CGImage?
        if let frames = job.frames {
            todayLeaving = today.draw(DemoFrame(elapsed: settled), scale: job.frameScale)
            todayArriving = today.draw(DemoFrame(elapsed: 0), scale: job.frameScale)
            for index in 0..<HeroLoop.frameCount {
                let frame = HeroLoop.frame(index)
                guard frame.scene == .today, frame.crossfade == nil else { continue }
                let demo = DemoFrame(elapsed: frame.elapsed, pinnedBar: frame.pinned ? bar : nil)
                guard let image = today.draw(demo, scale: job.frameScale),
                      write(image, chrome: job.frameScale, to: frameURL(frames, index))
                else { return "frame \(index) of the hero loop did not draw" }
            }
        }
        today.close()

        // Weeks: the week holding the day.
        model.readerPlace = .weeks
        guard let week = model.readerWeeks.first(where: { $0.days.map(\.day).contains(day) })
        else { return "the sample has no week holding \(day)" }
        model.select(.week(week.monday))
        guard await wait(until: { model.readerDocument?.kind == .weekly && !model.readerLoading }, timeout: 10),
              let calendar = model.readerDocument?.calendar
        else { return "the Weeks page did not load" }
        let pinned = HeroLoop.pinnedBlock(in: calendar, day: day).map { (day: day, block: $0.id) }

        let weeks = Stage(model: model, place: .weeks, size: job.size)
        await weeks.warmUp()
        guard let weekStill = weeks.draw(DemoFrame(elapsed: settled), scale: 2),
              write(weekStill, chrome: 2, to: job.folder.appendingPathComponent("week.png"))
        else { return "the Weeks page did not draw" }

        if let frames = job.frames, let todayLeaving, let todayArriving {
            guard let weeksLeaving = weeks.draw(DemoFrame(elapsed: settled), scale: job.frameScale)
            else { return "the Weeks page did not draw" }
            for index in 0..<HeroLoop.frameCount {
                let frame = HeroLoop.frame(index)
                let image: CGImage?
                switch (frame.scene, frame.crossfade) {
                case (.today, nil):
                    continue
                case let (.today, progress?):
                    image = crossfade(from: weeksLeaving, to: todayArriving, progress, scale: job.frameScale)
                case (.weeks, let progress):
                    let demo = DemoFrame(elapsed: frame.elapsed, pinnedBlock: frame.pinned ? pinned : nil)
                    let page = weeks.draw(demo, scale: job.frameScale)
                    image = page.flatMap { page in
                        progress.map { crossfade(from: todayLeaving, to: page, $0, scale: job.frameScale) }
                            ?? page
                    }
                }
                guard let image, write(image, chrome: job.frameScale, to: frameURL(frames, index))
                else { return "frame \(index) of the hero loop did not draw" }
            }
        }
        weeks.close()

        var written = "today.png and week.png (\(day))"
        if let frames = job.frames {
            written += ", and the hero loop's \(HeroLoop.frameCount) frames in \(frames.path),"
        }
        print("\(written) written to \(job.folder.path)")
        return nil
    }

    private static func frameURL(_ folder: URL, _ index: Int) -> URL {
        folder.appendingPathComponent(String(format: "frame-%03d.png", index))
    }

    private static func isLoaded(_ model: AppModel, day: String) -> Bool {
        guard !model.readerLoading, case .day(day)? = model.readerSelection else { return false }
        return model.readerDocument?.waterfall != nil
    }

    /// The rail and one page, as `ReaderView` lays them out, without the sample ribbon.
    fileprivate static func page(_ model: AppModel, _ place: ReaderPlace, _ demo: DemoFrame) -> some View {
        HStack(spacing: 0) {
            ReaderRail(model: model)
            Group {
                if place == .today {
                    TodayPage(model: model)
                } else if let document = model.readerDocument {
                    WeekPage(model: model, document: document)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(ReaderTheme.canvas)
        .foregroundStyle(ReaderTheme.text)
        .environment(\.colorScheme, .light)
        .environment(\.demoFrame, demo)
        // Every frame is drawn where `demo` puts it, never on its way there.
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    }

    /// One page hosted in a window that is never ordered in, redrawn frame by frame.
    @MainActor
    private final class Stage {
        let model: AppModel
        let place: ReaderPlace
        let size: CGSize
        let window: NSWindow
        let host: NSHostingView<HostedPage>

        init(model: AppModel, place: ReaderPlace, size: CGSize) {
            self.model = model
            self.place = place
            self.size = size
            window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                backing: .buffered, defer: false
            )
            window.appearance = NSAppearance(named: .aqua)
            host = NSHostingView(rootView: HostedPage(model: model, place: place, demo: DemoFrame(elapsed: 0)))
            host.frame = NSRect(origin: .zero, size: size)
            window.contentView = host
        }

        /// Lets the views' own tasks run (they need the main actor) and AppKit lay them out.
        func warmUp() async {
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(40))
                DemoRenderer.spinRunLoop(0.02)
            }
        }

        func draw(_ demo: DemoFrame, scale: Double) -> CGImage? {
            host.rootView = HostedPage(model: model, place: place, demo: demo)
            DemoRenderer.spinRunLoop(0.005)
            host.layoutSubtreeIfNeeded()
            host.display()
            let pixels = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )
            guard let pixels else { return nil }
            pixels.size = size
            host.cacheDisplay(in: host.bounds, to: pixels)
            return pixels.cgImage
        }

        func close() { window.contentView = nil }
    }

    fileprivate struct HostedPage: View {
        let model: AppModel
        let place: ReaderPlace
        let demo: DemoFrame
        var body: some View { DemoRenderer.page(model, place, demo) }
    }

    // MARK: Compositing

    /// `to` coming in over `from`: fading in and rising the last few points, as a page arrives.
    private static func crossfade(from: CGImage, to: CGImage, _ progress: Double, scale: Double) -> CGImage? {
        let width = from.width, height = from.height
        guard let context = bitmap(width: width, height: height) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(from, in: rect)
        context.setAlpha(progress)
        context.draw(to, in: rect.offsetBy(dx: 0, dy: -6 * scale * (1 - progress)))
        return context.makeImage()
    }

    // The window frame around every picture, in points.
    private static let titleBar = 28.0
    private static let margin = 32.0
    private static let corner = 10.0

    /// `page` in a macOS window: rounded corners, a canvas-coloured title bar with the three
    /// window buttons, a hairline edge and a soft shadow, on a transparent ground.
    private static func framed(_ page: CGImage, scale: Double) -> CGImage? {
        let pageWidth = Double(page.width), pageHeight = Double(page.height)
        let inset = margin * scale, bar = titleBar * scale, radius = corner * scale
        let width = Int(pageWidth + 2 * inset), height = Int(pageHeight + bar + 2 * inset)
        guard let context = bitmap(width: width, height: height) else { return nil }
        let window = CGRect(x: inset, y: inset, width: pageWidth, height: pageHeight + bar)
        let outline = CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let canvas = resolved(ReaderTheme.canvas)

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale,
            color: CGColor(gray: 0, alpha: 0.22)
        )
        context.addPath(outline)
        context.setFillColor(canvas)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.draw(page, in: CGRect(x: inset, y: inset, width: pageWidth, height: pageHeight))
        let lights: [UInt32] = [0xFF5F57, 0xFEBC2E, 0x28C840]
        for (index, hex) in lights.enumerated() {
            let diameter = 12 * scale
            let dot = CGRect(
                x: inset + (14 + Double(index) * 20) * scale,
                y: inset + pageHeight + (bar - diameter) / 2,
                width: diameter, height: diameter
            )
            context.setFillColor(NSColor(hex: hex).cgColor)
            context.fillEllipse(in: dot)
            context.setStrokeColor(CGColor(gray: 0, alpha: 0.12))
            context.setLineWidth(0.5 * scale)
            context.strokeEllipse(in: dot.insetBy(dx: 0.25 * scale, dy: 0.25 * scale))
        }
        context.restoreGState()

        context.addPath(outline)
        context.setStrokeColor(CGColor(gray: 0, alpha: 0.14))
        context.setLineWidth(1 * scale)
        context.strokePath()
        return context.makeImage()
    }

    private static func resolved(_ color: Color) -> CGColor {
        var cg = CGColor(gray: 1, alpha: 1)
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            cg = NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? cg
        }
        return cg
    }

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func write(_ page: CGImage, chrome scale: Double, to url: URL) -> Bool {
        guard let image = framed(page, scale: scale) else { return false }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: url) } catch { return false }
        return true
    }

    /// One short turn of the main run loop, for AppKit's layout and display passes.
    fileprivate static func spinRunLoop(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Yields the main actor, so the model's own tasks can run, until `done` holds.
    private static func wait(until done: () -> Bool, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }
}
