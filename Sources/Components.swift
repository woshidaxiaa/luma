import SwiftUI
import Charts
import ImageIO
import Darwin

let coral = Color(red: 229/255, green: 80/255, blue: 56/255)
let ink = Color(red: 32/255, green: 33/255, blue: 36/255)
let muted = Color(red: 0.34, green: 0.35, blue: 0.37)
let line = Color(red: 0.90, green: 0.90, blue: 0.91)
let wash = Color(red: 0.96, green: 0.96, blue: 0.97)
let accentText = Color(red: 0.69, green: 0.21, blue: 0.14)

struct PulseMark: View {
    var monochrome = false
    static func path(width w: CGFloat, height h: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: w*0.12,y: h*0.77))
            p.addCurve(to: CGPoint(x: w*0.42,y: h*0.43), control1: CGPoint(x: w*0.30,y: h*0.95), control2: CGPoint(x: w*0.27,y: h*0.20))
            p.addCurve(to: CGPoint(x: w*0.67,y: h*0.65), control1: CGPoint(x: w*0.53,y: h*0.52), control2: CGPoint(x: w*0.53,y: h*0.85))
            p.addCurve(to: CGPoint(x: w*0.88,y: h*0.13), control1: CGPoint(x: w*0.77,y: h*0.51), control2: CGPoint(x: w*0.83,y: h*0.24))
        }
    }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Self.path(width: w, height: h)
                .stroke(LinearGradient(colors: monochrome ? [.primary,.primary] : [Color(red: 1, green: 0.52, blue: 0.32), coral], startPoint: .bottomLeading, endPoint: .topTrailing), style: StrokeStyle(lineWidth: h*0.24, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}
struct Brand: View {
    var body: some View { HStack(spacing: 8) { PulseMark().frame(width: 37,height: 30); Text("Luma").font(.system(size: 27,weight: .bold,design: .default)).tracking(-1) }.accessibilityElement(children: .combine) }
}
// 品牌图标只来自本机，不随安装包分发。
@MainActor struct ToolIcon: View {
    let tool: Tool
    var size: CGFloat = 20
    private static let installedBundleIDs = [
        "claude": "com.anthropic.claudefordesktop", "codex": "com.openai.codex", "codex_reserve": "com.openai.codex",
        "cursor": "com.todesktop.230313mzl4w4u92", "zed": "dev.zed.Zed", "workbuddy": "com.tencent.workbuddy.mac"
    ]
    private static let localImages: [String: NSImage] = Dictionary(uniqueKeysWithValues: Tool.registry.compactMap { tool in
        let path = LocalSnapshot.defaultDirectory.appendingPathComponent("tool-icons/\(tool.id).png")
        let fd = Darwin.open(path.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd >= 0 {
            defer { Darwin.close(fd) }
            var file = stat()
            if fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG, (1...2_097_152).contains(file.st_size),
               let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: Int(file.st_size)),
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               CGImageSourceGetType(source) as String? == "public.png",
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = properties[kCGImagePropertyPixelWidth] as? Int,
               let height = properties[kCGImagePropertyPixelHeight] as? Int,
               (1...1024).contains(width), (1...1024).contains(height),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return (tool.id, NSImage(cgImage: image, size: NSSize(width: width, height: height)))
            }
        }
        guard let bundleID = installedBundleIDs[tool.id],
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return (tool.id, NSWorkspace.shared.icon(forFile: url.path))
    })
    private static let localMenuImages = localImages.compactMapValues { source in
        makeMenuImage(source, label: nil, template: false)
    }
    private static let systemMenuImages: [String: NSImage] = Dictionary(uniqueKeysWithValues: Tool.registry.compactMap { tool in
        guard let source = NSImage(systemSymbolName: tool.icon, accessibilityDescription: tool.rawValue),
              let image = makeMenuImage(source, label: tool.rawValue, template: true) else { return nil }
        return (tool.id, image)
    })
    private static func makeMenuImage(_ source: NSImage, label: String?, template: Bool) -> NSImage? {
        guard let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return statusArtwork(size: NSSize(width: 16, height: 16), label: label, template: template) { context, rect in
            let factor = min(rect.width / CGFloat(cgImage.width), rect.height / CGFloat(cgImage.height))
            let width = CGFloat(cgImage.width) * factor, height = CGFloat(cgImage.height) * factor
            context.draw(cgImage, in: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
        }
    }
    static func menuImage(for tool: Tool) -> NSImage? { localMenuImages[tool.id] ?? systemMenuImages[tool.id] }

    static func checkMenuImages() {
        for tool in Tool.registry {
            guard let image = systemMenuImages[tool.id] else { preconditionFailure("缺少菜单栏图标：\(tool.id)") }
            precondition(image.size == NSSize(width: 16, height: 16) && image.isTemplate)
            precondition(image.representations.count == 2)
            precondition(Set(image.representations.map(\.pixelsWide)) == [16, 32])
            precondition(image.representations.allSatisfy { $0.pixelsWide == $0.pixelsHigh && $0.size == image.size })
        }
        let sample = NSImage(systemSymbolName: "cube", accessibilityDescription: nil)!
        let brand = makeMenuImage(sample, label: nil, template: false)
        precondition(brand?.isTemplate == false && brand?.size == NSSize(width: 16, height: 16))
        print("PASS: \(Tool.registry.count) 个菜单栏备用符号和本机图标绘制，16pt，1x/2x 像素表示")
    }
    var body: some View {
        Group {
            if let image = Self.localImages[tool.id] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: tool.icon).font(.system(size: size))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

// 固定点尺寸并提供两种像素密度，避免菜单栏重新排版时改变绘制坐标。
private func statusArtwork(size: NSSize, label: String?, template: Bool = true, draw: (CGContext, CGRect) -> Void) -> NSImage? {
    let image = NSImage(size: size)
    for scale in [1, 2] {
        guard let context = CGContext(data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.interpolationQuality = .high
        draw(context, CGRect(origin: .zero, size: size))
        guard let rendered = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: rendered)
        rep.size = size
        image.addRepresentation(rep)
    }
    image.accessibilityDescription = label
    image.isTemplate = template
    return image
}

@MainActor struct MenuQuotaLabel: View {
    let reading: MenuQuotaReading?
    let style: MenuQuotaStyle
    var isDemo = false

    private static let pulseImage = statusArtwork(size: NSSize(width: 18, height: 16), label: "Luma") { context, rect in
        context.translateBy(x: 0, y: rect.height - 1)
        context.scaleBy(x: 1, y: -1)
        context.addPath(PulseMark.path(width: 18, height: 14).cgPath)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(2.75)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    } ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Luma")!

    static func statusImage(for tool: Tool?) -> NSImage { tool.flatMap(ToolIcon.menuImage(for:)) ?? pulseImage }

    static func checkStatusImages() {
        for tool in [nil] + Tool.registry.map(Optional.some) {
            let image = statusImage(for: tool)
            let width = tool == nil ? 18 : 16
            let reps = image.representations.compactMap { $0 as? NSBitmapImageRep }
            precondition(image.size == NSSize(width: width, height: 16))
            precondition(Set(reps.map(\.pixelsWide)) == [width, width * 2])
            for rep in reps {
                let scale = rep.pixelsWide / width
                precondition(rep.pixelsHigh == 16 * scale)
                precondition((0..<rep.pixelsWide).contains { x in
                    (0..<rep.pixelsHigh).contains { y in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 }
                })
            }
        }
        print("PASS: 菜单栏 Luma 标志及工具标志，1x/2x 像素表示与可见像素")
    }
    var body: some View {
        Group {
            if let reading {
                let text = (isDemo ? "演示 · " : "") + reading.text(for: style)
                HStack(spacing: 4) {
                    Image(nsImage: Self.statusImage(for: style.showsToolIcon ? reading.tool : nil))
                    Text(text).monospacedDigit()
                }
            } else if isDemo {
                Label { Text("演示") } icon: { Image(nsImage: Self.pulseImage) }
                    .labelStyle(.titleAndIcon)
            } else {
                Image(nsImage: Self.pulseImage)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((isDemo ? "演示，" : "") + (reading?.fullLabel ?? "Luma"))
        .help(reading?.fullLabel ?? "Luma")
    }
}
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View { content.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(.white, in: RoundedRectangle(cornerRadius: 13,style: .continuous)).overlay { RoundedRectangle(cornerRadius: 13,style: .continuous).strokeBorder(line,lineWidth: 1) } }
}
struct Track: View {
    let value: Double?
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) { Capsule().fill(line); if let value { Capsule().fill(coral).frame(width: g.size.width * min(1,max(0,value))) } }
        }.frame(height: height).accessibilityHidden(true)
    }
}
struct Arc: Shape {
    let fraction: Double
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width/2,rect.height)
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX,y: rect.maxY),radius: radius,startAngle: .degrees(180),endAngle: .degrees(180 + 180 * fraction),clockwise: false)
        return p
    }
}
struct QuotaGauge: View {
    let tool: Tool
    let quota: Quota?
    var showToolName = false
    var body: some View {
        Card {
            VStack(alignment: .leading,spacing: 12) {
                Text((showToolName ? tool.rawValue + " · " : "") + (quota?.primary?.label ?? "") + (quota?.historical == true ? "历史额度" : "剩余额度")).font(.headline)
                if let q = quota {
                    if let balance = q.balance {
                        Text(balance).font(.system(size: 26, weight: .semibold)).foregroundStyle(accentText).monospacedDigit()
                    }
                    if let primary = q.primary?.window {
                        ZStack(alignment: .bottom) {
                            Arc(fraction: 1).stroke(line,style: StrokeStyle(lineWidth: 17,lineCap: .round))
                            Arc(fraction: primary.remaining).stroke(coral,style: StrokeStyle(lineWidth: 17,lineCap: .round))
                            VStack(spacing: 3) {
                                Text("剩余").font(.subheadline)
                                Text(percent(primary.remaining)).font(.system(size: 38,weight: .bold)).foregroundStyle(accentText).monospacedDigit()
                                if primary.isStale { Text(primary.status).font(.subheadline.weight(.medium)).foregroundStyle(accentText) }
                                Text(primary.resetText).font(.caption).foregroundStyle(muted)
                            }.padding(.bottom, 3)
                        }.frame(height: 116).padding(.horizontal,14).padding(.vertical,8)
                    }
                    ForEach(Array(q.windows.dropFirst())) { item in
                        let window = item.window
                        Divider()
                        HStack { Text(item.label).fontWeight(.medium); Spacer(); if window.isStale { Text(window.status).foregroundStyle(accentText).font(.caption) } }
                        HStack { Track(value: window.remaining); Text("剩余 \(percent(window.remaining))").font(.caption.weight(.semibold)).foregroundStyle(accentText) }
                        Text(window.resetText).font(.caption).foregroundStyle(muted)
                    }
                    if let updated = q.primary?.window.updated { Text("额度采集时间 \(dateTime(updated))").font(.caption).foregroundStyle(muted) }
                } else {
                    EmptyState(icon: "gauge",message: tool == .all ? "各工具额度独立，不能合并" : "本地记录没有该工具的额度").frame(minHeight: 180)
                }
            }
        }
    }
}
struct InfoTip: View {
    let text: String
    @State private var presented = false
    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(muted)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }.buttonStyle(.borderless).help(text).accessibilityLabel("统计说明").accessibilityHint(text)
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    .padding(14).frame(width: 270)
            }
    }
}
struct EmptyState: View {
    let icon: String, message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 26)).accessibilityHidden(true)
            Text(message).font(.subheadline).multilineTextAlignment(.center)
        }.foregroundStyle(muted).padding(18).frame(maxWidth: .infinity, minHeight: 100)
    }
}
struct UsageChart: View {
    let ledger: DailyLedger, tool: Tool, range: ReportRange, visible: [Tool]
    var costs = false
    var days: [DailyStat] { ledger.days(tool, range: range, visible: visible) }
    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(costs ? "每日 API 估算成本" : "每日 Token 消耗").font(.headline)
            Text(range.label).font(.caption).foregroundStyle(muted)
            if costs {
                if days.contains(where: { $0.price.usd != nil }) { plot("USD · 美元", value: { $0.price.usd }) }
                if !days.contains(where: { $0.price.usd != nil }) { empty }
            } else if days.contains(where: { $0.tokens != nil }) {
                plot("Token · 百万", value: { $0.tokens })
            } else { empty }
            Text("留空：缺失 · 圆点：零" + (tool == .all ? " · 仅已有记录" : "")).font(.caption).foregroundStyle(muted)
                .help("仅统计已有记录的工具。本地统计可能滞后；USD 为 API 估算，非实际账单。")
        }
    }
    var empty: some View { EmptyState(icon: "chart.bar.xaxis",message: ledger.status == "已读取" ? "所选范围无可用逐日指标" : ledger.status).frame(height: 175) }
    func plot(_ title: String, value: @escaping (DailyStat) -> Double?) -> some View {
        DailyBarPlot(title: title, days: days, range: range, value: value)
            .id("\(tool.id)-\(range.key(range.start))-\(range.key(range.now))-\(title)")
    }
}

