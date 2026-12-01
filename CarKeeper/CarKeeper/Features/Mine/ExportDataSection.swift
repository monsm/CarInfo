
import SwiftUI
import UIKit

struct ExportDataSection: View {
    private let store = AppStore.shared
    @State private var exportType: ExportType = .trips
    @State private var isExporting = false
    @State private var exportURL: URL?
    @State private var showSuccess = false
    @State private var previewFull = false
    @Environment(\.cardViewport) private var cardViewport

    enum ExportType: String, CaseIterable {
        case trips = "行程记录"
        case charging = "充电记录"
        case commands = "指令历史"
        case diagnostics = "诊断报告"
    }

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: TokensSpacing.lg) {
                DSSectionHeader(title: "导出")

                DSSegmentPicker(options: ExportType.allCases.map { (value: $0, title: $0.rawValue) },
                                selection: $exportType,
                                label: "导出类型")

                previewCard

                VStack(spacing: TokensSpacing.sm) {
                    Button(action: exportAsCSV) {
                        HStack(spacing: TokensSpacing.sm) {
                            Image(safeSymbol: "doc.plaintext", fallback: "doc.plaintext")
                            Text("导出 CSV")
                        }
                    }
                    .buttonStyle(DSPrimaryButtonStyle())
                    .disabled(isExporting)

                    Button(action: exportAsHTML) {
                        HStack(spacing: TokensSpacing.sm) {
                            Image(safeSymbol: "doc.richtext", fallback: "doc.richtext")
                            Text("导出 HTML")
                        }
                    }
                    .buttonStyle(DSSecondaryButtonStyle())
                    .disabled(isExporting)
                }
            }
        }
        .alert("导出成功", isPresented: $showSuccess) {
            Button("分享", action: shareExportedFile)
            Button("关闭", role: .cancel) {}
        } message: {
            if let url = exportURL {
                Text("文件已保存至：\(url.lastPathComponent)")
            }
        }
        .accessibilityLabel(Text("数据导出工具"))
    }

    private var previewCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                Text("导出预览")
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.secondary)

                let plan = previewPlan
                Text(plan.text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(TokensSpacing.sm)
                    .background(TokensPalette.fillSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: TokensRadius.small, style: .continuous))

                if plan.restLines > 0 {
                    DSCardMoreRow(rest: plan.restLines, unit: "行",
                                  screens: plan.screens, open: false) {
                        withAnimation(TokensMotion.count) { previewFull = true }
                    }
                } else if previewFull, plan.truncatable {
                    DSCardMoreRow.collapse {
                        withAnimation(TokensMotion.count) { previewFull = false }
                    }
                }
            }
        }
    }

    private var previewPlan: CardFit.TextPlan {
        let text = previewLines.joined(separator: "\n")
        let width = max(0, cardViewport.width - 2 * StackSpec.Card.padH
                        - 2 * TokensSpacing.md - 2 * TokensSpacing.sm)
        let reserved = CardFit.textHeight("导出预览", style: .caption, width: width)
            + TokensSpacing.sm * 2
        let plan = CardFit.plan(text: text, style: .monoCaption, width: width,
                                viewport: cardViewport, reserved: reserved)
        if previewFull {
            return CardFit.TextPlan(text: text, restLines: 0, screens: plan.screens,
                                    truncatable: plan.truncatable)
        }
        return plan
    }

    private var previewLines: [String] {
        switch exportType {
        case .trips:
            let first = store.trip.tripHistory.first
            return [
                "时间,里程(km),能耗(kWh/100km),开始SOC,结束SOC",
                first.map { row in
                    "\(row.startTime),\(row.distanceKm),\(row.avgEfficiency ?? 0),\(row.startSoc), \(row.endSoc)"
                } ?? "暂无数据"
            ]
        case .charging:
            // Round 4：这里原来不管有没有数据，永远硬编码显示"暂无充电记录"——
            // App 里其实一直在记 SOC/续航采样（ChargeStore.energyHistory，隐私面板
            // 里"SOC 采样"那一行用的就是它），只是这个导出入口没接上，形同虚设。
            // 接上真实数据，字段也从编不出来的"开始时间/结束时间/kWh/费用"
            // 换成这份数据真正有的字段。
            let firstEnergy = store.charge.energyHistory.first
            return [
                "时间,SOC(%),续航(km)",
                firstEnergy.map { "\($0.timestamp),\($0.soc),\($0.range)" } ?? "暂无数据"
            ]
        case .commands:
            let first = store.control.commandHistory.first
            return [
                "时间,指令,状态,耗时",
                first.map { "\($0.startedAt),\($0.name),\($0.success ? "成功" : "失败"),\($0.durationText)" } ?? "暂无记录"
            ]
        case .diagnostics:
            // Round 4：同样原来是句"开发中"的占位字符串，点"导出"也会把这句话真的
            // 写进 CSV/HTML 文件分享出去。App 里"健康"页本就有一份诊断结论
            // （RawDataSection.swift 的 analysisBlocks() 用的是同一个 AN.summarize），
            // 这里接上同一份数据源，不再是假的。
            return diagnosticsRows().prefix(3).map { "\($0.0)：\($0.1)" }
        }
    }

    private func diagnosticsRows() -> [(String, String)] {
        let s = AN.summarize(store.caches, store.vehicle.car)
        var rows: [(String, String)] = [("综合状态", s.overall.title)]
        if !s.overall.sub.isEmpty { rows.append(("说明", s.overall.sub)) }
        for d in s.domains {
            if !d.title.isEmpty { rows.append((d.label, d.title)) }
            for r in d.reasons { rows.append((d.label, r.t)) }
        }
        return rows
    }

    private func exportAsCSV() {
        isExporting = true
        Task {
            defer { isExporting = false }
            let content = csvContent
            let filename = "\(exportType.rawValue)_\(Date().formatted(date: .abbreviated, time: .standard)).csv"
            if let url = saveToFile(content, filename: filename) {
                exportURL = url
                showSuccess = true
            } else {
                // Round 5 arbitration：原来没有 else 分支，saveToFile 写入失败
                // 时界面只是悄悄什么都没发生，用户完全不知道"导出"到底成没成功。
                ToastManager.shared.show("导出失败，请检查存储空间", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    private func exportAsHTML() {
        isExporting = true
        Task {
            defer { isExporting = false }
            let html = pdfHTMLContent
            let filename = "\(exportType.rawValue)_\(Date().formatted(date: .abbreviated, time: .standard)).html"
            if let url = saveHTML(html, filename: filename) {
                exportURL = url
                showSuccess = true
            } else {
                ToastManager.shared.show("导出失败，请检查存储空间", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    private var csvContent: String {
        var lines: [String] = []
        switch exportType {
        case .trips:
            lines = ["时间,里程(km),能耗(kWh/100km),开始SOC,结束SOC,时长"]
            for t in store.trip.tripHistory {
                var parts: [String] = []
                parts.append("\(t.startTime)")
                parts.append(String(format: "%.1f", t.distanceKm))
                let eff = t.avgEfficiency.map { String(format: "%.1f", $0) } ?? ""
                parts.append(eff)
                parts.append("\(t.startSoc)")
                parts.append("\(t.endSoc)")
                parts.append(t.durationText)
                lines.append(parts.joined(separator: ","))
            }
        case .commands:
            lines = ["时间,指令名称,状态,耗时"]
            for cmd in store.control.commandHistory {
                lines.append("\(cmd.startedAt),\(cmd.name),\(cmd.success ? "成功" : "失败"),\(cmd.durationText)")
            }
        case .charging:
            lines = ["时间,SOC(%),续航(km)"]
            for e in store.charge.energyHistory {
                lines.append("\(e.timestamp),\(e.soc),\(e.range)")
            }
        case .diagnostics:
            lines = ["分类,结论"]
            for row in diagnosticsRows() { lines.append("\(row.0),\(row.1)") }
        }
        return lines.joined(separator: "\n")
    }

    private var pdfHTMLContent: String {
        """
        <html><head><style>
            body { font-family: -apple-system, sans-serif; padding: 20px; }
            h1 { color: #007AFF; }
            table { border-collapse: collapse; width: 100%; }
            td, th { border: 1px solid #ddd; padding: 8px; text-align: left; }
            th { background: #f5f5f5; }
            @media (prefers-color-scheme: dark) {
                /* Round 5 arbitration：原来完全没有深色模式适配，用户在系统深色
                   模式下用 Mail/Safari 打开这份导出文件会看到固定浅色背景、与
                   App 主体的深浅色动态适配体系脱节。补一段基础的背景/文字/表格
                   反色规则。 */
                body { background: #1c1c1e; color: #eee; }
                h1 { color: #4da3ff; }
                th { background: #2c2c2e; }
                td, th { border-color: #444; }
            }
        </style></head><body>
        <h1>CarKeeper \(exportType.rawValue) 报告</h1>
        <p>导出时间: \(Date().formatted(date: .numeric, time: .shortened))</p>
        <table>
        <tr><th>项目</th><th>数值</th></tr>
        \(pdfTableRows)
        </table>
        </body></html>
        """
    }

    private var pdfTableRows: String {
        switch exportType {
        case .trips:
            return store.trip.tripHistory.prefix(5).map { t in
                "<tr><td>\(t.startTime)</td><td>\(String(format:"%.1f km", t.distanceKm))</td></tr>"
            }.joined()
        case .charging:
            return store.charge.energyHistory.prefix(5).map { e in
                "<tr><td>\(e.timestamp)</td><td>SOC \(e.soc)% · \(e.range) km</td></tr>"
            }.joined()
        case .commands:
            return store.control.commandHistory.prefix(5).map { c in
                "<tr><td>\(c.startedAt)</td><td>\(c.name) · \(c.success ? "成功" : "失败")</td></tr>"
            }.joined()
        case .diagnostics:
            return diagnosticsRows().prefix(10).map { "<tr><td>\($0.0)</td><td>\($0.1)</td></tr>" }.joined()
        }
    }

    private func saveToFile(_ content: String, filename: String) -> URL? {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent(filename)
        // Round 5 arbitration：原来用 `try?` 吞掉错误后仍然无条件 `return
        // fileURL`，等于这个函数永远不会返回 nil——哪怕磁盘写入真的失败，
        // 调用方的 `if let url = saveToFile(...)` 分支也会一直走成功路径，
        // 弹出"导出成功"。改成和 saveHTML 一致的 do/catch，写入失败时老实
        // 返回 nil。
        do {
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            return nil
        }
    }

    private func saveHTML(_ html: String, filename: String) -> URL? {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent(filename)
        do {
            try html.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            return nil
        }
    }

    private func shareExportedFile() {
        guard let url = exportURL else { return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            windowScene.windows.first?.rootViewController?.present(vc, animated: true)
        }
    }
}

struct ExportDataSection_Previews: PreviewProvider {
    static var previews: some View {
        ScrollView { ExportDataSection() }
    }
}
