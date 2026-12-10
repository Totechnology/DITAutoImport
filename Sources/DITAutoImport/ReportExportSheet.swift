import SwiftUI
import DITCore

enum ReportDateFilter: String, CaseIterable, Identifiable {
    case all
    case today
    case thisWeek
    case last30Days

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .today: return "今日"
        case .thisWeek: return "本周"
        case .last30Days: return "近 30 天"
        }
    }

    func dateRange(now: Date = Date()) -> (start: Date?, end: Date?) {
        let cal = Calendar(identifier: .gregorian)
        let startOfToday = cal.startOfDay(for: now)
        switch self {
        case .all:
            return (nil, nil)
        case .today:
            return (startOfToday, now)
        case .thisWeek:
            let weekday = cal.component(.weekday, from: startOfToday)
            let daysFromMonday = (weekday + 5) % 7
            let monday = cal.date(byAdding: .day, value: -daysFromMonday, to: startOfToday) ?? startOfToday
            return (monday, now)
        case .last30Days:
            let d30 = cal.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday
            return (d30, now)
        }
    }
}

struct ReportExportSheet: View {
    @ObservedObject var state: AppState
    @State private var dateFilter: ReportDateFilter = .all
    @State private var searchText: String = ""
    @State private var selectedIDs: Set<UUID> = []