private struct DailyBarPlot: View {
    let title: String
    let days: [DailyStat]
    let range: ReportRange
    let value: (DailyStat) -> Double?
    @State private var hoveredDate: Date?
    @State private var tooltipHeight: CGFloat = 62

    private func formatted(_ day: DailyStat) -> String {
        guard let amount = value(day) else { return "暂无记录" }
        if title.hasPrefix("Token") {
            let scaled: Double
            let unit: String
            switch amount {
            case 100...: (scaled, unit) = (amount / 100, "亿")
            case 10...: (scaled, unit) = (amount / 10, "千万")
            case 1...: (scaled, unit) = (amount, "百万")
            case 0.01...: (scaled, unit) = (amount * 100, "万")
            default: return (amount * 1_000_000).formatted(.number.precision(.fractionLength(0))) + " Token"
            }
            return scaled.formatted(.number.precision(.fractionLength(0...2))) + " " + unit + " Token"
        }
        return "$" + amount.formatted(.number.precision(.fractionLength(2...6))) + (day.price.usdPartial ? "（部分）" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium))
            Chart(days) { day in
                if let v = value(day) {
                    BarMark(x: .value("日期", day.date, unit: .day), y: .value(title, v))
                        .foregroundStyle(coral.opacity(hoveredDate == day.date ? 1 : 0.8))
                        .accessibilityLabel(Text(range.key(day.date)))
                        .accessibilityValue(Text(formatted(day)))
                    if v == 0 { PointMark(x: .value("日期", day.date, unit: .day), y: .value(title, v)).foregroundStyle(coral) }
                }
            }
            .chartXScale(domain: range.start...range.end)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(); AxisTick(); AxisValueLabel(format: .dateTime.month().day()) } }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        guard frame.contains(location), let date = proxy.value(atX: location.x - frame.minX, as: Date.self) else {
                                            hoveredDate = nil
                                            return
                                        }
                                        hoveredDate = days.first { range.calendar.isDate($0.date, inSameDayAs: date) }?.date
                                    case .ended: hoveredDate = nil
                                    }
                                }
                            if let hoveredDate, let day = days.first(where: { $0.date == hoveredDate }) {
                                let center = range.calendar.date(byAdding: .hour, value: 12, to: day.date) ?? day.date
                                let x = frame.minX + (proxy.position(forX: center) ?? frame.width / 2)
                                let width = min(190.0, geometry.size.width)
                                let barTop = frame.minY + (value(day).flatMap { proxy.position(forY: $0) } ?? frame.height)
                                let halfHeight = tooltipHeight / 2
                                let above = barTop - halfHeight - 8
                                let preferredY = above >= halfHeight + 4 ? above : barTop + halfHeight + 8
                                let tooltipY = min(max(preferredY, halfHeight + 4), max(halfHeight + 4, geometry.size.height - halfHeight - 4))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(range.key(day.date)).font(.caption).foregroundStyle(muted)
                                    Text(formatted(day)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                                    if day.expectedTools > 1 {
                                        let isCost = title.hasPrefix("USD")
                                        Text("\(isCost ? "USD" : "Token") 覆盖 \(isCost ? day.pricedTools : day.knownTools)/\(day.expectedTools) 工具").font(.caption2).foregroundStyle(muted)
                                    }
                                }
                                .padding(10)
                                .frame(width: width, alignment: .leading)
                                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(line) }
                                .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tooltipHeight = $0 }
                                .position(x: min(max(x, width / 2), geometry.size.width - width / 2), y: tooltipY)
                                .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            .frame(height: 150)
        }
    }
}

