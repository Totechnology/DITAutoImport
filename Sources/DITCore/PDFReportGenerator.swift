import Foundation
import CoreGraphics
import CoreText

public enum PDFReportError: Error, LocalizedError {
    case contextCreationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .contextCreationFailed(let path):
            return "无法创建 PDF 报告文件: \(path)"
        }
    }
}

/// Pure CoreGraphics + CoreText A4 Vector PDF Generator for Task Offload Reports & Client Weekly Reports.
public enum PDFReportGenerator {
    private static let pageW: CGFloat = 595.28 // A4 width pt
    private static let pageH: CGFloat = 841.89 // A4 height pt
    private static let marginX: CGFloat = 38
    private static let contentW: CGFloat = 595.28 - 76

    private struct PDFColor {
        let r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
        init(_ hex: UInt32, alpha: CGFloat = 1.0) {
            r = CGFloat((hex >> 16) & 0xFF) / 255.0
            g = CGFloat((hex >> 8) & 0xFF) / 255.0
            b = CGFloat(hex & 0xFF) / 255.0
            a = alpha
        }
        var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    }

    private static let bgCeramic = PDFColor(0xF6F4EF)
    private static let cardWhite = PDFColor(0xFFFFFF)
    private static let borderWarm = PDFColor(0xDCD7CD)
    private static let inkPrimary = PDFColor(0x171615)
    private static let inkSecondary = PDFColor(0x64605B)
    private static let braunOrange = PDFColor(0xEA580C)
    private static let braunOrangeSoft = PDFColor(0xFDECE2)
    private static let statusGreen = PDFColor(0x16A34A)
    private static let statusGreenSoft = PDFColor(0xE6F6EC)
    private static let alertRed = PDFColor(0xDC2626)
    private static let alertRedSoft = PDFColor(0xFDE8E8)
    private static let tealAccent = PDFColor(0x0D9488)

    // MARK: - Public API

