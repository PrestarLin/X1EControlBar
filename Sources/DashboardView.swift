import SwiftUI

/// X1EControlBar v1.4.0 现代化控制面板主视图（同时适配菜单栏 Popover 与独立悬浮窗）
struct DashboardView: View {
    @ObservedObject var store: TelemetryStore
    var useScrollView: Bool = true
    @State private var showAdvancedTuning: Bool = false

    private static let cpuModeOptions: [(tag: Int, title: String)] = [
        (-3, "gov=3（默认三簇动态超频）"),
        (-1, "gov=1（全局闲时降频）"),
        (998400, "定频 1.00 GHz（极端静音）"),
        (1670400, "定频 1.67 GHz（安静办公）"),
        (2515200, "定频 2.52 GHz（均衡性能）"),
        (3417600, "定频 3.42 GHz（全速输出）")
    ]

    private static let thermalLimitOptions: [Int] = [75, 80, 85, 95]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 6)

            if !store.isExpanded {
                Divider().opacity(0.5)
                compactContent
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            } else {
                tabSwitcher
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)

                Divider().opacity(0.5)

                if useScrollView {
                    ScrollView(.vertical, showsIndicators: false) {
                        cardsStack
                    }
                    .frame(maxHeight: 720)
                } else {
                    cardsStack
                }
            }

            Divider().opacity(0.5)

            footerBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(width: 420)
        .background {
            if useScrollView {
                Rectangle().fill(.ultraThinMaterial)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.12, green: 0.13, blue: 0.16), Color(red: 0.09, green: 0.10, blue: 0.13)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    /// 收起态：只有两行迷你图表（CPU 功率曲线 + GPU 频率曲线）+ 一行关键读数
    private var compactContent: some View {
        VStack(spacing: 10) {
            miniChart(title: "CPU 功率",
                      value: String(format: "%.1f W", store.cpuPower.totalWatts),
                      tint: .cyan,
                      series: store.powerHistory.map { $0.cpuWatts },
                      unitCap: max(8.0, (store.powerHistory.map { $0.cpuWatts }.max() ?? 8.0) * 1.15))
            miniChart(title: "GPU 频率",
                      value: store.thermal.gpuCurMhz > 0 ? "\(store.thermal.gpuCurMhz) MHz" : "-- MHz",
                      tint: .purple,
                      series: store.gpuHistoryMhz.map { Double($0) },
                      unitCap: 1400)

            HStack(spacing: 8) {
                compactStat("SoC", store.thermal.tsensValid ? String(format: "%.0f°C", store.thermal.maxTempC) : "--", .orange)
                compactStat("风扇", store.thermal.ecFanRpm >= 0 ? "\(store.thermal.ecFanRpm)" : "--", .blue)
                compactStat("内存", store.system.memValid ? "\(Int(store.system.memUsedPct.rounded()))%" : "--", .indigo)
                compactStat("网速", store.system.netValid ? X1EFormat.rate(store.system.rxBps) : "--", .cyan)
            }
        }
    }

    private func compactStat(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func miniChart(title: String, value: String, tint: Color, series: [Double],
                           unitCap: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            MiniSparkline(values: series, tint: tint, unitCap: unitCap)
                .frame(height: 34)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    /// 自绘分段控件（比系统 NSSegmentedControl 更贴合磨砂卡片风格，且可离屏渲染）
    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(TelemetryStore.DashboardTab.allCases) { tab in
                let selected = store.activeTab == tab
                Button {
                    store.activeTab = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Color.primary.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var cardsStack: some View {
        VStack(spacing: 10) {
            if let errorMsg = store.lastErrorMessage, !errorMsg.isEmpty {
                errorBanner(message: errorMsg)
            }

            switch store.activeTab {
            case .overview:
                summaryStrip
                PowerCurveView(store: store)
                thermalControlCard
                batteryControlCard
                advancedDrawerCard
            case .system:
                SystemPanelsView(system: store.system)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    /// 总览顶部“一眼看全”摘要：CPU 功率 · 风扇 · SoC 温度 · 电量
    private var summaryStrip: some View {
        let fanText = store.thermal.ecFanRpm >= 0 ? "\(store.thermal.ecFanRpm)" : "--"
        let socText = store.thermal.tsensValid ? String(format: "%.0f", store.thermal.maxTempC) : "--"
        let powerText = String(format: "%.1f", store.cpuPower.totalWatts)
        let batteryText = "\(store.battery.percent)"
        let sys = store.system
        let cpuText = sys.cpuValid ? String(format: "%.0f", sys.cpuTotalPct) : "--"
        let memText = sys.memValid ? "\(Int(sys.memUsedPct.rounded()))" : "--"
        let gpuText = sys.gpuValid ? "\(sys.gpuFreqMhz)" : "--"
        let netText = sys.netValid ? X1EFormat.rate(sys.rxBps) : "--"
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                summaryPill(icon: "bolt.fill", value: "\(powerText)", unit: "W CPU", tint: .cyan)
                summaryPill(icon: "fanblades.fill", value: fanText, unit: "RPM", tint: .blue)
                summaryPill(icon: "thermometer.medium", value: socText, unit: "°C", tint: .orange)
                summaryPill(icon: "battery.75percent", value: batteryText, unit: "%", tint: .green)
            }
            HStack(spacing: 8) {
                summaryPill(icon: "cpu", value: cpuText, unit: "% CPU", tint: .teal)
                summaryPill(icon: "memorychip", value: memText, unit: "% 内存", tint: .indigo)
                summaryPill(icon: "cube.transparent", value: gpuText, unit: "MHz GPU", tint: .purple)
                summaryPill(icon: "arrow.down.circle", value: netText.replacingOccurrences(of: " B/s", with: "").replacingOccurrences(of: "/s", with: ""), unit: "网速", tint: .cyan)
            }
        }
    }

    private func summaryPill(icon: String, value: String, unit: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(unit)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: - 顶栏

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.56, blue: 0.96), Color(red: 0.20, green: 0.78, blue: 0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("Yoga Slim 7x 控制台")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("v1.5")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    if store.isDemoMode {
                        Text("DEMO")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                    }
                }
                Text(store.isAutoQuietActive ? store.autoStage.rawValue : "手动调频模式")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // 展开 / 收起完整面板（小窗 ↔ 全尺寸）
            Button {
                store.actionDelegate?.handleToggleExpanded()
            } label: {
                Image(systemName: store.isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.isExpanded ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(store.isExpanded ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help(store.isExpanded ? "收起为迷你图表" : "展开完整仪表盘")

            // 一键弹出 / 收回独立置顶悬浮窗
            Button {
                store.actionDelegate?.handleToggleDetachedWindow()
            } label: {
                Image(systemName: store.isDetachedWindowOpen ? "pin.fill" : "macwindow.on.rectangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.isDetachedWindowOpen ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(store.isDetachedWindowOpen ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help(store.isDetachedWindowOpen ? "关闭独立悬浮窗" : "弹出为独立置顶悬浮窗实时盯盘")

            // 立即刷新
            Button {
                store.actionDelegate?.handleManualRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help("立即刷新全部遥测数据")
        }
    }

    // MARK: - 散热与 EC63-quiet55 协同控制卡片

    private var thermalControlCard: some View {
        let t = store.thermal
        let hasEcSysctl = (t.ecModeRaw >= 0)
        let currentEcMode = EcFanMode(rawValue: Int32(t.ecModeRaw))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("散热与 EC63-quiet55 协同温控", systemImage: "fanblades.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let mode = currentEcMode {
                    Text("EC \(mode.shortLabel)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ecModeColor(mode))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ecModeColor(mode).opacity(0.14)))
                }
            }

            // 双核心状态指标块：风扇转速 + 温度
            HStack(spacing: 8) {
                fanStatusBox(t: t, mode: currentEcMode)
                tempStatusBox(t: t)
            }

            // ❄️ 一键速冷至静音停转
            quickCoolButton(hasEcSysctl: hasEcSysctl, t: t)

            // 情景预设 2x2 网格
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(ThermalProfilePreset.allCases) { profile in
                    let isActive = (store.matchedProfile == profile)
                    Button {
                        store.actionDelegate?.handleSelectThermalProfile(profile)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: profile.symbolName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(profile.shortTitle)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(profile.cardSubtitle)
                                    .font(.system(size: 9.5, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isActive ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isActive ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.06), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // EC 曲线三段切换 + 高温自动联动开关
            VStack(spacing: 7) {
                HStack(spacing: 5) {
                    ForEach(EcFanMode.allCases) { mode in
                        let isSelected = (currentEcMode == mode)
                        Button {
                            store.actionDelegate?.handleSelectEcFanMode(mode)
                        } label: {
                            Text(mode.shortLabel)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? ecModeColor(mode) : (hasEcSysctl ? Color.secondary : Color.secondary.opacity(0.45)))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? ecModeColor(mode).opacity(0.15) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isSelected ? ecModeColor(mode).opacity(0.55) : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasEcSysctl)
                    }
                }

                HStack {
                    Label("高温自动联动 EC 增风", systemImage: "flame")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(hasEcSysctl ? .primary : .secondary)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.autoEcThermalAssistEnabled },
                        set: { _ in store.actionDelegate?.handleToggleAutoEcAssist() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(!hasEcSysctl)
                }
                .help("SoC ≥ 82°C（非 S0）或主板 ec0 ≥ 58°C 持续 3 秒时自动借调 0x15 强风压温，凉后自动回 0x11 静音")
            }
        }
        .padding(12)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    private func fanStatusBox(t: ThermalTelemetry, mode: EcFanMode?) -> some View {
        let rpmText = t.ecFanRpm >= 0 ? "\(t.ecFanRpm)" : "--"
        let subText: String
        let accent: Color

        switch store.ecBoostOverlay {
        case .manualQuickCool:
            let left = max(0, store.ecBoostMaxSec - store.ecBoostElapsedSec)
            subText = "❄️ 速冷中 · 剩 \(left)s"
            accent = .cyan
        case .autoThermalAssist:
            subText = "⚡ 高温借调 0x15"
            accent = .orange
        case .none:
            if t.ecFanRpm < 0 {
                subText = "未接入 EC 接口"
                accent = .secondary
            } else {
                subText = EcFanMode.fanLevelSummary(mode: mode, rpm: t.ecFanRpm, ecTempC: t.ecTempC)
                accent = t.ecFanRpm == 0 ? .green : .blue
            }
        }

        return VStack(alignment: .leading, spacing: 3) {
            Text("风扇转速")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(rpmText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                Text("RPM")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(subText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(accent)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func tempStatusBox(t: ThermalTelemetry) -> some View {
        let socText = t.tsensValid ? String(format: "%.1f", t.maxTempC) : "--"
        let ecText = t.ecTempC >= 0 ? "板温 \(t.ecTempC)°C" : "板温 --"
        let tempTint: Color = {
            guard t.tsensValid else { return .secondary }
            if t.maxTempC >= 80 { return .red }
            if t.maxTempC >= 65 { return .orange }
            return .primary
        }()

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("SoC 最高温")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ecText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(t.ecTempC >= 55 ? .orange : .secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(socText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tempTint)
                Text("°C")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(t.tsensValid
                 ? String(format: "c0 %.0f° · c1 %.0f° · c2 %.0f° · G %.0f°", t.c0TempC, t.c1TempC, t.c2TempC, t.gpuTempC)
                 : "温度传感器暂不可用")
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func quickCoolButton(hasEcSysctl: Bool, t: ThermalTelemetry) -> some View {
        let isCooling = (store.ecBoostOverlay == .manualQuickCool)
        let isAlreadySilentCool = (store.ecBoostOverlay == .none && t.ecFanRpm == 0 && t.ecTempC >= 0 && t.ecTempC <= 45)
        let leftSec = max(0, store.ecBoostMaxSec - store.ecBoostElapsedSec)
        let progress = store.ecBoostMaxSec > 0 ? min(1.0, Double(store.ecBoostElapsedSec) / Double(store.ecBoostMaxSec)) : 0

        let title: String
        if isCooling {
            title = "停止速冷并切回静音（已吹 \(store.ecBoostElapsedSec)s · 剩 \(leftSec)s）"
        } else if store.ecBoostOverlay == .autoThermalAssist {
            title = "转为手动一键速冷（当前高温自动增风中）"
        } else if isAlreadySilentCool {
            title = "已达 0 RPM 零噪停转（板温 ≤ 45°C）"
        } else {
            title = "一键速冷至静音停转（吹至 ≤45°C 自动回 0x11）"
        }

        return Button {
            store.actionDelegate?.handleToggleQuickCool()
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: isCooling ? "stop.circle.fill" : "snowflake")
                        .font(.system(size: 12, weight: .semibold))
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(isCooling ? Color.white : (hasEcSysctl && !isAlreadySilentCool ? Color.cyan : Color.secondary))

                if isCooling {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.25))
                            Capsule().fill(Color.white).frame(width: geo.size.width * CGFloat(progress))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isCooling ? Color.cyan : Color.cyan.opacity(hasEcSysctl && !isAlreadySilentCool ? 0.12 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.cyan.opacity(isCooling ? 0.9 : (hasEcSysctl ? 0.35 : 0.1)), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!hasEcSysctl || isAlreadySilentCool)
    }

    // MARK: - 电池与 PMIC 硬件限充卡片

    private var batteryControlCard: some View {
        let b = store.battery
        let battColor: Color = {
            if b.isLimited && b.shipLimitHeld { return .blue }
            if b.isCharging { return .green }
            if b.percent <= 20 { return .red }
            return .green
        }()

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Label("电池与 PMIC 硬件限充", systemImage: b.isCharging ? "battery.100percent.bolt" : "battery.75percent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Text(b.limitSyncLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(b.isLimited ? .blue : .secondary)
            }

            // 电量数值 + 状态描述 + 可视化限充进度条
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(b.percent)%")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    Text(b.stateLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(battColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(battColor.opacity(0.14)))

                    Spacer()

                    let powerText = formatSignedWatts(b.powerWatts)
                    let curText = formatSignedMa(b.instantAmperageMa)
                    Text("\(curText) · \(powerText)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                // 带停充刻度线的电量条
                GeometryReader { geo in
                    let pctRatio = CGFloat(min(100, max(0, b.percent))) / 100.0
                    let limitRatio = CGFloat(min(100, max(50, b.limitStopSoc))) / 100.0
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.09))
                        Capsule()
                            .fill(battColor.gradient)
                            .frame(width: max(4, geo.size.width * pctRatio))
                        if b.isLimited {
                            Rectangle()
                                .fill(Color.primary.opacity(0.75))
                                .frame(width: 2, height: 10)
                                .offset(x: max(0, min(geo.size.width - 2, geo.size.width * limitRatio - 1)))
                        }
                    }
                }
                .frame(height: 7)

                // 电池详情副行
                let adapterDesc = b.externalConnected ? "\(b.adapterWatts)W PD" : "未接电源"
                let voltDesc = String(format: "%.2fV", Double(b.voltageMv) / 1000.0)
                let tempDesc = String(format: "%.1f°C", b.batteryTempC)
                Text("\(adapterDesc) · \(voltDesc) · \(tempDesc) · 健康 \(b.healthPercent)% · 循环 \(b.cycleCount)次")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            // 四档硬件限充分段按钮
            HStack(spacing: 6) {
                ForEach(BatteryLimitPreset.allCases) { preset in
                    let isSelected = (b.limitStopSoc == preset.rawValue)
                    Button {
                        store.actionDelegate?.handleSelectBatteryPreset(preset)
                    } label: {
                        VStack(spacing: 1) {
                            Text(preset.shortTitle)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text(preset.subtitle)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(isSelected ? Color.accentColor.opacity(0.9) : Color.secondary)
                        }
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.06), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isApplyingBatteryLimit)
                }
            }

            if store.isApplyingBatteryLimit {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在下发 PMIC 限充阈值并校验防覆写…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    // MARK: - 折叠抽屉：高级内核调试与偏好设置

    private var advancedDrawerCard: some View {
        DisclosureGroup(isExpanded: $showAdvancedTuning) {
            VStack(alignment: .leading, spacing: 9) {
                Divider().opacity(0.4).padding(.top, 4)

                // 内核调试开关
                tuningToggleRow(
                    title: "[实验] 开启 GPU Slumber 空闲休眠",
                    isOn: store.thermal.gpuSlumberMode > 0
                ) { store.actionDelegate?.handleToggleGpuSlumber() }

                tuningToggleRow(
                    title: "关闭键鼠瞬时 Boost (input_boost=0)",
                    isOn: store.thermal.inputBoost == 0
                ) { store.actionDelegate?.handleToggleInputBoostOff() }

                tuningToggleRow(
                    title: "关闭 DDR 带宽强制下限 (ddr_bw_floor=0)",
                    isOn: store.thermal.ddrBwFloor == 0
                ) { store.actionDelegate?.handleToggleDdrFloorOff() }

                // CPU 调度与定频
                HStack {
                    Text("CPU 调度 / 定频")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { currentCpuModeTag() },
                        set: { store.actionDelegate?.handleSelectCpuMode(tag: $0) }
                    )) {
                        ForEach(Self.cpuModeOptions, id: \.tag) { opt in
                            Text(opt.title).tag(opt.tag)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(maxWidth: 195)
                }

                // SoC 软温控墙
                HStack {
                    Text("SoC 软温控墙")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(Self.thermalLimitOptions, id: \.self) { temp in
                            let selected = (store.thermal.thermalLimitC == temp)
                            Button {
                                store.actionDelegate?.handleSelectThermalLimitC(temp)
                            } label: {
                                Text("\(temp)°C")
                                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(selected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider().opacity(0.4)

                // 菜单栏显示项：逐项勾选
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("菜单栏显示项")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text(store.displayOptions.summary)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    displayToggleRow("电量（含限充标记）", isOn: store.displayOptions.showBattery) {
                        var o = store.displayOptions; o.showBattery.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("状态图标（电池 / 电源插头）", isOn: store.displayOptions.showPlugIcon) {
                        var o = store.displayOptions; o.showPlugIcon.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("CPU 实时功率", isOn: store.displayOptions.showCpuPower) {
                        var o = store.displayOptions; o.showCpuPower.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("CPU 占用率", isOn: store.displayOptions.showCpuUsage) {
                        var o = store.displayOptions; o.showCpuUsage.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("内存占用", isOn: store.displayOptions.showMemory) {
                        var o = store.displayOptions; o.showMemory.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("GPU 频率", isOn: store.displayOptions.showGpu) {
                        var o = store.displayOptions; o.showGpu.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("SoC 温度", isOn: store.displayOptions.showTemperature) {
                        var o = store.displayOptions; o.showTemperature.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("风扇转速", isOn: store.displayOptions.showFan) {
                        var o = store.displayOptions; o.showFan.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("电池电流", isOn: store.displayOptions.showCurrent) {
                        var o = store.displayOptions; o.showCurrent.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    displayToggleRow("实时网速", isOn: store.displayOptions.showNet) {
                        var o = store.displayOptions; o.showNet.toggle()
                        store.actionDelegate?.handleSetDisplayOptions(o)
                    }
                    if store.displayOptions.showNet {
                        displayToggleRow("网速上下两行显示（下载 / 上传）", isOn: store.displayOptions.netShowBoth) {
                            var o = store.displayOptions; o.netShowBoth.toggle()
                            store.actionDelegate?.handleSetDisplayOptions(o)
                        }
                    }
                    if !store.displayOrder.isEmpty {
                        Divider().opacity(0.3).padding(.vertical, 2)
                        HStack {
                            Text("状态栏顺序")
                                .font(.system(size: 10.5, weight: .medium))
                            Spacer()
                            Text("调整各显示项先后")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(displayOrderTokens(), id: \.token) { entry in
                            HStack(spacing: 6) {
                                Text(entry.label)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button { store.actionDelegate?.handleMoveDisplayItem(entry.token, direction: -1) } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 9, weight: .bold))
                                        .frame(width: 22, height: 20)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
                                }
                                .buttonStyle(.plain)
                                .disabled(entry.isFirst)
                                .opacity(entry.isFirst ? 0.35 : 1)
                                Button { store.actionDelegate?.handleMoveDisplayItem(entry.token, direction: 1) } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                        .frame(width: 22, height: 20)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
                                }
                                .buttonStyle(.plain)
                                .disabled(entry.isLast)
                                .opacity(entry.isLast ? 0.35 : 1)
                            }
                            .padding(.leading, 2)
                        }
                    }
                }

                tuningToggleRow(
                    title: "启动与唤醒自动恢复上次策略",
                    isOn: store.autoRestoreOnLaunch
                ) { store.actionDelegate?.handleToggleAutoRestore() }

                tuningToggleRow(
                    title: "登录时自动启动",
                    isOn: store.launchAtLoginEnabled
                ) { store.actionDelegate?.handleToggleLaunchAtLogin() }
            }
            .padding(.top, 4)
        } label: {
            Label("高级内核调校与偏好设置", systemImage: "slider.horizontal.3")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    private func tuningToggleRow(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: { _ in action() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private func displayToggleRow(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(.secondary)
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: { _ in action() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.leading, 2)
    }

    private func displayOrderTokens() -> [(token: String, label: String, isFirst: Bool, isLast: Bool)] {
        let o = store.displayOptions
        let enabled: [String: Bool] = [
            "battery": o.showBattery, "cpupower": o.showCpuPower, "cpuusage": o.showCpuUsage,
            "memory": o.showMemory, "gpu": o.showGpu, "temp": o.showTemperature,
            "fan": o.showFan, "current": o.showCurrent, "net": o.showNet
        ]
        let labels: [String: String] = [
            "battery": "电量", "cpupower": "CPU 功率", "cpuusage": "CPU 占用", "memory": "内存",
            "gpu": "GPU", "temp": "温度", "fan": "风扇", "current": "电流", "net": "网速"
        ]
        let order = store.displayOrder.filter { enabled[$0] == true }
        return order.enumerated().map { idx, token in
            (token: token, label: labels[token] ?? token, isFirst: idx == 0, isLast: idx == order.count - 1)
        }
    }

    // MARK: - 错误横幅与底栏

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            Button {
                store.actionDelegate?.handleClearError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private var footerBar: some View {
        HStack {
            Button {
                store.actionDelegate?.handleCopyDiagnosticSnapshot()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: store.copiedToastVisible ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                    Text(store.copiedToastVisible ? "已复制诊断快照" : "复制诊断快照")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(store.copiedToastVisible ? Color.green : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill((store.copiedToastVisible ? Color.green : Color.primary).opacity(0.08))
                )
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                store.actionDelegate?.handleQuitApp()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("退出")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 视觉与格式辅助

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.045))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
    }

    private func ecModeColor(_ mode: EcFanMode) -> Color {
        switch mode {
        case .quiet: return .green
        case .balanced: return .blue
        case .performance: return .orange
        }
    }

    private func currentCpuModeTag() -> Int {
        let t = store.thermal
        if t.cpufreqGov != 0 {
            return -t.cpufreqGov
        }
        for opt in Self.cpuModeOptions where opt.tag > 0 {
            if abs(t.cpufreqKhz - opt.tag) < 25000 {
                return opt.tag
            }
        }
        return 1670400
    }

    private func formatSignedMa(_ ma: Int) -> String {
        if ma > 0 { return "+\(ma) mA" }
        if ma < 0 { return "\(ma) mA" }
        return "0 mA"
    }

    private func formatSignedWatts(_ w: Double) -> String {
        if w > 0.05 { return String(format: "+%.1fW", w) }
        if w < -0.05 { return String(format: "%.1fW", w) }
        return "0.0W"
    }
}