struct QuotaHistoryChart: View {
    let history: QuotaHistory, tool: Tool, range: ReportRange, visible: [Tool]
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("额度历史 · 剩余百分比").font(.headline)
            Text(range.label).font(.caption).foregroundStyle(muted)
            let series = history.series(tool, visible: visible).filter { !compact || !history.samples($0, range: range).isEmpty }
            if series.isEmpty { EmptyState(icon: "clock.arrow.circlepath",message: "该工具没有支持的额度历史字段") }
            ForEach(series) { s in
                let samples = history.samples(s, range: range)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.rawValue).font(.caption.weight(.medium))
                    if samples.isEmpty {
                        Text(history.status != "已读取" ? history.status : history.samples(s).isEmpty ? "历史无有效额度记录" : "本范围无记录，其他日期有历史").font(.caption).foregroundStyle(muted)
                    } else {
                        let segments = historySegments(samples)
                        Chart {
                            ForEach(segments.indices.dropFirst(), id: \.self) { index in
                                if let before = segments[index - 1].last, let after = segments[index].first {
                                    ForEach([before, after]) { p in
                                        LineMark(x: .value("记录时间", p.date), y: .value("剩余", p.remaining), series: .value("采样区间", -index))
                                            .interpolationMethod(.linear)
                                            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 4]))
                                            .foregroundStyle(muted.opacity(0.7))
                                    }
                                }
                            }
                            ForEach(segments.indices, id: \.self) { index in
                                ForEach(segments[index]) { p in
                                    if segments[index].count == 1 {
                                        PointMark(x: .value("记录时间", p.date), y: .value("剩余", p.remaining)).symbolSize(12).foregroundStyle(coral)
                                    } else {
                                        LineMark(x: .value("记录时间", p.date), y: .value("剩余", p.remaining), series: .value("采样区间", index))
                                            .interpolationMethod(.stepEnd)
                                            .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                                            .foregroundStyle(coral)
                                    }
                                }
                            }
                        }
                        .chartXScale(domain: range.start...range.end)
                        .chartYScale(domain: 0...1)
                        .chartYAxis { AxisMarks(values: [0.0,0.25,0.5,0.75,1.0]) { AxisGridLine(); AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent.percent) } }
                        .chartXAxis {
                            AxisMarks(values: historyTicks) { value in
                                AxisGridLine()
                                AxisTick()
                                if let date = value.as(Date.self) {
                                    AxisValueLabel { Text(date, format: range.days.count == 1 ? .dateTime.hour().minute() : .dateTime.month().day()) }
                                }
                            }
                        }
                        .frame(height: compact ? 120 : 230)
                        if let last = samples.last { Text("最后采样：\(dateTime(last.date))").font(.caption2).foregroundStyle(muted) }
                    }
                }
            }
            HStack(spacing: 18) {
                HStack(spacing: 6) {
                    Capsule().fill(coral).frame(width: 22, height: 2).accessibilityHidden(true)
                    Text("连续采样")
                }
                HStack(spacing: 6) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 1))
                        path.addLine(to: CGPoint(x: 22, y: 1))
                    }.stroke(muted, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .frame(width: 22, height: 2).accessibilityHidden(true)
                    Text("缺少采样")
                }
                InfoTip(text: "虚线仅连接缺失区间的两端，不代表实际额度变化；额度回升不代表已确认重置。")
            }.font(.caption).foregroundStyle(muted)
        }
    }

    private func historySegments(_ samples: [HistorySample]) -> [[HistorySample]] {
        var segments: [[HistorySample]] = []
        for sample in samples {
            if let previous = segments.last?.last,
               sample.date.timeIntervalSince(previous.date) <= 60 {
                segments[segments.count - 1].append(sample)
            } else {
                segments.append([sample])
            }
        }
        return segments
    }

    private var historyTicks: [Date] {
        if range.days.count == 1 {
            return stride(from: 0, through: 21, by: 3).compactMap {
                range.calendar.date(byAdding: .hour, value: $0, to: range.start)
            }.filter { $0 < range.end }
        }
        let step = max(1, Int(ceil(Double(range.days.count) / Double(compact ? 4 : 7))))
        return range.days.enumerated().compactMap { index, date in
            index % step == 0 ? date : nil
        }
    }
}

