import AppKit
import Foundation
import ServiceManagement
import SwiftUI

/// 菜单栏应用核心控制器：管理状态栏、现代化 SwiftUI Popover、独立悬浮窗、右键快捷菜单及核心控温状态机
final class AppController: NSObject, NSPopoverDelegate, NSWindowDelegate, NSMenuDelegate, DashboardActionDelegate {
    private enum PrefKeys {
        static let displayStyle = "displayStyle"
        static let showBarBattery = "showBarBattery"
        static let showBarCpuPower = "showBarCpuPower"
        static let showBarTemperature = "showBarTemperature"
        static let showBarFan = "showBarFan"
        static let showBarCurrent = "showBarCurrent"
        static let showBarPlugIcon = "showBarPlugIcon"
        static let showBarNet = "showBarNet"
        static let showBarCpuUsage = "showBarCpuUsage"
        static let showBarMemory = "showBarMemory"
        static let showBarGpu = "showBarGpu"
        static let barItemOrder = "barItemOrder"
        static let barNetShowBoth = "barNetShowBoth"
        static let autoRestoreOnLaunch = "autoRestoreOnLaunch"
        static let savedBatteryLimit = "savedBatteryLimit"
        static let savedThermalProfile = "savedThermalProfile"
        static let savedEcFanMode = "savedEcFanMode"
        static let autoEcThermalAssist = "autoEcThermalAssist"
    }

    private let bridge = SystemBridge.shared
    private let defaults = UserDefaults.standard
    private let cpuSampler = CpuLoadSampler()
    private let autoGovernor = AutoGovernor()
    private let powerEstimator = CpuPowerEstimator()
    private let systemSampler = SystemSampler()
    private let store = TelemetryStore()

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var detachedPanel: NSPanel?
    private let contextMenu = NSMenu()
    private var tickTimer: Timer?
    private var tickCounter: Int = 0
    private var wakeVerifyWorkItems: [DispatchWorkItem] = []

    // EC 临时增风协同状态（手动一键速冷 / 高温自动借调 0x15，统一收口防冲突）
    private var ecBoostOverlay: EcBoostOverlayKind = .none
    private var ecBoostRestoreMode: EcFanMode = .quiet
    private var ecBoostElapsedSec: Int = 0
    private var ecBoostS0CoolSec: Int = 0
    private var autoEcHotStreak: Int = 0
    private var autoEcCooldownSec: Int = 0
    private let manualQuickCoolMinSec: Int = 6
    private let manualQuickCoolMaxSec: Int = 60
    private let autoEcAssistS0CoolMaxSec: Int = 45

    // 实时遥测缓存
    private var battery = BatteryTelemetry()
    private var thermal = ThermalTelemetry()
    private var cpuSnapshot = CpuLoadSnapshot()
    private var cpuPower = CpuPowerSnapshot()
    /// 菜单栏最近一次系统采样（用于网速等状态栏直显项）
    private var barSystem = SystemTelemetry()
    private var isAutoQuietActive: Bool = true
    private var lastErrorMessage: String?

    private var autoEcThermalAssistEnabled: Bool {
        get {
            if defaults.object(forKey: PrefKeys.autoEcThermalAssist) == nil { return true }
            return defaults.bool(forKey: PrefKeys.autoEcThermalAssist)
        }
        set { defaults.set(newValue, forKey: PrefKeys.autoEcThermalAssist) }
    }

    private var currentDisplayOptions: StatusBarDisplayOptions {
        get {
            // 迁移：旧版 displayStyle 预设若存在，转成逐项开关
            if let legacy = defaults.string(forKey: PrefKeys.displayStyle) {
                switch legacy {
                case "compact": return StatusBarDisplayOptions(showBattery: true, showCpuPower: false, showTemperature: true, showFan: true, showCurrent: false)
                case "withCurrent": return StatusBarDisplayOptions(showBattery: true, showCpuPower: false, showTemperature: true, showFan: true, showCurrent: true)
                case "minimal": return StatusBarDisplayOptions(showBattery: true, showCpuPower: false, showTemperature: false, showFan: false, showCurrent: false)
                default: break
                }
            }
            var o = StatusBarDisplayOptions()
            o.showBattery = defaults.object(forKey: PrefKeys.showBarBattery) as? Bool ?? true
            o.showCpuPower = defaults.object(forKey: PrefKeys.showBarCpuPower) as? Bool ?? true
            o.showTemperature = defaults.object(forKey: PrefKeys.showBarTemperature) as? Bool ?? true
            o.showFan = defaults.object(forKey: PrefKeys.showBarFan) as? Bool ?? true
            o.showCurrent = defaults.object(forKey: PrefKeys.showBarCurrent) as? Bool ?? false
            o.showNet = defaults.object(forKey: PrefKeys.showBarNet) as? Bool ?? false
            o.showCpuUsage = defaults.object(forKey: PrefKeys.showBarCpuUsage) as? Bool ?? false
            o.showMemory = defaults.object(forKey: PrefKeys.showBarMemory) as? Bool ?? false
            o.showGpu = defaults.object(forKey: PrefKeys.showBarGpu) as? Bool ?? false
            o.netShowBoth = defaults.object(forKey: PrefKeys.barNetShowBoth) as? Bool ?? false
            o.showPlugIcon = defaults.object(forKey: PrefKeys.showBarPlugIcon) as? Bool ?? true
            return o
        }
        set {
            defaults.set(newValue.showBattery, forKey: PrefKeys.showBarBattery)
            defaults.set(newValue.showCpuPower, forKey: PrefKeys.showBarCpuPower)
            defaults.set(newValue.showTemperature, forKey: PrefKeys.showBarTemperature)
            defaults.set(newValue.showFan, forKey: PrefKeys.showBarFan)
            defaults.set(newValue.showCurrent, forKey: PrefKeys.showBarCurrent)
            defaults.set(newValue.showPlugIcon, forKey: PrefKeys.showBarPlugIcon)
            defaults.set(newValue.showNet, forKey: PrefKeys.showBarNet)
            defaults.set(newValue.showCpuUsage, forKey: PrefKeys.showBarCpuUsage)
            defaults.set(newValue.showMemory, forKey: PrefKeys.showBarMemory)
            defaults.set(newValue.showGpu, forKey: PrefKeys.showBarGpu)
            defaults.set(newValue.netShowBoth, forKey: PrefKeys.barNetShowBoth)
            defaults.removeObject(forKey: PrefKeys.displayStyle)
        }
    }