    public static func exportTaskReportPDF(
        records: [OffloadReportRecord],
        title: String = "DIT 安全拷卡与校验报告",
        to url: URL
    ) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        let auxInfo: [CFString: Any] = [
            kCGPDFContextTitle: title,
            kCGPDFContextCreator: "DIT Auto Import v1.6.0"
        ]
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, auxInfo as CFDictionary) else {
            throw PDFReportError.contextCreationFailed(url.path)
        }

        var pageNum = 1
        var y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "生成时间：\(formatDateTime(Date())) · 源卡全程只读隔离")

        // KPI Summary Strip
        let totalFiles = records.reduce(0) { $0 + $1.totalFiles }
        let totalVerified = records.reduce(0) { $0 + $1.verifiedFiles }
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.totalBytes }
        let totalRetries = records.reduce(0) { $0 + $1.retryCount }
        let avgSpeed = averageSpeed(of: records)
        let passRate = totalFiles > 0 ? (Double(totalVerified) / Double(totalFiles) * 100.0) : 100.0

        y = drawKPIRow(ctx, y: y, items: [
            ("任务总数", "\(records.count) 次", inkPrimary),
            ("总文件数", "\(totalFiles) 个", inkPrimary),
            ("总归档容量", formatBytesGB(totalBytes), braunOrange),
            ("平均速率", String(format: "%.1f MB/s", avgSpeed), tealAccent),
            ("哈希校验率", String(format: "%.1f%%", passRate), statusGreen),
            ("自动重拷", "\(totalRetries) 次", totalRetries > 0 ? braunOrange : inkSecondary)
        ])

        y += 14
        y = drawSectionHeader(ctx, y: y, title: "拷卡任务明细清单", badge: "共 \(records.count) 条记录")

        if records.isEmpty {
            y = drawEmptyBox(ctx, y: y, text: "当前筛选条件下暂无拷卡任务记录")
        } else {
            y = drawTaskTableHeader(ctx, y: y)
            for (idx, rec) in records.enumerated() {
                if y + 48 > pageH - 56 {
                    endPage(ctx, pageNum: pageNum)
                    pageNum += 1
                    y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "续页 · 拷卡任务明细")
                    y = drawTaskTableHeader(ctx, y: y)
                }
                y = drawTaskTableRow(ctx, y: y, rec: rec, isStriped: idx % 2 == 1)
            }
        }

        // Single-task detailed file checksum appendix
        if records.count == 1, let single = records.first, !single.fileSummaries.isEmpty {
            if y + 90 > pageH - 56 {
                endPage(ctx, pageNum: pageNum)
                pageNum += 1
                y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "文件级哈希校验明细 · \(single.deviceName) (\(single.note))")
            } else {
                y += 18
            }
            y = drawSectionHeader(ctx, y: y, title: "文件级哈希校验清单（\(single.hashAlgorithm.shortName)）", badge: "\(single.fileSummaries.count) 个文件")
            y = drawFileTableHeader(ctx, y: y)
            for (idx, f) in single.fileSummaries.enumerated() {
                if y + 22 > pageH - 52 {
                    endPage(ctx, pageNum: pageNum)
                    pageNum += 1
                    y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "续页 · 文件级哈希校验清单")
                    y = drawFileTableHeader(ctx, y: y)
                }
                y = drawFileTableRow(ctx, y: y, file: f, isStriped: idx % 2 == 1)
            }
        }

        // Client Sign-off Box
        if y + 66 > pageH - 46 {
            endPage(ctx, pageNum: pageNum)
            pageNum += 1
            y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "归档确认签收")
        } else {
            y += 16
        }
        drawSignoffBox(ctx, y: y, note: "本报告由 DIT Auto Import 自动生成，所有文件拷贝前后均完成逐字节哈希比对与落盘复核。")
        endPage(ctx, pageNum: pageNum)
        ctx.closePDF()
    }

    public static func exportWeeklyReportPDF(
        records: [OffloadReportRecord],
        weekStart: Date,
        weekEnd: Date,
        to url: URL
    ) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        let title = "DIT 素材归档周报（客户与归档交付版）"
        let rangeStr = "\(formatDateOnly(weekStart)) 至 \(formatDateOnly(weekEnd))"
        let auxInfo: [CFString: Any] = [
            kCGPDFContextTitle: "\(title) \(rangeStr)",
            kCGPDFContextCreator: "DIT Auto Import v1.6.0"
        ]
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, auxInfo as CFDictionary) else {
            throw PDFReportError.contextCreationFailed(url.path)
        }

        var pageNum = 1
        var y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "统计周期：\(rangeStr) · 生成于 \(formatDateTime(Date()))")

        let totalFiles = records.reduce(0) { $0 + $1.totalFiles }
        let totalVerified = records.reduce(0) { $0 + $1.verifiedFiles }
        let totalBytes = records.reduce(Int64(0)) { $0 + $1.totalBytes }
        let multiCount = records.filter(\.isMultiDestination).count
        let multiRate = records.isEmpty ? 0.0 : (Double(multiCount) / Double(records.count) * 100.0)
        let totalRetries = records.reduce(0) { $0 + $1.retryCount }
        let passRate = totalFiles > 0 ? (Double(totalVerified) / Double(totalFiles) * 100.0) : 100.0

        y = drawKPIRow(ctx, y: y, items: [
            ("本周任务", "\(records.count) 次", inkPrimary),
            ("本周素材量", formatBytesGB(totalBytes), braunOrange),
            ("归档文件", "\(totalFiles) 个", inkPrimary),
            ("多盘备份率", String(format: "%.0f%%", multiRate), tealAccent),
            ("校验通过率", String(format: "%.1f%%", passRate), statusGreen),
            ("错误拦截重拷", "\(totalRetries) 次", totalRetries > 0 ? braunOrange : statusGreen)
        ])

        // Breakdown Charts (By Camera Device & By Day of Week)
        y += 14
        y = drawWeeklyCharts(ctx, y: y, records: records, weekStart: weekStart)

        y += 14
        y = drawSectionHeader(ctx, y: y, title: "本周全部拷卡任务台账", badge: "\(records.count) 条任务")
        if records.isEmpty {
            y = drawEmptyBox(ctx, y: y, text: "本周（\(rangeStr)）暂无已完成拷卡任务记录")
        } else {
            y = drawTaskTableHeader(ctx, y: y)
            for (idx, rec) in records.enumerated() {
                if y + 48 > pageH - 56 {
                    endPage(ctx, pageNum: pageNum)
                    pageNum += 1
                    y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "续页 · 周报任务台账（\(rangeStr)）")
                    y = drawTaskTableHeader(ctx, y: y)
                }
                y = drawTaskTableRow(ctx, y: y, rec: rec, isStriped: idx % 2 == 1)
            }
        }

        if y + 66 > pageH - 46 {
            endPage(ctx, pageNum: pageNum)
            pageNum += 1
            y = beginPage(ctx, pageNum: pageNum, title: title, subtitle: "周报签收确认")
        } else {
            y += 16
        }
        drawSignoffBox(ctx, y: y, note: "甲方 / 制片确认：以上素材均已按规范完成多路径归档及哈希校验，可直接交付后期剪辑与长期冷备。")
        endPage(ctx, pageNum: pageNum)
        ctx.closePDF()
    }

    // MARK: - Page Framing (Top-Down Flipped Space)

    private static func beginPage(_ ctx: CGContext, pageNum: Int, title: String, subtitle: String) -> CGFloat {
        ctx.beginPDFPage(nil)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: pageH)
        ctx.scaleBy(x: 1, y: -1)

        // Subtle warm ceramic header band
        fillRect(ctx, CGRect(x: 0, y: 0, width: pageW, height: 88), color: bgCeramic)
        fillRect(ctx, CGRect(x: 0, y: 0, width: pageW, height: 4), color: braunOrange)
        fillRect(ctx, CGRect(x: 0, y: 88, width: pageW, height: 1), color: borderWarm)

        // Brand tag + title
        drawText(ctx, "BRAUN · PRECISION DIT ARCHIVE", origin: CGPoint(x: marginX, y: 16), width: 320, align: .left, font: makeFont("Menlo-Bold", size: 8.5), color: braunOrange)
        drawText(ctx, "DIT Auto Import v1.6", origin: CGPoint(x: pageW - marginX - 180, y: 15), width: 180, align: .right, font: makeFont("PingFangSC-Semibold", size: 10), color: inkSecondary)

        drawText(ctx, title, origin: CGPoint(x: marginX, y: 31), width: contentW, align: .left, font: makeFont("PingFangSC-Semibold", size: 17), color: inkPrimary)
        drawText(ctx, subtitle, origin: CGPoint(x: marginX, y: 58), width: contentW, align: .left, font: makeFont("PingFangSC-Regular", size: 9.5), color: inkSecondary)

        return 104
    }

    private static func endPage(_ ctx: CGContext, pageNum: Int) {
        fillRect(ctx, CGRect(x: marginX, y: pageH - 34, width: contentW, height: 0.8), color: borderWarm)
        drawText(ctx, "DIT Auto Import · Source Read-Only · Hash Verified Archive Report", origin: CGPoint(x: marginX, y: pageH - 25), width: 360, align: .left, font: makeFont("Menlo-Regular", size: 8), color: inkSecondary)
        drawText(ctx, "第 \(pageNum) 页", origin: CGPoint(x: pageW - marginX - 80, y: pageH - 26), width: 80, align: .right, font: makeFont("PingFangSC-Regular", size: 8.5), color: inkSecondary)
        ctx.restoreGState()
        ctx.endPDFPage()
    }

    // MARK: - Components

    private static func drawKPIRow(_ ctx: CGContext, y: CGFloat, items: [(String, String, PDFColor)]) -> CGFloat {
        let gap: CGFloat = 8
        let cardW = (contentW - gap * CGFloat(items.count - 1)) / CGFloat(items.count)
        let cardH: CGFloat = 52
        for (idx, item) in items.enumerated() {
            let x = marginX + CGFloat(idx) * (cardW + gap)
            let rect = CGRect(x: x, y: y, width: cardW, height: cardH)
            drawRoundedRect(ctx, rect: rect, radius: 6, fill: bgCeramic, stroke: borderWarm, lineWidth: 0.8)
            drawText(ctx, item.0, origin: CGPoint(x: x + 7, y: y + 9), width: cardW - 14, align: .left, font: makeFont("PingFangSC-Regular", size: 8.5), color: inkSecondary)
            drawText(ctx, item.1, origin: CGPoint(x: x + 7, y: y + 25), width: cardW - 14, align: .left, font: makeFont("PingFangSC-Semibold", size: 12.5), color: item.2)
        }
        return y + cardH
    }

    private static func drawSectionHeader(_ ctx: CGContext, y: CGFloat, title: String, badge: String) -> CGFloat {
        fillRect(ctx, CGRect(x: marginX, y: y + 3, width: 3.5, height: 13), color: braunOrange)
        drawText(ctx, title, origin: CGPoint(x: marginX + 9, y: y + 1), width: 360, align: .left, font: makeFont("PingFangSC-Semibold", size: 11.5), color: inkPrimary)
        drawText(ctx, badge, origin: CGPoint(x: pageW - marginX - 150, y: y + 3), width: 150, align: .right, font: makeFont("PingFangSC-Regular", size: 9), color: inkSecondary)
        return y + 22
    }

    private static func drawEmptyBox(_ ctx: CGContext, y: CGFloat, text: String) -> CGFloat {
        let rect = CGRect(x: marginX, y: y, width: contentW, height: 48)
        drawRoundedRect(ctx, rect: rect, radius: 6, fill: bgCeramic, stroke: borderWarm, lineWidth: 0.8)
        drawText(ctx, text, origin: CGPoint(x: marginX, y: y + 17), width: contentW, align: .center, font: makeFont("PingFangSC-Regular", size: 10), color: inkSecondary)
        return y + 56
    }

    private static func drawTaskTableHeader(_ ctx: CGContext, y: CGFloat) -> CGFloat {
        let rect = CGRect(x: marginX, y: y, width: contentW, height: 22)
        drawRoundedRect(ctx, rect: rect, radius: 4, fill: inkPrimary, stroke: nil, lineWidth: 0)
        let f = makeFont("PingFangSC-Semibold", size: 8.5)
        drawText(ctx, "日期时间", origin: CGPoint(x: marginX + 6, y: y + 5), width: 78, align: .left, font: f, color: cardWhite)
        drawText(ctx, "设备 / 备注", origin: CGPoint(x: marginX + 86, y: y + 5), width: 112, align: .left, font: f, color: cardWhite)
        drawText(ctx, "备份目标路径", origin: CGPoint(x: marginX + 200, y: y + 5), width: 148, align: .left, font: f, color: cardWhite)
        drawText(ctx, "文件 / 容量", origin: CGPoint(x: marginX + 350, y: y + 5), width: 74, align: .left, font: f, color: cardWhite)
        drawText(ctx, "哈希校验", origin: CGPoint(x: marginX + 426, y: y + 5), width: 92, align: .left, font: f, color: cardWhite)
        return y + 24
    }

    private static func drawTaskTableRow(_ ctx: CGContext, y: CGFloat, rec: OffloadReportRecord, isStriped: Bool) -> CGFloat {
        let h: CGFloat = 38
        let rect = CGRect(x: marginX, y: y, width: contentW, height: h)
        fillRect(ctx, rect, color: isStriped ? bgCeramic : cardWhite)
        fillRect(ctx, CGRect(x: marginX, y: y + h - 0.6, width: contentW, height: 0.6), color: borderWarm)

        let fReg = makeFont("PingFangSC-Regular", size: 8.2)
        let fBold = makeFont("PingFangSC-Semibold", size: 8.5)
        let fMono = makeFont("Menlo-Regular", size: 7.5)

        drawText(ctx, formatShortDate(rec.completedAt), origin: CGPoint(x: marginX + 6, y: y + 6), width: 76, align: .left, font: fMono, color: inkPrimary)
        drawText(ctx, String(format: "%.1fs · %.0fMB/s", rec.durationSeconds, rec.averageSpeedMBps), origin: CGPoint(x: marginX + 6, y: y + 20), width: 76, align: .left, font: fMono, color: inkSecondary)

        drawText(ctx, truncate(rec.deviceName, maxChars: 14), origin: CGPoint(x: marginX + 86, y: y + 6), width: 110, align: .left, font: fBold, color: inkPrimary)
        drawText(ctx, truncate("\(rec.note) (\(rec.volumeName))", maxChars: 16), origin: CGPoint(x: marginX + 86, y: y + 20), width: 110, align: .left, font: fReg, color: inkSecondary)

        let destSummary = rec.destinationPaths.enumerated().map { idx, p in
            let tag = idx == 0 ? "A" : (idx == 1 ? "B" : "C")
            let name = URL(fileURLWithPath: p).lastPathComponent
            return "\(tag):\(name)"
        }.joined(separator: " + ")
        drawText(ctx, truncate(destSummary, maxChars: 26), origin: CGPoint(x: marginX + 200, y: y + 6), width: 146, align: .left, font: fBold, color: rec.isMultiDestination ? tealAccent : inkPrimary)
        drawText(ctx, rec.isMultiDestination ? "\(rec.destinationPaths.count) 路径同步备份" : "单路径归档", origin: CGPoint(x: marginX + 200, y: y + 20), width: 146, align: .left, font: fReg, color: inkSecondary)

        drawText(ctx, "\(rec.totalFiles) 文件", origin: CGPoint(x: marginX + 350, y: y + 6), width: 72, align: .left, font: fBold, color: inkPrimary)
        drawText(ctx, formatBytesGB(rec.totalBytes), origin: CGPoint(x: marginX + 350, y: y + 20), width: 72, align: .left, font: fMono, color: inkSecondary)

        let ok = rec.verificationPassed
        let statusStr = ok ? "✓ \(rec.hashAlgorithm.shortName) 通过" : "✕ \(rec.status.rawValue)"
        drawText(ctx, statusStr, origin: CGPoint(x: marginX + 426, y: y + 6), width: 92, align: .left, font: fBold, color: ok ? statusGreen : alertRed)
        let retryNote = rec.retryCount > 0 ? "重拷修复 \(rec.retryCount) 次" : (rec.rec709ExportedCount > 0 ? "含 -709- ×\(rec.rec709ExportedCount)" : "0 错误")
        drawText(ctx, retryNote, origin: CGPoint(x: marginX + 426, y: y + 20), width: 92, align: .left, font: fReg, color: rec.retryCount > 0 ? braunOrange : inkSecondary)

        return y + h
    }

    private static func drawFileTableHeader(_ ctx: CGContext, y: CGFloat) -> CGFloat {
        let rect = CGRect(x: marginX, y: y, width: contentW, height: 19)
        drawRoundedRect(ctx, rect: rect, radius: 4, fill: bgCeramic, stroke: borderWarm, lineWidth: 0.7)
        let f = makeFont("PingFangSC-Semibold", size: 8)
        drawText(ctx, "文件名", origin: CGPoint(x: marginX + 6, y: y + 4), width: 180, align: .left, font: f, color: inkPrimary)
        drawText(ctx, "体积", origin: CGPoint(x: marginX + 190, y: y + 4), width: 65, align: .left, font: f, color: inkPrimary)
        drawText(ctx, "校验哈希值", origin: CGPoint(x: marginX + 260, y: y + 4), width: 190, align: .left, font: f, color: inkPrimary)
        drawText(ctx, "校验状态", origin: CGPoint(x: marginX + 454, y: y + 4), width: 60, align: .right, font: f, color: inkPrimary)
        return y + 21
    }

    private static func drawFileTableRow(_ ctx: CGContext, y: CGFloat, file: OffloadFileSummary, isStriped: Bool) -> CGFloat {
        let h: CGFloat = 18
        fillRect(ctx, CGRect(x: marginX, y: y, width: contentW, height: h), color: isStriped ? bgCeramic : cardWhite)
        let fMono = makeFont("Menlo-Regular", size: 7.4)
        let fReg = makeFont("PingFangSC-Regular", size: 7.8)
        drawText(ctx, truncate(file.fileName, maxChars: 30), origin: CGPoint(x: marginX + 6, y: y + 4), width: 180, align: .left, font: fReg, color: inkPrimary)
        drawText(ctx, formatBytesMB(file.size), origin: CGPoint(x: marginX + 190, y: y + 4), width: 65, align: .left, font: fMono, color: inkSecondary)
        drawText(ctx, truncate(file.hash, maxChars: 34), origin: CGPoint(x: marginX + 260, y: y + 4), width: 190, align: .left, font: fMono, color: inkSecondary)
        let st = file.verified ? (file.retries > 0 ? "重拷通过(\(file.retries))" : "✓ 通过") : "✕ 失败"
        drawText(ctx, st, origin: CGPoint(x: marginX + 448, y: y + 4), width: 66, align: .right, font: fReg, color: file.verified ? statusGreen : alertRed)
        return y + h
    }

    private static func drawWeeklyCharts(_ ctx: CGContext, y: CGFloat, records: [OffloadReportRecord], weekStart: Date) -> CGFloat {
        let boxH: CGFloat = 132
        let halfW = (contentW - 12) * 0.5

        // Left: Capacity by Device
        let leftRect = CGRect(x: marginX, y: y, width: halfW, height: boxH)
        drawRoundedRect(ctx, rect: leftRect, radius: 6, fill: cardWhite, stroke: borderWarm, lineWidth: 0.8)
        drawText(ctx, "按机型素材量分布", origin: CGPoint(x: leftRect.minX + 10, y: y + 9), width: halfW - 20, align: .left, font: makeFont("PingFangSC-Semibold", size: 9.5), color: inkPrimary)

        var byDevice: [String: Int64] = [:]
        for r in records { byDevice[r.deviceName, default: 0] += r.totalBytes }
        let topDevices = byDevice.sorted { $0.value > $1.value }.prefix(4)
        let maxDevBytes = max(1, topDevices.first?.value ?? 1)

        if topDevices.isEmpty {
            drawText(ctx, "暂无数据", origin: CGPoint(x: leftRect.minX, y: y + 58), width: halfW, align: .center, font: makeFont("PingFangSC-Regular", size: 9), color: inkSecondary)
        } else {
            for (idx, pair) in topDevices.enumerated() {
                let rowY = y + 32 + CGFloat(idx) * 23
                drawText(ctx, truncate(pair.key, maxChars: 11), origin: CGPoint(x: leftRect.minX + 10, y: rowY), width: 72, align: .left, font: makeFont("PingFangSC-Regular", size: 8), color: inkPrimary)
                let barMaxW = halfW - 146
                let frac = CGFloat(Double(pair.value) / Double(maxDevBytes))
                drawRoundedRect(ctx, rect: CGRect(x: leftRect.minX + 84, y: rowY + 3, width: barMaxW, height: 8), radius: 4, fill: bgCeramic, stroke: nil, lineWidth: 0)
                drawRoundedRect(ctx, rect: CGRect(x: leftRect.minX + 84, y: rowY + 3, width: max(6, barMaxW * frac), height: 8), radius: 4, fill: braunOrange, stroke: nil, lineWidth: 0)
                drawText(ctx, formatBytesGB(pair.value), origin: CGPoint(x: leftRect.maxX - 58, y: rowY), width: 48, align: .right, font: makeFont("Menlo-Regular", size: 7.5), color: inkSecondary)
            }
        }

        // Right: Daily Offload Volume (Mon..Sun)
        let rightRect = CGRect(x: marginX + halfW + 12, y: y, width: halfW, height: boxH)
        drawRoundedRect(ctx, rect: rightRect, radius: 6, fill: cardWhite, stroke: borderWarm, lineWidth: 0.8)
        drawText(ctx, "每日拷卡容量趋势（周一至周日）", origin: CGPoint(x: rightRect.minX + 10, y: y + 9), width: halfW - 20, align: .left, font: makeFont("PingFangSC-Semibold", size: 9.5), color: inkPrimary)

        let dayLabels = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        var dayBytes = [Int64](repeating: 0, count: 7)
        let cal = Calendar(identifier: .gregorian)
        for r in records {
            let diff = cal.dateComponents([.day], from: cal.startOfDay(for: weekStart), to: cal.startOfDay(for: r.completedAt)).day ?? -1
            if diff >= 0 && diff < 7 {
                dayBytes[diff] += r.totalBytes
            }
        }
        let maxDayBytes = max(1, dayBytes.max() ?? 1)
        let colW = (halfW - 24) / 7.0
        let maxBarH: CGFloat = 68
        for i in 0..<7 {
            let cx = rightRect.minX + 12 + CGFloat(i) * colW
            let barW: CGFloat = 16
            let bx = cx + (colW - barW) * 0.5
            let frac = CGFloat(Double(dayBytes[i]) / Double(maxDayBytes))
            let bh = dayBytes[i] > 0 ? max(6, maxBarH * frac) : 3
            let baseBottom = y + boxH - 24
            drawRoundedRect(ctx, rect: CGRect(x: bx, y: baseBottom - maxBarH, width: barW, height: maxBarH), radius: 3, fill: bgCeramic, stroke: nil, lineWidth: 0)
            drawRoundedRect(ctx, rect: CGRect(x: bx, y: baseBottom - bh, width: barW, height: bh), radius: 3, fill: dayBytes[i] > 0 ? tealAccent : borderWarm, stroke: nil, lineWidth: 0)
            drawText(ctx, dayLabels[i], origin: CGPoint(x: cx, y: baseBottom + 4), width: colW, align: .center, font: makeFont("PingFangSC-Regular", size: 7.5), color: inkSecondary)
        }

        return y + boxH
    }

    private static func drawSignoffBox(_ ctx: CGContext, y: CGFloat, note: String) {
        let rect = CGRect(x: marginX, y: y, width: contentW, height: 50)
        drawRoundedRect(ctx, rect: rect, radius: 6, fill: statusGreenSoft, stroke: statusGreen, lineWidth: 0.7)
        drawText(ctx, "✓ 归档与校验声明", origin: CGPoint(x: rect.minX + 12, y: y + 8), width: 200, align: .left, font: makeFont("PingFangSC-Semibold", size: 9.5), color: statusGreen)
        drawText(ctx, note, origin: CGPoint(x: rect.minX + 12, y: y + 24), width: rect.width - 24, align: .left, font: makeFont("PingFangSC-Regular", size: 8.5), color: inkPrimary)
    }

    // MARK: - Drawing Primitives (Upright inside Y-flipped Space)

    private enum Align { case left, center, right }

    private static func makeFont(_ name: String, size: CGFloat) -> CTFont {
        CTFontCreateWithName(name as CFString, size, nil)
    }

    private static func fillRect(_ ctx: CGContext, _ rect: CGRect, color: PDFColor) {
        ctx.setFillColor(color.cg)
        ctx.fill(rect)
    }

    private static func drawRoundedRect(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: PDFColor, stroke: PDFColor?, lineWidth: CGFloat) {
        let r = min(radius, min(rect.width, rect.height) * 0.5)
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(fill.cg)
        ctx.fillPath()
        if let stroke = stroke, lineWidth > 0 {
            ctx.addPath(path)
            ctx.setStrokeColor(stroke.cg)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
        }
    }

    private static func drawText(_ ctx: CGContext, _ text: String, origin: CGPoint, width: CGFloat, align: Align, font: CTFont, color: PDFColor) {
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color.cg
        ]
        guard let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lw = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let xPos: CGFloat
        switch align {
        case .left: xPos = origin.x
        case .center: xPos = origin.x + (width - lw) * 0.5
        case .right: xPos = origin.x + (width - lw)
        }
        let baselineY = origin.y + ascent

        ctx.saveGState()
        ctx.translateBy(x: xPos, y: baselineY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - Formatting Helpers

    private static func averageSpeed(of records: [OffloadReportRecord]) -> Double {
        let valid = records.filter { $0.averageSpeedMBps > 0 }
        guard !valid.isEmpty else { return 0 }
        return valid.reduce(0.0) { $0 + $1.averageSpeedMBps } / Double(valid.count)
    }

    private static func formatBytesGB(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 1000 { return String(format: "%.2f TB", gb / 1000.0) }
        if gb >= 0.01 { return String(format: "%.2f GB", gb) }
        return String(format: "%.1f MB", Double(bytes) / 1_000_000.0)
    }

    private static func formatBytesMB(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000.0
        if mb >= 1000 { return String(format: "%.2f GB", mb / 1000.0) }
        if mb >= 0.1 { return String(format: "%.1f MB", mb) }
        return String(format: "%.1f KB", Double(bytes) / 1_000.0)
    }

    private static func formatDateTime(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df.string(from: d)
    }

    private static func formatDateOnly(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: d)
    }

    private static func formatShortDate(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: d)
    }

    private static func truncate(_ s: String, maxChars: Int) -> String {
        if s.count <= maxChars { return s }
        return String(s.prefix(max(1, maxChars - 1))) + "…"
    }
}