    private var filteredRecords: [OffloadReportRecord] {
        let range = dateFilter.dateRange()
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.reportRecords.filter { rec in
            if let s = range.start, rec.completedAt < s { return false }
            if let e = range.end, rec.completedAt > e { return false }
            if !q.isEmpty {
                let hay = "\(rec.deviceName) \(rec.volumeName) \(rec.note) \(rec.destinationPaths.joined(separator: " "))".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private var targetRecordsForTaskPDF: [OffloadReportRecord] {
        if selectedIDs.isEmpty {
            return filteredRecords
        }
        return filteredRecords.filter { selectedIDs.contains($0.id) }
    }

    private var totalFilteredBytes: Int64 {
        targetRecordsForTaskPDF.reduce(Int64(0)) { $0 + $1.totalBytes }
    }

    private var totalFilteredFiles: Int {
        targetRecordsForTaskPDF.reduce(0) { $0 + $1.totalFiles }
    }

    private var totalFilteredRetries: Int {
        targetRecordsForTaskPDF.reduce(0) { $0 + $1.retryCount }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(BraunTheme.braunOrange.opacity(0.13))
                        .frame(width: 34, height: 34)
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(BraunTheme.braunOrange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("拷卡报告与客户周报导出 (PDF)")
                        .font(DITFont.semibold(15.5))
                        .foregroundColor(BraunTheme.textPrimary)
                    Text("按任务或日期筛选历史台账，一键生成带哈希校验明细的归档 / 甲方交付 PDF")
                        .font(DITFont.regular(11.5))
                        .foregroundColor(BraunTheme.textSecondary)
                }
                Spacer()

                NanoButton("关闭", variant: .secondary) {
                    state.showReportSheet = false
                }
            }

            // Filter Bar
            HStack(spacing: 10) {
                BraunSegmentedControl(
                    items: ReportDateFilter.allCases.map { BraunSegmentItem(value: $0, title: $0.title) },
                    selection: dateFilter,
                    style: .compactPills
                ) { picked in
                    dateFilter = picked
                }

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundColor(BraunTheme.textSecondary)
                    if state.isSnapshotPreview {
                        Text(searchText.isEmpty ? "搜索设备 / 地点备注…" : searchText)
                            .font(DITFont.regular(12))
                            .foregroundColor(BraunTheme.textSecondary.opacity(0.75))
                            .frame(width: 170, alignment: .leading)
                    } else {
                        TextField("搜索设备 / 地点备注…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(DITFont.regular(12))
                            .frame(width: 170)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .recessedSlot(cornerRadius: 8)
            }

            // KPI Strip
            HStack(spacing: 10) {
                kpiTile("筛选任务", "\(targetRecordsForTaskPDF.count) 次", BraunTheme.textPrimary)
                kpiTile("归档文件", "\(totalFilteredFiles) 个", BraunTheme.textPrimary)
                kpiTile("总素材量", formatGB(totalFilteredBytes), BraunTheme.braunOrange)
                kpiTile("重拷拦截", "\(totalFilteredRetries) 次", totalFilteredRetries > 0 ? LinenTheme.clay : LinenTheme.sageText)
            }

            // Records Table
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(BraunTheme.slotFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(BraunTheme.borderLight, lineWidth: 1)
                    )

                if filteredRecords.isEmpty {
                    VStack(spacing: 6) {
                        Text("当前筛选条件下暂无已归档拷卡记录")
                            .font(DITFont.medium(13))
                            .foregroundColor(BraunTheme.textPrimary.opacity(0.7))
                        Text("完成一次导卡任务后会自动写入台账，可用于导出单次拷卡报告或客户周报")
                            .font(DITFont.regular(11.5))
                            .foregroundColor(BraunTheme.textSecondary)
                    }
                    .padding(24)
                } else if state.isSnapshotPreview {
                    VStack(spacing: 7) {
                        ForEach(filteredRecords.prefix(5)) { rec in
                            recordRow(rec)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(filteredRecords) { rec in
                                recordRow(rec)
                            }
                        }
                        .padding(10)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Footer Actions
            HStack(spacing: 10) {
                if !selectedIDs.isEmpty {
                    NanoButton("清除勾选 (\(selectedIDs.count))", variant: .secondary) {
                        selectedIDs.removeAll()
                    }
                } else {
                    Text("提示：不勾选默认导出当前筛选的全部 \(filteredRecords.count) 条任务")
                        .font(DITFont.regular(11))
                        .foregroundColor(BraunTheme.textSecondary)
                }

                Spacer()

                NanoButton("导出本周周报 PDF", systemImage: "calendar.badge.clock", variant: .secondary) {
                    state.onExportWeeklyReportPDF?()
                }

                NanoButton(
                    selectedIDs.isEmpty ? "导出拷卡报告 PDF" : "导出已选报告 PDF (\(selectedIDs.count))",
                    systemImage: "arrow.down.doc.fill",
                    variant: .primary,
                    isEnabled: !targetRecordsForTaskPDF.isEmpty
                ) {
                    let title = dateFilter == .all ? "DIT 安全拷卡与校验报告" : "DIT 拷卡报告（\(dateFilter.title)）"
                    state.onExportTaskReportPDF?(targetRecordsForTaskPDF, title)
                }
            }
        }
        .padding(20)
        .frame(width: 760, height: 540)
        .background(BraunTheme.windowBg)
    }

    private func kpiTile(_ label: String, _ value: String, _ valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(DITFont.regular(10.5))
                .foregroundColor(BraunTheme.textSecondary)
            Text(value)
                .font(DITFont.bold(15))
                .foregroundColor(valueColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .linenGlassCard(cornerRadius: 11, maxTilt: 6, isSnapshotPreview: state.isSnapshotPreview)
    }

    private func recordRow(_ rec: OffloadReportRecord) -> some View {
        let isChecked = selectedIDs.contains(rec.id)
        return Button(action: {
            if isChecked { selectedIDs.remove(rec.id) } else { selectedIDs.insert(rec.id) }
        }) {
            HStack(spacing: 10) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(isChecked ? BraunTheme.braunOrange : BraunTheme.textSecondary.opacity(0.6))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(rec.deviceName) · \(rec.note)")
                            .font(DITFont.semibold(12.5))
                            .foregroundColor(BraunTheme.textPrimary)
                        if rec.isMultiDestination {
                            Text("\(rec.destinationPaths.count) 盘备份")
                                .font(DITFont.semibold(9.5))
                                .foregroundColor(LinenTheme.slateText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LinenTheme.slateSoft)
                                .clipShape(Capsule())
                        }
                        if rec.retryCount > 0 {
                            Text("重拷×\(rec.retryCount)")
                                .font(DITFont.semibold(9.5))
                                .foregroundColor(LinenTheme.clay)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LinenTheme.claySoft)
                                .clipShape(Capsule())
                        }
                    }

                    Text("\(formatTimestamp(rec.completedAt)) · \(rec.totalFiles) 文件 · \(formatGB(rec.totalBytes)) · \(String(format: "%.0f MB/s", rec.averageSpeedMBps))")
                        .font(DITFont.regular(11))
                        .foregroundColor(BraunTheme.textSecondary)
                }

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(rec.verificationPassed ? BraunTheme.statusGreen : BraunTheme.alertRed)
                        .frame(width: 6.5, height: 6.5)
                    Text(rec.verificationPassed ? "\(rec.hashAlgorithm.shortName) 通过" : rec.status.rawValue)
                        .font(DITFont.semibold(11))
                        .foregroundColor(rec.verificationPassed ? BraunTheme.statusGreen : BraunTheme.alertRed)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .linenGlassCard(
                cornerRadius: 10,
                borderColor: isChecked ? LinenTheme.clay : nil,
                borderWidth: isChecked ? 1.5 : 1.0,
                maxTilt: 4.5,
                isSnapshotPreview: state.isSnapshotPreview
            )
        }
        .buttonStyle(.plain)
    }

    private func formatGB(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 0.01 { return String(format: "%.2f GB", gb) }
        return String(format: "%.1f MB", Double(bytes) / 1_000_000.0)
    }

    private func formatTimestamp(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: date)
    }
}