    static let defaultDisplayOrder = ["battery", "cpupower", "cpuusage", "memory", "gpu", "temp", "fan", "current", "net"]

    /// 菜单栏文字项的显示顺序（token 列表；可拖动调整）
    private var currentDisplayOrder: [String] {
        get {
            if let arr = defaults.array(forKey: PrefKeys.barItemOrder) as? [String], !arr.isEmpty {
                // 清理旧版遗留的未知 token，并补齐缺失项
                var seen = Set<String>()
                var result: [String] = []
                for t in arr where Self.defaultDisplayOrder.contains(t) && !seen.contains(t) {
                    seen.insert(t); result.append(t)
                }
                for t in Self.defaultDisplayOrder where !seen.contains(t) { result.append(t) }
                return result
            }
            return Self.defaultDisplayOrder
        }
        set { defaults.set(newValue, forKey: PrefKeys.barItemOrder) }
    }

    private var autoRestoreOnLaunch: Bool {
        get {
            if defaults.object(forKey: PrefKeys.autoRestoreOnLaunch) == nil { return true }
            return defaults.bool(forKey: PrefKeys.autoRestoreOnLaunch)
        }
        set { defaults.set(newValue, forKey: PrefKeys.autoRestoreOnLaunch) }
    }

    // MARK: - 生命周期