struct ActivityCalendar: View {
    let ledger: DailyLedger, tool: Tool, range: ReportRange, visible: [Tool]
    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            Text("活跃日历").font(.headline)
            Text(range.label).font(.caption).foregroundStyle(muted)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(ledger.days(tool, range: range, visible: visible)) { day in
                    VStack(spacing: 4) {
                        Text(range.key(day.date).suffix(5)).font(.caption2)
                        Text(day.activity).font(.caption2.weight(.medium))
                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(day.isActive ? accentText : muted)
                        .background(day.isActive ? coral.opacity(0.16) : wash, in: RoundedRectangle(cornerRadius: 6))
                        .help("\(range.key(day.date)) · \(day.activity) · 已知 Token \(token(day.tokens)) · \(day.knownTools)/\(day.expectedTools) 工具")
                }
            }
            Text("缺失不代表无活动").font(.caption).foregroundStyle(muted).help("活跃状态按每日 Token 或原生积分记录判定。")
            if ledger.status != "已读取" {
                Label(ledger.status, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(accentText)
            }
        }
    }
}
struct Metric: View {
    let icon: String, value: String, label: String
    var body: some View {
        Card(padding: 12) { HStack(spacing: 10) { Image(systemName: icon).font(.system(size: 19)).frame(width: 26).accessibilityHidden(true); VStack(alignment: .leading,spacing: 2) { Text(value).font(.system(size: 22,weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7); Text(label).font(.caption).foregroundStyle(muted) } } }
    }
}
enum ModelSort: String, CaseIterable, Identifiable {
    case tokens = "Token", speed = "输出速度", ttft = "首字延迟", cost = "估算成本", cache = "缓存命中"
    var id: String { rawValue }
    func value(_ m: Model) -> Double? { switch self { case .tokens: m.tokens; case .speed: m.speed; case .ttft: m.ttft; case .cost: m.price.sortableUSD; case .cache: m.cache } }
}
struct ModelGrid: View {
    let summary: Summary
    var sort: ModelSort = .tokens
    var descending = true
    var onlyMeasured = false
    var entries: [Model] {
        summary.models.filter { !onlyMeasured || $0.speed != nil || $0.ttft != nil }.sorted { a,b in
            guard let x = sort.value(a) else { return sort.value(b) == nil && a.id < b.id }; guard let y = sort.value(b) else { return true }; return x == y ? a.id < b.id : (descending ? x > y : x < y)
        }
    }
    var body: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                gridRow(["模型", "Token", "输入", "输出", "输出速度", "首字延迟", "估算 USD", "缓存命中"], header: true)
                ForEach(entries) { m in
                    Divider()
                    gridRow([m.name,token(m.tokens),token(m.input),token(m.output),speed(m.speed),seconds(m.ttft),m.price.text,percent(m.cache)],header: false, tool: m.tool.rawValue)
                }
                if entries.isEmpty { Text(!summary.models.isEmpty ? "没有符合筛选条件的模型" : summary.tokens == 0 ? "已知统计为零，暂无模型记录" : "记录未提供该范围的模型明细").foregroundStyle(muted).padding(24).frame(maxWidth: .infinity) }
            }
        }
    }
    func gridRow(_ cells: [String],header: Bool, tool: String? = nil) -> some View {
        HStack(spacing: 8) {
            ForEach(cells.indices, id: \.self) { i in
                HStack(spacing: 6) {
                    if i == 0 && !header { Image(systemName: "square.3.layers.3d").accessibilityHidden(true) }
                    VStack(alignment: i == 0 ? .leading : .trailing, spacing: 2) {
                        Text(cells[i]).font(header ? .caption.weight(.medium) : .system(size: 12,weight: i == 0 ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.65).help(cells[i])
                        if i == 0, let tool { Text(tool).font(.caption2).foregroundStyle(muted) }
                    }
                }.frame(maxWidth: .infinity,alignment: i == 0 ? .leading : .trailing)
            }
        }.padding(.horizontal,14).padding(.vertical,12).foregroundStyle(header ? muted : ink).background(header ? wash.opacity(0.7) : .white).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
