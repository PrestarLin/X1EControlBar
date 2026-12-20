import SwiftUI

/// 系统页：处理器 / 内存 / 实时网速 / GPU / 显示·存储 / 运行时长 六张卡，两列网格。
/// 视觉沿用 X1EControlBar 的圆角卡片风格（自绘背景 + 细边框）。
struct SystemPanelsView: View {
    var system: SystemTelemetry

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            cpuCard
            memoryCard
            netCard
            gpuCard
            displayStorageCard
            uptimeCard
        }
    }

    // MARK: - 通用卡片容器

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            content()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func bigValue(_ text: String, unit: String? = nil, tint: Color = .primary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(text)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
            if let unit {
                Text(unit)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func subLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(2)
    }

    private var unavailable: some View {
        Text("数据暂不可用")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
    }

    // MARK: - 处理器

    private var cpuCard: some View {
        card("处理器") {
            if system.cpuValid {
                bigValue(String(format: "%.0f", system.cpuTotalPct), unit: "%")
                subLine(String(format: "用户 %.0f%% · 系统 %.0f%%", system.cpuUserPct, system.cpuSysPct))
            } else {
                unavailable
            }
        }
    }

    // MARK: - 内存

    private var memoryCard: some View {
        card("内存") {
            if system.memValid {
                bigValue(String(format: "%.0f", system.memUsedPct), unit: "%")
                subLine("\(X1EFormat.bytesCompact(system.memUsedBytes)) / \(X1EFormat.bytesCompact(system.memTotalBytes))")
                subLine("应用 \(X1EFormat.bytesCompact(system.memAppBytes)) · 联动 \(X1EFormat.bytesCompact(system.memWiredBytes))")
            } else {
                unavailable
            }
        }
    }

    // MARK: - 实时网速

    private var netCard: some View {
        card("实时网速") {
            if system.netValid {
                bigValue(X1EFormat.rate(system.rxBps), unit: "↓", tint: .cyan)
                subLine("↑ \(X1EFormat.rate(system.txBps))")
                let iface = system.primaryInterface.isEmpty ? "—" : system.primaryInterface
                let ip = system.primaryIpv4.isEmpty ? "" : " · \(system.primaryIpv4)"
                subLine("\(iface)\(ip)")
            } else {
                unavailable
            }
        }
    }

    // MARK: - GPU

    private var gpuCard: some View {
        card("图形 GPU") {
            if system.gpuValid {
                bigValue("\(system.gpuFreqMhz)", unit: "MHz", tint: .purple)
                subLine("上限 \(system.gpuMaxMhz) MHz · 忙 \(system.gpuBusyPct)%")
            } else {
                Text("未接入 GPU 遥测")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 显示 · 存储

    private var displayStorageCard: some View {
        card("显示 / 存储") {
            if system.displayValid || system.storageValid {
                if system.displayValid {
                    let hz = system.displayHz > 0 ? "@\(system.displayHz)Hz" : ""
                    bigValue("\(system.displayW)×\(system.displayH)", tint: .primary)
                    let bl = system.backlightValid ? " · 亮度 \(system.backlightPct)%" : ""
                    subLine("\(hz)\(bl)")
                }
                if system.storageValid {
                    subLine("存储 \(X1EFormat.bytesCompact(system.storageUsedBytes)) / \(X1EFormat.bytesCompact(system.storageTotalBytes))")
                }
            } else {
                unavailable
            }
        }
    }

    // MARK: - 运行时长

    private var uptimeCard: some View {
        card("运行时长") {
            if system.uptimeValid {
                Text(X1EFormat.uptime(system.uptimeSeconds))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                let kern = system.kernelRelease.isEmpty ? "" : " · XNU \(system.kernelRelease)"
                subLine("\(kern)")
                if system.loadValid {
                    subLine(String(format: "负载 %.2f / %.2f / %.2f", system.load1, system.load5, system.load15))
                }
            } else {
                unavailable
            }
        }
    }
}