    func start() {
        store.actionDelegate = self
        store.isDemoMode = bridge.isDemoMode
        store.historyProvider = { [weak self] window in
            guard let self = self else { return ([], PowerWindowStats()) }
            return (self.powerEstimator.samples(for: window), self.powerEstimator.stats(for: window))
        }

        setupStatusItem()
        setupPopover()
        cpuSnapshot = bridge.isDemoMode ? bridge.makeDemoCpuLoadSnapshot() : cpuSampler.sample()
        applySavedConfigIfNeededOnLaunch()
        // 演示模式下预填充 25 秒历史点，打开界面立即可见流畅实时曲线
        if bridge.isDemoMode {
            seedDemoPowerHistory()
        }
        startTickTimer()
        registerSleepWakeObservers()

        // 若传入 --open-window（测试/快捷启动用），启动后自动打开独立悬浮窗
        if ProcessInfo.processInfo.arguments.contains("--open-window") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.openDetachedWindow()
            }
        }
    }

    /// 应用退出前清理临时 EC 增风覆盖，避免把 EC 遗留在 0x15 高转档
    func prepareForTermination() {
        cancelPendingWakeVerify()
        cancelEcBoostOverlay(restoreHardware: true)
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        contextMenu.autoenablesItems = false
        contextMenu.delegate = self
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        let hosting = NSHostingController(rootView: DashboardView(store: store))
        pop.contentViewController = hosting
        popover = pop
    }

    private func startTickTimer() {
        // 统一使用 1 秒节拍：每秒采样真实 CPU 忙率、计算 CPU 实时功率并推进自动调频与 EC 状态机
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.handleOneSecondTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func registerSleepWakeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(
            self,
            selector: #selector(handleSystemWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func handleSystemWillSleep() {
        cancelPendingWakeVerify()
        cancelEcBoostOverlay(restoreHardware: true)
        cpuSampler.reset()
        autoGovernor.resetToQuiet()
        powerEstimator.resetSmoothing()
    }

    @objc private func handleSystemWake() {
        cancelPendingWakeVerify()
        cpuSampler.reset()
        autoGovernor.resetToQuiet()
        powerEstimator.resetSmoothing()

        if autoRestoreOnLaunch {
            restoreSavedThermalAndEc(verifyBatteryLimit: false)
            // 内核 PreSleep 会降至 710.4 MHz 且 PostWake 跳过 gov=0，醒后 +1.5s 与 +4.0s 双重复核确保万无一失
            for (idx, delay) in [1.5, 4.0].enumerated() {
                let verifyBattery = (idx == 0)
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.autoRestoreOnLaunch else { return }
                    self.verifyAndHealAfterWake(verifyBatteryLimit: verifyBattery)
                }
                wakeVerifyWorkItems.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
        refreshAllTelemetry(recordPowerPoint: true)
    }

    private func cancelPendingWakeVerify() {
        wakeVerifyWorkItems.forEach { $0.cancel() }
        wakeVerifyWorkItems.removeAll()
    }

    private func applySavedConfigIfNeededOnLaunch() {
        if defaults.string(forKey: PrefKeys.savedThermalProfile) == nil {
            defaults.set(ThermalProfilePreset.autoQuiet.rawValue, forKey: PrefKeys.savedThermalProfile)
            if defaults.object(forKey: PrefKeys.savedEcFanMode) == nil {
                defaults.set(Int(EcFanMode.quiet.rawValue), forKey: PrefKeys.savedEcFanMode)
            }
        }
        guard autoRestoreOnLaunch else {
            syncInitialAutoStateFromDefaults()
            refreshAllTelemetry(recordPowerPoint: true)
            return
        }
        battery = bridge.readBatteryTelemetry()
        restoreSavedThermalAndEc(verifyBatteryLimit: true)
        refreshAllTelemetry(recordPowerPoint: true)
    }

    private func seedDemoPowerHistory() {
        let now = Date()
        for offset in stride(from: 24, through: 1, by: -1) {
            let t = bridge.readThermalTelemetry()
            let b = bridge.readBatteryTelemetry()
            let c = bridge.makeDemoCpuLoadSnapshot()
            _ = powerEstimator.recordSample(
                thermal: t,
                battery: b,
                cpuSnapshot: c,
                isDemoMode: true,
                timestamp: now.addingTimeInterval(Double(-offset))
            )
        }
        refreshAllTelemetry(recordPowerPoint: true)
    }

    private func syncInitialAutoStateFromDefaults() {
        let savedRaw = defaults.string(forKey: PrefKeys.savedThermalProfile)
        isAutoQuietActive = (savedRaw == ThermalProfilePreset.autoQuiet.rawValue)
    }

    private func restoreSavedThermalAndEc(verifyBatteryLimit: Bool) {
        let savedRaw = defaults.string(forKey: PrefKeys.savedThermalProfile)
        if let savedRaw = savedRaw, let profile = ThermalProfilePreset(rawValue: savedRaw) {
            isAutoQuietActive = (profile == .autoQuiet)
            if profile == .autoQuiet {
                autoGovernor.resetToQuiet()
            }
            _ = bridge.applyThermalProfile(profile)
        } else {
            isAutoQuietActive = false
        }

        let savedEcRaw = Int32(defaults.integer(forKey: PrefKeys.savedEcFanMode))
        if let ecMode = EcFanMode(rawValue: savedEcRaw) {
            _ = bridge.setEcFanMode(ecMode)
        }

        if verifyBatteryLimit {
            let savedLimitRaw = defaults.integer(forKey: PrefKeys.savedBatteryLimit)
            if let preset = BatteryLimitPreset(rawValue: savedLimitRaw),
               preset != .limit100,
               battery.limitStopSoc != preset.rawValue {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.bridge.applyBatteryLimitSilentlyIfPermitted(preset) {
                        self?.refreshAllTelemetry(recordPowerPoint: false)
                    }
                }
            }
        }
    }

    /// 唤醒后核查：若被内核 PreSleep 遗留压在 710MHz 或 EC 模式偏离则立即补拉
    private func verifyAndHealAfterWake(verifyBatteryLimit: Bool) {
        let t = bridge.readThermalTelemetry()
        let savedRaw = defaults.string(forKey: PrefKeys.savedThermalProfile)
        if let savedRaw = savedRaw, let profile = ThermalProfilePreset(rawValue: savedRaw) {
            if profile == .autoQuiet {
                if !autoGovernor.stage.matches(telemetry: t) {
                    _ = bridge.applyAutoStage(autoGovernor.stage)
                }
            } else if ThermalProfilePreset.match(telemetry: t) != profile {
                _ = bridge.applyThermalProfile(profile)
            }
        }
        if ecBoostOverlay == .none {
            let savedEcRaw = Int32(defaults.integer(forKey: PrefKeys.savedEcFanMode))
            if let ecMode = EcFanMode(rawValue: savedEcRaw), t.ecModeRaw >= 0, t.ecModeRaw != Int(ecMode.rawValue) {
                _ = bridge.setEcFanMode(ecMode)
            }
        }
        if verifyBatteryLimit {
            let savedLimitRaw = defaults.integer(forKey: PrefKeys.savedBatteryLimit)
            if let preset = BatteryLimitPreset(rawValue: savedLimitRaw), preset != .limit100 {
                battery = bridge.readBatteryTelemetry()
                if battery.limitStopSoc != preset.rawValue {
                    bridge.applyBatteryLimitSilentlyIfPermitted(preset) { [weak self] in
                        self?.refreshAllTelemetry(recordPowerPoint: false)
                    }
                }
            }
        }
        refreshAllTelemetry(recordPowerPoint: false)
    }

    // MARK: - 菜单栏点击、Popover 与独立悬浮窗管理

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(relativeTo: sender)
            return
        }
        let isRightClick = (event.type == .rightMouseUp) || event.modifierFlags.contains(.option)
        if isRightClick {
            if popover.isShown {
                popover.performClose(nil)
            }
            rebuildContextMenu()
            statusItem.menu = contextMenu
            sender.performClick(nil)
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === contextMenu {
            statusItem.menu = nil
        }
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            updateUIVisibilityFlag()
        } else {
            store.isUIVisible = true
            pushStateToStore()
            applyPopoverSize()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        updateUIVisibilityFlag()
    }

    private func openDetachedWindow() {
        if popover.isShown {
            popover.performClose(nil)
        }
        if let panel = detachedPanel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            store.isDetachedWindowOpen = true
            updateUIVisibilityFlag()
            pushStateToStore()
            return
        }

        let hosting = NSHostingController(rootView: DashboardView(store: store))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Yoga Slim 7x · 实时监控 v1.4"
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentViewController = hosting
        panel.setContentSize(NSSize(width: 420, height: 660))
        panel.center()
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)

        detachedPanel = panel
        store.isDetachedWindowOpen = true
        updateUIVisibilityFlag()
        pushStateToStore()
    }

    private func closeDetachedWindow() {
        detachedPanel?.orderOut(nil)
        store.isDetachedWindowOpen = false
        updateUIVisibilityFlag()
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSPanel) === detachedPanel {
            store.isDetachedWindowOpen = false
            updateUIVisibilityFlag()
        }
    }

    private func updateUIVisibilityFlag() {
        let panelVisible = detachedPanel?.isVisible ?? false
        store.isUIVisible = popover.isShown || panelVisible
    }

    // MARK: - 右键精简快捷菜单

    private func rebuildContextMenu() {
        contextMenu.removeAllItems()

        let header = NSMenuItem(
            title: String(
                format: "Yoga Slim 7x v1.4 · CPU %.1fW · %d%% · %d RPM",
                cpuPower.totalWatts, battery.percent, max(0, thermal.ecFanRpm)
            ),
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        contextMenu.addItem(header)
        contextMenu.addItem(.separator())

        let winTitle = store.isDetachedWindowOpen ? "收回独立悬浮窗" : "打开独立悬浮窗（实时盯盘）"
        contextMenu.addItem(makeContextItem(title: winTitle, action: #selector(ctxToggleDetachedWindow)))

        let coolTitle = ecBoostOverlay == .manualQuickCool ? "⏹ 停止一键速冷" : "❄️ 一键速冷至静音停转"
        let coolItem = makeContextItem(title: coolTitle, action: #selector(ctxToggleQuickCool))
        coolItem.isEnabled = (thermal.ecModeRaw >= 0)
        contextMenu.addItem(coolItem)

        contextMenu.addItem(.separator())

        let matched = currentMatchedProfile()
        for (idx, profile) in ThermalProfilePreset.allCases.enumerated() {
            let item = makeContextItem(title: "模式：\(profile.shortTitle)", action: #selector(ctxSelectThermalProfile(_:)), tag: idx)
            item.state = (matched == profile) ? .on : .off
            contextMenu.addItem(item)
        }

        contextMenu.addItem(.separator())

        for preset in BatteryLimitPreset.allCases {
            let item = makeContextItem(title: "限充：\(preset.shortTitle)（\(preset.subtitle)）", action: #selector(ctxSelectBatteryPreset(_:)), tag: preset.rawValue)
            item.state = (battery.limitStopSoc == preset.rawValue) ? .on : .off
            contextMenu.addItem(item)
        }

        contextMenu.addItem(.separator())
        contextMenu.addItem(makeContextItem(title: "复制诊断快照", action: #selector(ctxCopySnapshot)))
        contextMenu.addItem(makeContextItem(title: "退出控制台", action: #selector(ctxQuitApp), keyEquivalent: "q"))
    }

    private func makeContextItem(title: String, action: Selector, keyEquivalent: String = "", tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.tag = tag
        return item
    }

    @objc private func ctxToggleDetachedWindow() { handleToggleDetachedWindow() }
    @objc private func ctxToggleQuickCool() { handleToggleQuickCool() }
    @objc private func ctxCopySnapshot() { handleCopyDiagnosticSnapshot() }
    @objc private func ctxQuitApp() { handleQuitApp() }

    @objc private func ctxSelectThermalProfile(_ sender: NSMenuItem) {
        let all = ThermalProfilePreset.allCases
        guard sender.tag >= 0 && sender.tag < all.count else { return }
        handleSelectThermalProfile(all[sender.tag])
    }

    @objc private func ctxSelectBatteryPreset(_ sender: NSMenuItem) {
        guard let preset = BatteryLimitPreset(rawValue: sender.tag) else { return }
        handleSelectBatteryPreset(preset)
    }

    // MARK: - 1 秒节拍遥测采集、自适应调频与曲线记录

    private func handleOneSecondTick() {
        tickCounter += 1
        let snap = bridge.isDemoMode ? bridge.makeDemoCpuLoadSnapshot() : cpuSampler.sample()
        cpuSnapshot = snap

        // 每秒读取轻量的散热与频率 sysctl，确保 CPU 实时功率曲线具备真正的 1Hz 分辨率
        let latestThermal = bridge.readThermalTelemetry()
        thermal = latestThermal

        var didChangeControl = false
        if isAutoQuietActive {
            if let nextStage = autoGovernor.evaluate(
                cpu: snap,
                maxTempC: latestThermal.maxTempC,
                tsensValid: latestThermal.tsensValid
            ) {
                let errs = bridge.applyAutoStage(nextStage)
                lastErrorMessage = errs.isEmpty ? nil : "自适应切换异常: \(errs.joined(separator: ", "))"
                didChangeControl = true
            }
        }

        if evaluateEcBoostOverlayOneSecond(latestThermal: latestThermal) {
            didChangeControl = true
        }

        // 每 2 秒或控制态变更时刷新一次 IOKit 电池字典；演示模式下每秒同步
        if didChangeControl || tickCounter % 2 == 0 || bridge.isDemoMode {
            battery = bridge.readBatteryTelemetry()
            if didChangeControl {
                thermal = bridge.readThermalTelemetry()
            }
            healCpuFreqIfNeeded()
        }

        // 1Hz 记录 CPU 实时功率样本入环形缓冲
        cpuPower = powerEstimator.recordSample(
            thermal: thermal,
            battery: battery,
            cpuSnapshot: cpuSnapshot,
            isDemoMode: bridge.isDemoMode
        )

        // 菜单栏直显项（CPU 占用/内存/GPU/网速）需要的系统采样：即使面板收起也要持续更新
        let opts = currentDisplayOptions
        if opts.needsSystemSample && !store.isUIVisible {
            barSystem = systemSampler.sample(full: opts.showGpu)
        }

        updateStatusBarAppearance()
        if store.isUIVisible {
            // 面板可见：总览页只需轻量数据，系统页才做 GPU/显示/存储/运行时长等 IOKit 读取
            let needFull = (store.activeTab == .system)
            barSystem = systemSampler.sample(full: needFull)
            store.system = barSystem
            pushStateToStore()
        }
    }

    /// 兜底纠偏：自动模式下校核实际频点与目标挡位一致；固定极静模式下避免醒后被内核 PreSleep 卡死在 710MHz
    private func healCpuFreqIfNeeded() {
        if isAutoQuietActive {
            if !autoGovernor.stage.matches(telemetry: thermal) {
                _ = bridge.applyAutoStage(autoGovernor.stage)
                thermal = bridge.readThermalTelemetry()
            }
        } else if defaults.string(forKey: PrefKeys.savedThermalProfile) == ThermalProfilePreset.quiet.rawValue,
                  thermal.cpufreqGov == 0 && thermal.cpufreqKhz <= 850000 {
            _ = bridge.setFixedCpuFreq(khz: 1670400)
            thermal = bridge.readThermalTelemetry()
        }
    }

    private func savedPolicyEcMode() -> EcFanMode {
        let raw = Int32(defaults.integer(forKey: PrefKeys.savedEcFanMode))
        return EcFanMode(rawValue: raw) ?? .quiet
    }

    private func cancelEcBoostOverlay(restoreHardware: Bool) {
        let wasActive = (ecBoostOverlay != .none)
        let targetMode = ecBoostRestoreMode
        ecBoostOverlay = .none
        ecBoostElapsedSec = 0
        ecBoostS0CoolSec = 0
        autoEcHotStreak = 0
        if wasActive && restoreHardware {
            _ = bridge.setEcFanMode(targetMode)
        }
    }

    /// 每秒推进一键速冷与高温自动联动 EC 增风状态机，若触发 EC 模式切换返回 true
    private func evaluateEcBoostOverlayOneSecond(latestThermal t: ThermalTelemetry) -> Bool {
        if autoEcCooldownSec > 0 {
            autoEcCooldownSec -= 1
        }

        switch ecBoostOverlay {
        case .manualQuickCool:
            ecBoostElapsedSec += 1
            let reachedCoolTarget = (t.ecTempC >= 0 && t.ecTempC <= 45)
            let alreadyStopped = (t.ecFanRpm == 0)
            let timedOut = (ecBoostElapsedSec >= manualQuickCoolMaxSec)
            if (ecBoostElapsedSec >= manualQuickCoolMinSec && (reachedCoolTarget || alreadyStopped)) || timedOut {
                cancelEcBoostOverlay(restoreHardware: true)
                return true
            }
            return false

        case .autoThermalAssist:
            ecBoostElapsedSec += 1
            if !isAutoQuietActive || !autoEcThermalAssistEnabled {
                cancelEcBoostOverlay(restoreHardware: true)
                return true
            }

            let isCoolIdle = (autoGovernor.stage == .s0Quiet) && (!t.tsensValid || t.maxTempC < 72.0)
            if isCoolIdle {
                ecBoostS0CoolSec += 1
            } else {
                ecBoostS0CoolSec = 0
            }

            if ecBoostElapsedSec >= 8 && isCoolIdle {
                let reachedQuietStop = (t.ecTempC >= 0 && t.ecTempC <= 46)
                let coolTimeCapHit = (ecBoostS0CoolSec >= autoEcAssistS0CoolMaxSec) && (!t.tsensValid || t.maxTempC < 65.0)
                if reachedQuietStop || coolTimeCapHit {
                    cancelEcBoostOverlay(restoreHardware: true)
                    autoEcCooldownSec = 20
                    return true
                }
            }
            return false

        case .none:
            guard isAutoQuietActive,
                  autoEcThermalAssistEnabled,
                  t.ecModeRaw >= 0,
                  savedPolicyEcMode() == .quiet,
                  EcFanMode(rawValue: Int32(t.ecModeRaw)) == .quiet else {
                autoEcHotStreak = 0
                return false
            }

            let isHot = (t.tsensValid && t.maxTempC >= 82.0 && autoGovernor.stage != .s0Quiet) || (t.ecTempC >= 58)
            let isUrgentHot = (t.tsensValid && t.maxTempC >= 86.0) || (t.ecTempC >= 60)
            if isHot && (autoEcCooldownSec == 0 || isUrgentHot) {
                autoEcHotStreak += 1
            } else {
                autoEcHotStreak = 0
            }

            if autoEcHotStreak >= 3 {
                ecBoostRestoreMode = .quiet
                ecBoostOverlay = .autoThermalAssist
                ecBoostElapsedSec = 0
                ecBoostS0CoolSec = 0
                autoEcHotStreak = 0
                if !bridge.setEcFanMode(.performance) {
                    ecBoostOverlay = .none
                    lastErrorMessage = "高温自动联动 EC 0x15 写入失败"
                }
                return true
            }
            return false
        }
    }

    private func refreshAllTelemetry(recordPowerPoint: Bool = false) {
        battery = bridge.readBatteryTelemetry()
        thermal = bridge.readThermalTelemetry()
        healCpuFreqIfNeeded()

        if recordPowerPoint {
            cpuPower = powerEstimator.recordSample(
                thermal: thermal,
                battery: battery,
                cpuSnapshot: cpuSnapshot,
                isDemoMode: bridge.isDemoMode
            )
        } else {
            cpuPower = powerEstimator.latestSnapshot
        }

        updateStatusBarAppearance()
        if store.isUIVisible {
            pushStateToStore()
        }
    }

    private func currentMatchedProfile() -> ThermalProfilePreset? {
        isAutoQuietActive ? .autoQuiet : ThermalProfilePreset.match(telemetry: thermal)
    }

    private func pushStateToStore() {
        store.battery = battery
        store.thermal = thermal
        store.cpuSnapshot = cpuSnapshot
        store.cpuPower = cpuPower
        store.powerHistory = powerEstimator.samples(for: store.selectedWindow)
        store.powerStats = powerEstimator.stats(for: store.selectedWindow)
        store.isAutoQuietActive = isAutoQuietActive
        store.autoStage = autoGovernor.stage
        store.matchedProfile = currentMatchedProfile()
        store.ecBoostOverlay = ecBoostOverlay
        store.ecBoostElapsedSec = ecBoostElapsedSec
        store.ecBoostMaxSec = manualQuickCoolMaxSec
        store.autoEcThermalAssistEnabled = autoEcThermalAssistEnabled
        store.displayOptions = currentDisplayOptions
        store.displayOrder = currentDisplayOrder
        var gh = store.gpuHistoryMhz
        gh.append(barSystem.gpuFreqMhz)
        if gh.count > 60 { gh.removeFirst(gh.count - 60) }
        store.gpuHistoryMhz = gh
        store.autoRestoreOnLaunch = autoRestoreOnLaunch
        store.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        store.lastErrorMessage = lastErrorMessage
    }

    private func updateStatusBarAppearance() {
        guard let button = statusItem.button else { return }
        let opts = currentDisplayOptions
        // 菜单栏项始终可见，避免全部关闭后用户无法再点开恢复；全关时回退显示图标
        statusItem.isVisible = true
        let forceIconFallback = (opts.isTextEmpty && !opts.showPlugIcon)

        let symbolName: String
        if battery.isLimited && battery.shipLimitHeld {
            symbolName = "powerplug.fill"
        } else if battery.isCharging {
            symbolName = "battery.100percent.bolt"
        } else {
            symbolName = "battery.75percent"
        }
        // 图标（可选）随后并入自绘图片，这里先清空按钮自带图标
        button.image = nil
        let includeIcon = (opts.showPlugIcon || forceIconFallback)

        let tempText = thermal.tsensValid ? String(format: "%.0f°C", thermal.maxTempC) : "--°C"
        let fanPrefix: String
        switch ecBoostOverlay {
        case .manualQuickCool: fanPrefix = "❄️"
        case .autoThermalAssist: fanPrefix = "⚡"
        case .none: fanPrefix = ""
        }
        let fanText = thermal.ecFanRpm >= 0 ? "\(fanPrefix)\(thermal.ecFanRpm)" : "--"
        let cpuPowerText = String(format: "%.1fW", cpuPower.totalWatts)
        let currentSigned = formatSignedMa(battery.instantAmperageMa)
        let limitBadge = battery.isLimited ? "(\(battery.limitStopSoc)%)" : ""
        let autoBadge = isAutoQuietActive ? " | \(autoGovernor.stage.shortTag)" : ""
        let ecBoardTip = thermal.ecTempC >= 0 ? " | 板温 \(thermal.ecTempC)°C" : ""

        // 每项给出「实际值」与「模板最宽值」；模板用于锁定固定列宽，避免数值位数变化导致整条菜单栏抖动
        var actual: [String: String] = [:]
        var template: [String: String] = [:]
        func setItem(_ token: String, _ act: String, _ tpl: String) { actual[token] = act; template[token] = tpl }
        if opts.showBattery { setItem("battery", "\(battery.percent)%\(limitBadge)", "100%(100%)") }
        if opts.showCpuPower { setItem("cpupower", cpuPowerText, "99.9W") }
        if opts.showCpuUsage { setItem("cpuusage", barSystem.cpuValid ? String(format: "CPU %.0f%%", barSystem.cpuTotalPct) : "CPU --%", "CPU 100%") }
        if opts.showMemory { setItem("memory", barSystem.memValid ? "内存 \(Int(barSystem.memUsedPct.rounded()))%" : "内存 --%", "内存 100%") }
        if opts.showGpu { setItem("gpu", barSystem.gpuValid ? "GPU \(barSystem.gpuFreqMhz)M" : "GPU --M", "GPU 1500M") }
        if opts.showTemperature { setItem("temp", tempText, "100°C") }
        if opts.showFan { setItem("fan", fanText, "9999") }
        if opts.showCurrent { setItem("current", currentSigned, "+9999 mA") }

        // 常规项按自定义顺序，逐项锁定列宽
        var ordered: [(act: String, tpl: String)] = []
        for token in currentDisplayOrder where token != "net" {
            if let a = actual[token], let t = template[token] { ordered.append((a, t)) }
        }
        // 单行网速作为普通项追加（固定宽）
        let singleNet = (opts.showNet && !opts.netShowBoth)
        if singleNet {
            ordered.append((barSystem.netValid ? "↓\(fixedRate(barSystem.rxBps))" : "↓--", "↓999.9 MB/s"))
        }

        // 双行网速：始终保留两行高度（即使暂不可用显示 --），避免行数切换导致高度跳动
        let dualNet = opts.showNet && opts.netShowBoth
        let netUp = barSystem.netValid ? "↑\(X1EFormat.rate(barSystem.txBps))" : "↑--"
        let netDown = barSystem.netValid ? "↓\(X1EFormat.rate(barSystem.rxBps))" : "↓--"
        let netUpTpl = "↑999.9 MB/s"
        let netDownTpl = "↓999.9 MB/s"

        let mainFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let netFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        let sepW = (" · " as NSString).size(withAttributes: [.font: mainFont]).width

        button.attributedTitle = NSAttributedString(string: "")
        let iconImage = includeIcon ? NSImage(systemSymbolName: symbolName, accessibilityDescription: "X1E 电源与散热状态") : nil
        if let img = renderStatusBarFixed(ordered: ordered, dualNet: dualNet, netUp: netUp, netDown: netDown,
                                          netUpTpl: netUpTpl, netDownTpl: netDownTpl,
                                          mainFont: mainFont, netFont: netFont, sepW: sepW, icon: iconImage) {
            img.isTemplate = true
            button.image = img
            button.imagePosition = .imageOnly
            statusItem.length = NSStatusItem.variableLength
        }
        button.toolTip = "电量 \(battery.percent)% | CPU \(cpuPowerText) (\(cpuPower.source.shortBadge)) | \(battery.stateLabel) \(currentSigned) | 限充 \(battery.limitStopSoc)% | SoC \(tempText)\(ecBoardTip) | 风扇 \(fanText) RPM\(autoBadge)\n左键打开仪表盘 · 右键快捷菜单"
    }

    /// 固定尺寸自绘状态栏图片：每个常规项占据其模板宽度的一列（内容左对齐，列宽恒定），
    /// 双行网速块固定占用两行高度与固定列宽。整条宽度/高度不随数值变化，避免菜单栏跳动。
    private func renderStatusBarFixed(ordered: [(act: String, tpl: String)],
                                      dualNet: Bool, netUp: String, netDown: String,
                                      netUpTpl: String, netDownTpl: String,
                                      mainFont: NSFont, netFont: NSFont, sepW: CGFloat,
                                      icon: NSImage?) -> NSImage? {
        // 每列宽度 = 模板宽度
        let colWidths = ordered.map { ($0.tpl as NSString).size(withAttributes: [.font: mainFont]).width }
        let textTotalW = colWidths.reduce(0, +) + sepW * CGFloat(max(0, ordered.count - 1))
        let iconSize: CGFloat = 15, iconGap: CGFloat = 4
        let iconW: CGFloat = icon != nil ? iconSize + iconGap : 0
        let padX: CGFloat = 2

        let netUpW = (netUpTpl as NSString).size(withAttributes: [.font: netFont]).width
        let netDownW = (netDownTpl as NSString).size(withAttributes: [.font: netFont]).width
        let netW: CGFloat = dualNet ? max(netUpW, netDownW) : 0
        let netGap: CGFloat = dualNet ? 6 : 0

        let mainLineH = ("X" as NSString).size(withAttributes: [.font: mainFont]).height
        let netLineH = ("X" as NSString).size(withAttributes: [.font: netFont]).height
        // 高度固定：双行网速时常驻两行高度
        let textAreaH: CGFloat = dualNet ? max(mainLineH, netLineH * 2) : mainLineH

        let width = padX * 2 + iconW + textTotalW + (dualNet ? netGap + netW : 0)
        let height = max(iconSize, textAreaH)
        guard width > 0, height > 0 else { return nil }
        let size = NSSize(width: ceil(width), height: ceil(height))
        let image = NSImage(size: size)
        image.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.clear(CGRect(origin: .zero, size: size))
            if let icon = icon {
                icon.draw(in: NSRect(x: padX, y: (height - iconSize) / 2, width: iconSize, height: iconSize),
                          from: .zero, operation: .sourceOver, fraction: 1.0)
            }
            // 常规项：从左向右，每列左对齐、垂直居中（列宽锁定，位置不随内容变化）
            var x = padX + iconW
            let textY = (height - mainLineH) / 2
            for (i, item) in ordered.enumerated() {
                let a = NSAttributedString(string: item.act, attributes: [.font: mainFont, .foregroundColor: NSColor.black])
                a.draw(at: NSPoint(x: x, y: textY))
                x += colWidths[i]
                if i < ordered.count - 1 {
                    let sep = NSAttributedString(string: " · ", attributes: [.font: mainFont, .foregroundColor: NSColor.black])
                    sep.draw(at: NSPoint(x: x, y: textY))
                    x += sepW
                }
            }
            // 双行网速块：右侧固定列，第一行 ↑ 上传、第二行 ↓ 下载，右对齐
            if dualNet {
                let blockX = padX + iconW + textTotalW + netGap
                let up = NSAttributedString(string: netUp, attributes: [.font: netFont, .foregroundColor: NSColor.black])
                let down = NSAttributedString(string: netDown, attributes: [.font: netFont, .foregroundColor: NSColor.black])
                let upW = up.size().width, downW = down.size().width
                let topY = (height - netLineH * 2) / 2
                up.draw(at: NSPoint(x: blockX + netW - upW, y: topY + netLineH))
                down.draw(at: NSPoint(x: blockX + netW - downW, y: topY))
            }
        }
        image.unlockFocus()
        return image
    }

    // MARK: - DashboardActionDelegate 交互处理

    func handleSelectBatteryPreset(_ preset: BatteryLimitPreset) {
        lastErrorMessage = nil
        defaults.set(preset.rawValue, forKey: PrefKeys.savedBatteryLimit)
        store.isApplyingBatteryLimit = true

        bridge.applyBatteryLimit(preset) { [weak self] res in
            guard let self = self else { return }
            self.store.isApplyingBatteryLimit = false
            switch res {
            case .success:
                self.lastErrorMessage = nil
                self.refreshAllTelemetry(recordPowerPoint: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    self.refreshAllTelemetry(recordPowerPoint: false)
                }
            case .failure(let err):
                self.lastErrorMessage = err.localizedDescription
                self.refreshAllTelemetry(recordPowerPoint: false)
                self.showAlert(title: "设置充电上限失败", message: err.localizedDescription)
            }
        }
    }

    func handleSelectThermalProfile(_ profile: ThermalProfilePreset) {
        cancelPendingWakeVerify()
        cancelEcBoostOverlay(restoreHardware: false)
        defaults.set(profile.rawValue, forKey: PrefKeys.savedThermalProfile)
        defaults.set(Int(profile.pairedEcMode.rawValue), forKey: PrefKeys.savedEcFanMode)

        if profile == .autoQuiet {
            isAutoQuietActive = true
            autoGovernor.resetToQuiet()
            cpuSampler.reset()
        } else {
            isAutoQuietActive = false
        }

        let errs = bridge.applyThermalProfile(profile)
        lastErrorMessage = errs.isEmpty ? nil : "部分参数写入失败: \(errs.joined(separator: ", "))"
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleSelectEcFanMode(_ mode: EcFanMode) {
        cancelEcBoostOverlay(restoreHardware: false)
        defaults.set(Int(mode.rawValue), forKey: PrefKeys.savedEcFanMode)
        let ok = bridge.setEcFanMode(mode)
        lastErrorMessage = ok ? nil : "EC 固件档位 \(mode.hexLabel) 写入失败"
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleToggleQuickCool() {
        if ecBoostOverlay == .manualQuickCool {
            cancelEcBoostOverlay(restoreHardware: true)
            lastErrorMessage = nil
            refreshAllTelemetry(recordPowerPoint: false)
            return
        }

        let t = bridge.readThermalTelemetry()
        guard t.ecModeRaw >= 0 else {
            lastErrorMessage = "当前内核未接入 EC 温控切换接口"
            refreshAllTelemetry(recordPowerPoint: false)
            return
        }
        if t.ecFanRpm == 0 && t.ecTempC >= 0 && t.ecTempC <= 45 && EcFanMode(rawValue: Int32(t.ecModeRaw)) == .quiet {
            lastErrorMessage = nil
            refreshAllTelemetry(recordPowerPoint: false)
            return
        }

        let restoreTarget = (ecBoostOverlay == .autoThermalAssist) ? ecBoostRestoreMode : savedPolicyEcMode()
        ecBoostRestoreMode = (restoreTarget == .performance) ? .quiet : restoreTarget
        ecBoostOverlay = .manualQuickCool
        ecBoostElapsedSec = 0
        ecBoostS0CoolSec = 0
        autoEcHotStreak = 0

        let ok = bridge.setEcFanMode(.performance)
        if !ok {
            ecBoostOverlay = .none
            lastErrorMessage = "启动速冷失败：写入 EC 0x15 失败"
        } else {
            lastErrorMessage = nil
        }
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleToggleAutoEcAssist() {
        autoEcThermalAssistEnabled.toggle()
        if !autoEcThermalAssistEnabled && ecBoostOverlay == .autoThermalAssist {
            cancelEcBoostOverlay(restoreHardware: true)
        }
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleToggleGpuSlumber() {
        let next: Int32 = (thermal.gpuSlumberMode > 0) ? 0 : 1
        applySingleSysctl("debug.x1e_gpu_slumber", value: next)
    }

    func handleToggleInputBoostOff() {
        yieldAutoControlToManual()
        let next: Int32 = (thermal.inputBoost == 0) ? 1 : 0
        applySingleSysctl("debug.x1e_input_boost", value: next)
    }

    func handleToggleDdrFloorOff() {
        yieldAutoControlToManual()
        let next: Int32 = (thermal.ddrBwFloor == 0) ? 1 : 0
        applySingleSysctl("debug.x1e_ddr_bw_floor", value: next)
    }

    func handleSelectCpuMode(tag: Int) {
        yieldAutoControlToManual()
        let ok: Bool
        if tag < 0 {
            ok = bridge.setSysctlInt("debug.x1e_cpufreq_gov", value: Int32(-tag))
        } else {
            ok = bridge.setFixedCpuFreq(khz: Int32(tag))
        }
        lastErrorMessage = ok ? nil : "CPU 调频写入失败"
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleSelectThermalLimitC(_ tempC: Int) {
        yieldAutoControlToManual()
        applySingleSysctl("debug.x1e_thermal_limit_c", value: Int32(tempC))
    }

    func handleSetDisplayOptions(_ options: StatusBarDisplayOptions) {
        currentDisplayOptions = options
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleToggleExpanded() {
        store.isExpanded.toggle()
        applyPopoverSize()
    }

    func handleMoveDisplayItem(_ token: String, direction: Int) {
        var order = currentDisplayOrder
        guard let idx = order.firstIndex(of: token) else { return }
        let target = idx + direction
        guard target >= 0 && target < order.count else { return }
        order.swapAt(idx, target)
        currentDisplayOrder = order
        refreshAllTelemetry(recordPowerPoint: false)
    }

    /// 收起态 / 展开态切换 popover 尺寸（收起约两行图表高度，展开为完整面板）
    private func applyPopoverSize() {
        let size = store.isExpanded ? NSSize(width: 420, height: 760) : NSSize(width: 420, height: 330)
        popover.contentSize = size
        if let panel = detachedPanel, panel.isVisible {
            panel.setContentSize(size)
        }
    }

    func handleToggleAutoRestore() {
        autoRestoreOnLaunch.toggle()
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleToggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "自启设置失败: \(error.localizedDescription)"
            showAlert(title: "开机自启切换失败", message: error.localizedDescription)
        }
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleToggleDetachedWindow() {
        if store.isDetachedWindowOpen {
            closeDetachedWindow()
        } else {
            openDetachedWindow()
        }
    }

    func handleCopyDiagnosticSnapshot() {
        refreshAllTelemetry(recordPowerPoint: false)
        let autoDesc = isAutoQuietActive ? "开启 (\(autoGovernor.stage.rawValue))" : "关闭（手动模式）"
        let assistDesc: String
        switch ecBoostOverlay {
        case .manualQuickCool:
            assistDesc = "一键速冷中 (已吹 \(ecBoostElapsedSec)s / 回切 \(ecBoostRestoreMode.hexLabel))"
        case .autoThermalAssist:
            assistDesc = "高温自动联动 0x15 排热中 (已吹 \(ecBoostElapsedSec)s / S0吹冷 \(ecBoostS0CoolSec)s)"
        case .none:
            assistDesc = autoEcThermalAssistEnabled ? "高温自动联动=开（待命）" : "高温自动联动=关"
        }
        let stats = powerEstimator.stats(for: store.selectedWindow)
        let text = bridge.buildDiagnosticSnapshot(
            battery: battery,
            thermal: thermal,
            power: cpuPower,
            powerStats: stats,
            autoModeNote: autoDesc,
            ecAssistNote: assistDesc,
            cpuSnapshot: cpuSnapshot
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        store.showCopiedFeedback()
    }

    func handleManualRefresh() {
        refreshAllTelemetry(recordPowerPoint: false)
    }

    func handleClearError() {
        lastErrorMessage = nil
        store.lastErrorMessage = nil
    }

    func handleQuitApp() {
        NSApp.terminate(nil)
    }

    private func yieldAutoControlToManual() {
        cancelPendingWakeVerify()
        if isAutoQuietActive {
            isAutoQuietActive = false
            defaults.set("manual", forKey: PrefKeys.savedThermalProfile)
        }
    }

    private func applySingleSysctl(_ key: String, value: Int32) {
        let ok = bridge.setSysctlInt(key, value: value)
        lastErrorMessage = ok ? nil : "写入 \(key)=\(value) 失败"
        refreshAllTelemetry(recordPowerPoint: false)
    }

    // MARK: - 格式化与系统弹窗

    private func formatSignedMa(_ ma: Int) -> String {
        if ma > 0 { return "+\(ma) mA" }
        if ma < 0 { return "\(ma) mA" }
        return "0 mA"
    }

    /// 定宽网速文本：固定占位宽度（右对齐填充），避免速率变化导致菜单栏宽度抖动。
    private func fixedRate(_ bps: UInt64) -> String {
        let s = X1EFormat.rate(bps)          // 例如 "1.2 MB/s"
        let target = 9                        // 预留固定宽度（等宽数字字体对齐）
        if s.count >= target { return s }
        return s + String(repeating: " ", count: target - s.count)
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
