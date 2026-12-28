import SwiftUI
import AppKit
import DITCore

struct SettingsView: View {
    @ObservedObject var state: AppState

    var body: some View {
        let cap = HardwareAccelerator.shared.capabilities
        let logsPath = RunLog.defaultLogsDir().path

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBanner

                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) {
                        startupAndEngineCard
                        logsDirectoryCard(logsPath: logsPath)
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 16) {
                        reportsCenterCard
                        hardwareAndAboutCard(cap: cap)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var headerBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinenTheme.claySoft)
                    .frame(width: 38, height: 38)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(LinenTheme.clay)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("全局设置与归档中心")
                        .font(DITFont.semibold(15.5))
                        .foregroundColor(LinenTheme.ink)
                    LinenChip(
                        text: "v\(AppState.version) · 暖瓷白",
                        fg: LinenTheme.clay,
                        bg: LinenTheme.claySoft
                    )
                }
                Text("集中管理开机自动启动、导卡校验策略、PDF 报告周报导出以及运行日志与回滚脚本目录")
                    .font(DITFont.regular(11.5))
                    .foregroundColor(LinenTheme.ink2)
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .linenGlassCard(cornerRadius: 14, enableTilt: false, isSnapshotPreview: state.isSnapshotPreview)
    }

    // MARK: - Card 1: Startup & Offload Engine Defaults

    private var startupAndEngineCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            LinenSectionHeader("启动与导入引擎", en: "Startup & Copy") {
                LinenChip(
                    text: state.launchAtLoginEnabled ? "登录自启已开启" : "登录自启未开启",
                    fg: state.launchAtLoginEnabled ? LinenTheme.sageText : LinenTheme.ink2,
                    bg: state.launchAtLoginEnabled ? LinenTheme.sageSoft : LinenTheme.sunken,
                    dot: state.launchAtLoginEnabled ? LinenTheme.sage : LinenTheme.ink3
                )
            }

            // Launch at Login row
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("开机自动启动")
                        .font(DITFont.semibold(13))
                        .foregroundColor(LinenTheme.ink)
                    Text("登录 macOS 后自动驻留菜单栏，插卡即刻识别设备并准备归档")
                        .font(DITFont.regular(11))
                        .foregroundColor(LinenTheme.ink2)
                }

                Spacer()

                NanoButton(
                    state.launchAtLoginEnabled ? "已开启 · 点击关闭" : "开启开机自启",
                    variant: .secondary,
                    fullWidth: false,
                    statusDotColor: state.launchAtLoginEnabled ? LinenTheme.sage : LinenTheme.ink3
                ) {
                    state.onToggleLaunchAtLogin?()
                }
            }
            .padding(12)
            .background(LinenTheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LinenTheme.hair, lineWidth: 1)
            )

            // Default Hash Algorithm & 3GB Spot-Check Policy
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("默认校验摘要算法")
                            .font(DITFont.semibold(13))
                            .foregroundColor(LinenTheme.ink)
                        Text("多线程并发流式写入 · 累计每满 3 GB 自动执行首/中/尾轻量抽样校验")
                            .font(DITFont.regular(11))
                            .foregroundColor(LinenTheme.ink2)
                    }
                    Spacer()
                }

                BraunSegmentedControl(
                    items: HashAlgorithm.allCases.map {
                        BraunSegmentItem(value: $0, title: $0.displayName)
                    },
                    selection: state.hashAlgorithm,
                    style: .equalWidthTray,
                    isDisabled: state.isJobRunning
                ) { alg in
                    state.hashAlgorithm = alg
                }
            }
            .padding(12)
            .background(LinenTheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LinenTheme.hair, lineWidth: 1)
            )
        }
        .padding(16)
        .linenGlassCard(cornerRadius: 15, enableTilt: false, isSnapshotPreview: state.isSnapshotPreview)
    }

    // MARK: - Card 2: Offload Reports & Weekly PDF Center

    private var reportsCenterCard: some View {
        let count = state.reportRecords.count
        return VStack(alignment: .leading, spacing: 14) {
            LinenSectionHeader("拷卡报告与周报", en: "PDF Reports") {
                LinenChip(
                    text: "已归档 \(count) 条任务",
                    fg: LinenTheme.ink,
                    bg: LinenTheme.sunken
                )
            }

            Text("按拍摄日期、备注关键词或设备筛选历史导卡清单，生成带校验摘要的 PDF 拷卡报告或甲方客户周报。")
                .font(DITFont.regular(11.5))
                .foregroundColor(LinenTheme.ink2)
                .lineSpacing(2)

            HStack(spacing: 10) {
                NanoButton("打开报告筛选与导出", systemImage: "doc.text.magnifyingglass", variant: .primary, fullWidth: true) {
                    state.reportRecords = OffloadReportStore.shared.allRecords()
                    state.showReportSheet = true
                }

                NanoButton("导出本周周报 PDF", systemImage: "calendar.badge.clock", variant: .secondary, fullWidth: false) {
                    state.onExportWeeklyReportPDF?()
                }
            }
        }
        .padding(16)
        .linenGlassCard(cornerRadius: 15, enableTilt: false, isSnapshotPreview: state.isSnapshotPreview)
    }

    // MARK: - Card 3: Run Logs & Rollback Scripts

    private func logsDirectoryCard(logsPath: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LinenSectionHeader("运行日志与安全回滚", en: "Audit Logs") {
                NanoButton("打开日志目录", systemImage: "folder", variant: .secondary, fullWidth: false) {
                    state.onOpenLogs?()
                }
            }

            Text("每次导入均自动记录只读拷贝流水与一键回滚脚本（仅清理目标盘已生成副本，绝不触碰源存储卡）。")
                .font(DITFont.regular(11.5))
                .foregroundColor(LinenTheme.ink2)
                .lineSpacing(2)

            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(LinenTheme.ink2)
                Text(logsPath)
                    .font(DITFont.num(11, weight: .regular))
                    .foregroundColor(LinenTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(LinenTheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(LinenTheme.hair, lineWidth: 1)
            )
        }
        .padding(16)
        .linenGlassCard(cornerRadius: 15, enableTilt: false, isSnapshotPreview: state.isSnapshotPreview)
    }

    // MARK: - Card 4: Hardware Acceleration & About

    private func hardwareAndAboutCard(cap: HardwareCapabilities) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            LinenSectionHeader("硬件加速与版本", en: "Hardware & About") {
                LinenChip(
                    text: cap.hasMetalGPU ? "Metal GPU 就绪" : "CPU 渲染",
                    fg: cap.hasMetalGPU ? LinenTheme.sageText : LinenTheme.ink2,
                    bg: cap.hasMetalGPU ? LinenTheme.sageSoft : LinenTheme.sunken,
                    dot: cap.hasMetalGPU ? LinenTheme.sage : LinenTheme.ink3
                )
            }

            VStack(spacing: 8) {
                infoRow(label: "图形与色彩引擎", value: "\(cap.gpuName) · 33³ 3D LUT 单通加速")
                infoRow(label: "处理器并发规模", value: "\(cap.cpuBrand)（\(cap.performanceCPUCores)P / \(cap.totalCPUCores) 核）")
                infoRow(label: "视频硬件编解码", value: cap.supportsHardwareProRes ? "ProRes + HEVC 10-bit VideoToolbox" : "VideoToolbox 硬件加速")
                infoRow(label: "转码内核状态", value: state.handBrakeVersion ?? "AVFoundation + Metal 原生管线")
            }
            .padding(12)
            .background(LinenTheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LinenTheme.hair, lineWidth: 1)
            )
        }
        .padding(16)
        .linenGlassCard(cornerRadius: 15, enableTilt: false, isSnapshotPreview: state.isSnapshotPreview)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(DITFont.medium(11.5))
                .foregroundColor(LinenTheme.ink2)
            Spacer()
            Text(value)
                .font(DITFont.medium(11.5))
                .foregroundColor(LinenTheme.ink)
                .lineLimit(1)
        }
    }
}
