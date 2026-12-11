import SwiftUI
import Charts
import AppKit

struct Workbench: View {
    @Bindable var state: PreviewState
    @State private var sort = ModelSort.tokens
    @State private var descending = true
    @State private var measured = false
    @State private var trendCosts = true
    @State private var projectQuery = ""
    @State private var activityQuery = ""
    @State private var cumulativeProjects = false
    @State private var projectSort = ProjectSort.date
    @State private var projectDescending = true
    @State private var activityView = false
    @State private var expandedProject: String?
    @State private var expandedActivity: String?
    @FocusState private var projectSearchFocused: Bool
    // Offscreen fixtures must never schedule real reads.
    var fixtureMode = false
    init(state: PreviewState, fixtureMode: Bool = false, activityView: Bool = false, cumulative: Bool = false, expanded: String? = nil, query: String = "") {
        self.state = state
        self.fixtureMode = fixtureMode
        _activityView = State(initialValue: activityView)
        _cumulativeProjects = State(initialValue: cumulative)
        _expandedProject = State(initialValue: expanded)
        _expandedActivity = State(initialValue: expanded)
        _projectQuery = State(initialValue: query)
        _activityQuery = State(initialValue: query)
    }
    private var showingCumulative: Bool { state.page == .projects && cumulativeProjects }
    var summary: Summary { state.snapshot.summary(state.tool,state.period,visible: state.visibleTools) }
    var reportRange: ReportRange { ReportRange(state.period) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 204)
            Divider()
            VStack(spacing: 0) {
                header.padding(.horizontal,20).padding(.vertical,12)
                Divider().opacity(0.65)
                ScrollView {
                    VStack(alignment: .leading,spacing: 14) {
                        HStack(spacing: 10) {
                            Group {
                                if state.page == .projects { Image(systemName: "folder").font(.system(size: 21)) }
                                else { ToolIcon(tool: state.tool, size: 26) }
                            }.frame(width: 42,height: 40).background(wash,in: RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                            Text(state.page == .projects ? "项目 · \(state.tool.rawValue)" : state.tool.rawValue).font(.system(size: state.page == .projects ? 26 : 29,weight: .bold)).tracking(-0.6)
                            Spacer()
                        }
                        if state.page != .projects && state.snapshot.status != "已读取" {
                            Label(state.snapshot.status, systemImage: "exclamationmark.circle")
                                .font(.caption).foregroundStyle(accentText)
                        }
                        switch state.page {
                        case .overview: overview
                        case .models: modelsPage
                        case .history: historyPage
                        case .trends: trendsPage
                        case .projects: projectsPage
                        }
                    }.padding(20).frame(maxWidth: .infinity,alignment: .leading)
                }
            }
        }.background(.white).foregroundStyle(ink).preferredColorScheme(.light)
            .sheet(isPresented: $state.showSettings) { SettingsPanel(state: state) }
            .alert("Luma 有可用更新", isPresented: Binding(get: { state.updates.showReminder }, set: { state.updates.showReminder = $0 })) {
                Button("查看更新") { state.showSettings = true }
                Button("稍后", role: .cancel) { }
            } message: { Text(state.updates.status + "，可在设置中查看更新日志。") }
            .task { if !fixtureMode { await state.refreshWhileVisible() } }
    }
    var sidebar: some View {
        VStack(alignment: .leading,spacing: 12) {
            Brand().padding(.horizontal,14).padding(.top,32).padding(.bottom,16)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach([Tool.all] + state.visibleTools) { t in
                        Button { state.tool = t } label: {
                            HStack(spacing: 10) {
                                ToolIcon(tool: t, size: 22).frame(width: 24)
                                VStack(alignment: .leading,spacing: 7) {
                                    Text(t.rawValue).font(.system(size: 14,weight: state.tool == t ? .semibold : .medium))
                                    if t != .all {
                                        let q = state.snapshot.quota(t)
                                        if let item = q?.primary {
                                            HStack(spacing: 6) { Track(value: item.window.remaining,height: 6); Text(percent(item.window.remaining)).font(.system(size: 10)).monospacedDigit() }
                                            Text(item.label).font(.system(size: 10)).foregroundStyle(muted).lineLimit(1).help(item.label)
                                            if item.window.isStale { Text(item.window.status).font(.system(size: 10)).foregroundStyle(accentText) }
                                        } else if let balance = q?.balance {
                                            Text(balance).font(.system(size: 10)).foregroundStyle(muted)
                                        } else {
                                            Text("无额度记录").font(.system(size: 10)).foregroundStyle(muted)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal,12).padding(.vertical,11).frame(maxWidth: .infinity,alignment: .leading)
                                .background(state.tool == t ? wash : .white,in: RoundedRectangle(cornerRadius: 10))
                                .overlay(alignment: .leading) { if state.tool == t { Capsule().fill(coral).frame(width: 3).padding(.vertical,3) } }
                        }.buttonStyle(.plain).accessibilityAddTraits(state.tool == t ? .isSelected : [])
                    }
                }
            }.frame(maxHeight: .infinity)
            Divider()
            Button { state.showSettings = true } label: { Label("设置",systemImage: "gearshape").font(.system(size: 14)).frame(maxWidth: .infinity,alignment: .leading).padding(10) }.buttonStyle(.plain)
            Text("本地记录 · 只读").font(.caption).foregroundStyle(muted).padding(.leading,10)
        }.padding(10)
    }
    var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 3) {
                ForEach(Page.allCases) { page in
                    Button { state.page = page } label: {
                        Label(page.rawValue, systemImage: pageIcon(page))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(state.page == page ? Color.white : muted)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background {
                                if state.page == page {
                                    Capsule().fill(ink)
                                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                }
                            }
                            .contentShape(Capsule())
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(state.page == page ? .isSelected : [])
                }
            }
            .padding(3)
            .background(wash, in: Capsule())
            .accessibilityElement(children: .contain)
            .accessibilityLabel("页面导航")
            Spacer(minLength: 4)
            Menu {
                ForEach(Period.allCases) { period in
                    Button { state.period = period } label: {
                        if state.period == period {
                            Label(period.rawValue, systemImage: "checkmark")
                        } else {
                            Text(period.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(state.period.rawValue).fontWeight(.medium)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 12))
                .foregroundStyle(ink)
                .padding(.horizontal, 13)
                .frame(height: 32)
                .background(wash, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("时间范围")
            .accessibilityValue(showingCumulative ? "累计不限区间" : state.period.rawValue)
            .disabled(showingCumulative)
            .padding(.horizontal, state.page == .projects ? 10 : 0)
            .frame(height: state.page == .projects ? 32 : nil)
            .background(state.page == .projects ? wash : .clear, in: Capsule())
            .help(showingCumulative ? "累计统计不受时间范围限制；切回区间恢复选择" : "选择时间范围")
            if let updated = state.snapshot.modified {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let stale = context.date.timeIntervalSince(updated) > 300
                    Text(stale ? "记录较旧" : "已更新")
                        .font(.caption2).foregroundStyle(stale ? accentText : muted)
                        .help("更新于 \(dateTime(updated))；本地记录，非实时")
                        .accessibilityLabel("更新于 \(dateTime(updated))，\(stale ? "记录较旧" : "本地记录")")
                }
            }
            if state.page == .projects {
                Button { if !fixtureMode { state.refresh() } } label: { Image(systemName: "arrow.clockwise").frame(width: 32,height: 32) }
                    .buttonStyle(ProjectPillStyle()).help(state.snapshot.sourceLine + " · 点击重读").accessibilityLabel("重读本地记录")
            } else {
                Button { if !fixtureMode { state.refresh() } } label: { Image(systemName: "arrow.clockwise").frame(width: 28,height: 28) }.buttonStyle(.plain).help(state.snapshot.sourceLine + " · 点击重读").accessibilityLabel("重读本地记录")
            }
        }
    }

    private func pageIcon(_ page: Page) -> String {
        switch page {
        case .overview: "square.grid.2x2"
        case .models: "chart.bar.xaxis"
        case .history: "clock.arrow.circlepath"
        case .trends: "chart.xyaxis.line"
        case .projects: "folder"
        }
    }
    var metrics: some View {
        HStack(spacing: 12) {
            Metric(icon: "square.3.layers.3d",value: token(summary.tokens),label: state.tool == .all && summary.knownTools < state.visibleTools.count ? "Token · \(summary.knownTools)/\(state.visibleTools.count) 工具" : "Token · \(state.period.rawValue)")
            Metric(icon: "creditcard",value: summary.price.text,label: state.tool == .all && summary.pricedTools < state.visibleTools.count ? "估算 USD · \(summary.pricedTools)/\(state.visibleTools.count) 工具" : "估算 USD")
                .help("按 API 价格估算，非实际订阅账单；仅统计美元金额，以记录生成时的统计范围为准。")
            if state.tool == .all {
                Metric(icon: "square.stack.3d.up",value: "\(summary.models.count)",label: "已记录模型")
            } else if let output = summary.partialOutput {
                Metric(icon: "arrow.up",value: token(output),label: "已知输出 Token")
            } else if let measuredSpeed = summary.speed {
                Metric(icon: "bolt",value: speed(measuredSpeed),label: "平均输出速度")
            } else if let credits = summary.credits {
                Metric(icon: "creditcard",value: credits.formatted(),label: "原生积分")
            } else if let sessions = summary.sessions {
                Metric(icon: "bubble.left.and.bubble.right",value: sessions.formatted(),label: "会话数")
            }
        }
    }
    var overview: some View {
        let tools = state.selectedTools
        let quotaTools = tools.filter { state.snapshot.quota($0) != nil }
        let hasDaily = state.snapshot.ledger.days(state.tool, range: reportRange, visible: state.visibleTools).contains { $0.tokens != nil }
        return VStack(alignment: .leading,spacing: 14) {
            metrics
            if state.visibleTools.isEmpty {
                Card { EmptyState(icon: "square.grid.2x2", message: "暂无可用统计。请先准备本机统计数据，或在设置中管理工具。") }
            }
            if !quotaTools.isEmpty || hasDaily {
                HStack(alignment: .top,spacing: 12) {
                    if quotaTools.count == 1, let tool = quotaTools.first, let quota = state.snapshot.quota(tool) {
                        QuotaGauge(tool: tool,quota: quota, showToolName: state.tool == .all).frame(maxWidth: .infinity)
                    } else if !quotaTools.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("剩余额度").font(.headline)
                                ForEach(quotaTools) { tool in
                                    if let quota = state.snapshot.quota(tool) {
                                        Text(tool.rawValue).font(.subheadline.weight(.semibold))
                                        if let balance = quota.balance { Text(balance).font(.title3.bold()).foregroundStyle(accentText) }
                                        ForEach(quota.windows) { item in quotaLine(item.label, item.window) }
                                    }
                                }
                            }
                        }
                    }
                    if hasDaily {
                        Card { UsageChart(ledger: state.snapshot.ledger, tool: state.tool, range: reportRange, visible: state.visibleTools) }.frame(maxWidth: .infinity)
                    }
                }
            }
            if !quotaTools.isEmpty && quotaTools.count < tools.count {
                Text("额度记录 \(quotaTools.count)/\(tools.count) 个工具")
                    .font(.caption).foregroundStyle(muted)
                    .help("暂无额度记录：\(tools.filter { !quotaTools.contains($0) }.map(\.rawValue).joined(separator: "、"))")
            }
            if !summary.models.isEmpty { ModelGrid(summary: summary) }
            if let cache = summary.cache {
                Card(padding: 12) {
                    HStack { Label("缓存命中",systemImage: "square.3.layers.3d"); Text(percent(cache)).font(.title3.bold()).foregroundStyle(accentText); Spacer(); Text("采用工具汇总统计").font(.caption).foregroundStyle(muted) }
                }
            }
            if quotaTools.isEmpty || !hasDaily || summary.models.isEmpty {
                Label("\([quotaTools.isEmpty ? "额度" : nil, !hasDaily ? "每日用量" : nil, summary.models.isEmpty ? "模型明细" : nil].compactMap { $0 }.joined(separator: "、"))暂无可用记录", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(muted)
            }
        }
    }
    private func quotaLine(_ label: String, _ window: QuotaWindow) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(label); Spacer(); Text("剩余 \(percent(window.remaining))").monospacedDigit().foregroundStyle(accentText) }
                .font(.caption.weight(.medium))
            Track(value: window.remaining)
            Text(window.isStale ? "\(window.status) · \(window.resetText)" : window.resetText).font(.caption2).foregroundStyle(muted)
        }
    }
    var modelsPage: some View {
        VStack(alignment: .leading,spacing: 14) {
            metrics
            Card { HStack { Text("模型性能").font(.headline); InfoTip(text: "— 表示未知或未提供。首字延迟为中位数；成本按 USD 估算和排序，不跨币种换算。非实际账单。"); Spacer(); Toggle("仅有性能样本",isOn: $measured); Picker("排序",selection: $sort) { ForEach(ModelSort.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 155); Button { descending.toggle() } label: { Label(descending ? "降序" : "升序",systemImage: descending ? "arrow.down" : "arrow.up") } } }
            ModelGrid(summary: summary,sort: sort,descending: descending,onlyMeasured: measured)
        }
    }
    var historyPage: some View {
        VStack(alignment: .leading,spacing: 12) {
            Card { QuotaHistoryChart(history: state.snapshot.history, tool: state.tool, range: reportRange, visible: state.visibleTools) }
        }
    }
    var trendsPage: some View {
        VStack(alignment: .leading,spacing: 14) {
            metrics
            Card {
                VStack(alignment: .leading,spacing: 12) {
                    Picker("趋势指标",selection: $trendCosts) { Text("API 成本").tag(true); Text("Token").tag(false) }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                    UsageChart(ledger: state.snapshot.ledger, tool: state.tool, range: reportRange, visible: state.visibleTools, costs: trendCosts)
                }
            }
            Card { ActivityCalendar(ledger: state.snapshot.ledger, tool: state.tool, range: reportRange, visible: state.visibleTools) }
        }
    }
    private var projectRange: ReportRange? { cumulativeProjects ? nil : reportRange }
    var projectsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                projectSegments(selection: $activityView, first: "路径汇总", second: "账本活动")
                Spacer(minLength: 4)
                projectSegments(selection: $cumulativeProjects, first: "区间", second: "累计")
            }
            HStack(spacing: 8) {
                projectSearch
                Spacer(minLength: 4)
                if !activityView {
                    Menu {
                        ForEach(ProjectSort.allCases) { field in
                            Button { projectSort = field } label: {
                                if projectSort == field { Label(field.rawValue, systemImage: "checkmark") }
                                else { Text(field.rawValue) }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("排序：\(projectSort.rawValue)")
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 34).background(wash, in: Capsule())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .padding(.horizontal, 12).frame(height: 34).background(wash, in: Capsule())
                        .accessibilityLabel("排序字段").accessibilityValue(projectSort.rawValue)
                    Button { projectDescending.toggle() } label: {
                        Label(projectDescending ? "降序" : "升序", systemImage: projectDescending ? "arrow.down" : "arrow.up")
                            .padding(.horizontal, 12).frame(height: 34)
                    }.buttonStyle(ProjectPillStyle()).accessibilityLabel("排序方向").accessibilityValue(projectDescending ? "降序" : "升序")
                } else {
                    Label("最近活动优先", systemImage: "arrow.down").font(.caption).foregroundStyle(muted)
                }
            }
            if activityView { projectActivityPage } else { projectSummaryPage }
        }
    }

    private func projectSegments(selection: Binding<Bool>, first: String, second: String) -> some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { value in
                Button { selection.wrappedValue = value } label: {
                    Text(value ? second : first).padding(.horizontal, 14).frame(height: 28).fixedSize()
                }.buttonStyle(ProjectPillStyle(selected: selection.wrappedValue == value))
                    .accessibilityAddTraits(selection.wrappedValue == value ? .isSelected : [])
            }
        }.padding(3).background(wash, in: Capsule())
    }

    private var projectSearch: some View {
        let prompt = activityView ? "搜索名称或工具" : "搜索项目、路径、模型或工具"
        let query = activityView ? $activityQuery : $projectQuery
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(muted).accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if query.wrappedValue.isEmpty {
                    Text(prompt).foregroundStyle(muted).allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("", text: query)
                    .textFieldStyle(.plain).focused($projectSearchFocused).accessibilityLabel(prompt)
            }
            Button { query.wrappedValue = ""; projectSearchFocused = true } label: {
                Image(systemName: "xmark.circle.fill").frame(width: 26, height: 26)
            }.buttonStyle(ProjectPillStyle()).disabled(query.wrappedValue.isEmpty).accessibilityLabel("清除搜索")
        }.font(.system(size: 13)).padding(.leading, 12).padding(.trailing, 4).frame(height: 34)
            .frame(maxWidth: 330).background(wash, in: Capsule())
            .overlay { Capsule().strokeBorder(projectSearchFocused ? accentText : line, lineWidth: projectSearchFocused ? 1.5 : 1) }
    }

    private func projectCaption(_ title: String, count: Int, total: Int, status: String, info: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(count == total ? "\(total) 条" : "\(count)/\(total) 条").font(.caption).foregroundStyle(muted).monospacedDigit()
            InfoTip(text: info)
            Spacer(minLength: 4)
            Text(status).font(.caption).foregroundStyle(muted).multilineTextAlignment(.trailing)
        }
    }

    private var projectSummaryPage: some View {
        let cache = state.snapshot.projects
        let rows = cache.rows(state.tool, range: projectRange, visible: state.visibleTools)
        let filtered = ProjectStatistics.filtered(rows, query: projectQuery, sort: projectSort, descending: projectDescending)
        let covered = Set(rows.flatMap(\.tools))
        let missing = state.selectedTools.filter { !covered.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            projectCaption("项目列表", count: filtered.count, total: rows.count, status: cumulativeProjects ? "累计" : reportRange.label, info: "仅统计已归属项目，不代表完整用量。— 表示缺失或无效；USD 为 API 估算，非实际账单。")
            if !rows.isEmpty && cache.status != "项目统计缓存已读取" {
                Label(cache.status, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(accentText)
            }
            if !rows.isEmpty && !missing.isEmpty {
                Label("暂无路径统计：\(missing.map(\.rawValue).joined(separator: "、"))。可查看账本活动。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    summaryColumns(name: "项目 / 路径", tokens: "Token", cost: "估算 USD", sessions: "会话数", date: "最近活动", header: true)
                        .background(wash)
                    if filtered.isEmpty {
                        EmptyState(icon: rows.isEmpty ? "folder" : "magnifyingglass", message: rows.isEmpty ? (cache.status == "项目统计缓存已读取" ? "所选范围暂无项目统计，可查看账本活动。" : "\(cache.status)，可查看账本活动。") : "没有匹配的项目，请调整搜索。")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(filtered) { project in
                                Divider().padding(.horizontal, 12)
                                let expanded = expandedProject == project.id
                                Button { expandedProject = expanded ? nil : project.id } label: {
                                    summaryColumns(name: project.displayName, path: project.path, tokens: project.tokenText, cost: project.priceText, sessions: project.sessionText, date: project.lastActive.map { reportRange.key($0) } ?? "—", expanded: expanded)
                                }.buttonStyle(ProjectRowStyle(expanded: expanded))
                                    .accessibilityLabel("\(project.displayName)，路径 \(project.path)，Token \(project.tokenText)，估算 USD \(project.priceText)，会话 \(project.sessionText)，最近活动 \(project.lastActive.map { reportRange.key($0) } ?? "未知")")
                                    .accessibilityValue(expanded ? "已展开" : "已收起")
                                    .accessibilityHint("查看项目详情")
                                if expanded {
                                    VStack(alignment: .leading, spacing: 10) {
                                        detailField("完整路径", project.path)
                                        detailField("已记录指标 · Token / USD / 去重会话", "\(project.tokenText) / \(project.priceText) / \(project.sessionText)")
                                        detailField("已记录模型", project.models.isEmpty ? "—" : project.models.joined(separator: "、"))
                                        detailField("来源工具", project.sourceText)
                                        detailField("活跃日期 · \(project.dates.count) 天", project.dates.sorted().map { reportRange.key($0) }.joined(separator: "、"))
                                    }.padding(14).padding(.leading, 22).frame(maxWidth: .infinity, alignment: .leading).background(wash.opacity(0.65))
                                }
                            }
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
    }

    private func summaryColumns(name: String, path: String? = nil, tokens: String, cost: String, sessions: String, date: String, header: Bool = false, expanded: Bool = false) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if !header { Image(systemName: expanded ? "folder.fill" : "folder").font(.system(size: 17)).foregroundStyle(expanded ? accentText : muted).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).fontWeight(header ? .medium : .semibold).lineLimit(1).truncationMode(.middle).help(name)
                    if let path { Text(path).font(.caption).foregroundStyle(muted).lineLimit(1).truncationMode(.middle).help(path) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, alignment: .leading)
            projectCell(tokens, width: 104, header: header)
            projectCell(cost, width: 112, header: header)
            projectCell(sessions, width: 62, header: header)
            projectCell(date, width: 90, header: header)
            Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted).opacity(header ? 0 : 1).frame(width: 16).accessibilityHidden(true)
        }.font(.system(size: 12)).foregroundStyle(header ? muted : ink).padding(.horizontal, 12).frame(minHeight: header ? 32 : 52).contentShape(Rectangle())
    }

    private func projectCell(_ value: String, width: CGFloat, header: Bool) -> some View {
        Text(value).fontWeight(header ? .medium : .regular).monospacedDigit().lineLimit(1).truncationMode(.middle)
            .minimumScaleFactor(0.85).frame(width: width, alignment: .trailing).help(value)
    }

    private func detailField(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(muted)
            Text(value.isEmpty ? "—" : value).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.accessibilityElement(children: .combine)
    }

    private var projectActivityPage: some View {
        let projects = state.snapshot.ledger.projectActivity(state.tool, range: projectRange, visible: state.visibleTools)
        let query = activityQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = projects.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.tool.rawValue.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 10) {
            projectCaption("活动记录", count: filtered.count, total: projects.count, status: cumulativeProjects ? "累计" : reportRange.label, info: "仅记录项目名称和活动日期。同名项目可能无法区分，不与路径汇总合并，也不分摊用量或费用。")
            if !projects.isEmpty && state.snapshot.ledger.status != "已读取" {
                Label(state.snapshot.ledger.status, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(accentText)
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    activityColumns(name: "项目名称", source: "来源工具", first: "首次记录", last: "最近活动", days: "活跃天数", header: true).background(wash)
                    if filtered.isEmpty {
                        EmptyState(icon: projects.isEmpty ? "clock" : "magnifyingglass", message: projects.isEmpty ? (state.snapshot.ledger.status == "已读取" ? "所选范围暂无活动记录" : state.snapshot.ledger.status) : "没有匹配的活动，请调整搜索。")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(filtered) { project in
                                Divider().padding(.horizontal, 12)
                                let expanded = expandedActivity == project.id
                                Button { expandedActivity = expanded ? nil : project.id } label: {
                                    activityColumns(name: project.name, source: project.tool.rawValue, first: project.dates.min().map { reportRange.key($0) } ?? "—", last: project.lastActive.map { reportRange.key($0) } ?? "—", days: "\(project.dates.count) 天", expanded: expanded)
                                }.buttonStyle(ProjectRowStyle(expanded: expanded)).accessibilityValue(expanded ? "已展开" : "已收起").accessibilityHint("查看活动日期")
                                if expanded {
                                    VStack(alignment: .leading, spacing: 10) {
                                        detailField("项目名称", project.name)
                                        detailField("活跃日期", project.dates.sorted().map { reportRange.key($0) }.joined(separator: "、"))
                                    }.padding(14).padding(.leading, 22).frame(maxWidth: .infinity, alignment: .leading).background(wash.opacity(0.65))
                                }
                            }
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
    }

    private func activityColumns(name: String, source: String, first: String, last: String, days: String, header: Bool = false, expanded: Bool = false) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if !header { Image(systemName: "folder").foregroundStyle(muted).accessibilityHidden(true) }
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(name)
            }.frame(maxWidth: .infinity, alignment: .leading)
            projectCell(source, width: 104, header: header)
            projectCell(first, width: 90, header: header)
            projectCell(last, width: 90, header: header)
            projectCell(days, width: 72, header: header)
            Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted).opacity(header ? 0 : 1).frame(width: 16).accessibilityHidden(true)
        }.font(.system(size: 12)).foregroundStyle(header ? muted : ink).padding(.horizontal, 12).frame(minHeight: header ? 32 : 44).contentShape(Rectangle())
    }
}

// Native Buttons retain keyboard activation; these styles only change appearance.
private struct ProjectPillStyle: ButtonStyle {
    var selected = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(selected ? Color.white : ink)
            .background(selected ? ink : wash, in: Capsule())
            .overlay { Capsule().strokeBorder(focused ? accentText : .clear, lineWidth: 2) }
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.65 : 1)
    }
}

private struct ProjectRowStyle: ButtonStyle {
    var expanded: Bool
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed || expanded ? wash : .white)
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? accentText : .clear, lineWidth: 2) }
    }
}

struct SettingsPanel: View {
    @Bindable var state: PreviewState
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("设置").font(.title2.bold()); Spacer(); Text("更改自动保存").font(.caption).foregroundStyle(muted) }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SoftwareUpdateCard(updates: state.updates)
                    VStack(alignment: .leading, spacing: 8) {
                        Label("菜单栏", systemImage: "menubar.rectangle").font(.headline)
                        Card(padding: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle("菜单栏显示额度", isOn: $state.showStatusQuota).toggleStyle(.switch).tint(coral)
                                description("在 macOS 顶部显示所选额度，关闭后仅显示 Luma 图标。")
                                if state.showStatusQuota {
                                    HStack {
                                        Text("额度来源"); Spacer()
                                        Menu {
                                            Button { state.statusQuotaToolID = "auto"; state.statusQuotaPeriod = "auto" } label: {
                                                if state.statusQuotaToolID == "auto" { Label("自动选择", systemImage: "checkmark") } else { Text("自动选择") }
                                            }
                                            ForEach(Tool.registry) { tool in
                                                Button { state.statusQuotaToolID = tool.id; state.statusQuotaPeriod = "auto" } label: {
                                                    let title = tool.rawValue + (!state.visibleTools.contains(tool) ? "（已隐藏）" : state.snapshot.quota(tool) == nil ? "（暂无额度）" : "")
                                                    if state.statusQuotaToolID == tool.id { Label(title, systemImage: "checkmark") } else { Text(title) }
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 6) { Text(Tool.registry.first { $0.id == state.statusQuotaToolID }?.rawValue ?? "自动选择"); Image(systemName: "chevron.down").font(.caption2) }
                                                .padding(.horizontal, 10).padding(.vertical, 7).background(wash, in: Capsule())
                                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("额度来源")
                                    }
                                    HStack {
                                        Text("额度周期"); Spacer()
                                        Menu {
                                            ForEach(quotaPeriodOptions, id: \.self) { period in
                                                Button { state.statusQuotaPeriod = period } label: {
                                                    if state.statusQuotaPeriod == period { Label(quotaPeriodTitle(period), systemImage: "checkmark") } else { Text(quotaPeriodTitle(period)) }
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 6) { Text(quotaPeriodTitle(state.statusQuotaPeriod)); Image(systemName: "chevron.down").font(.caption2) }
                                                .padding(.horizontal, 10).padding(.vertical, 7).background(wash, in: Capsule())
                                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("额度周期")
                                    }
                                    HStack {
                                        Text("显示样式"); Spacer()
                                        Picker("显示样式", selection: $state.statusQuotaStyle) {
                                            ForEach(MenuQuotaStyle.allCases) { style in Text(style.rawValue).tag(style) }
                                        }.pickerStyle(.segmented).labelsHidden().frame(width: 236)
                                    }
                                    description("自动选择首个有记录的额度。指定工具后，可选择该工具的实际额度窗口。")
                                }
                                Divider()
                                HStack {
                                    Text("菜单栏预览").font(.caption).foregroundStyle(muted)
                                    Spacer()
                                    MenuQuotaLabel(reading: state.statusQuotaReading, style: state.statusQuotaStyle)
                                        .font(.system(size: 13, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(wash, in: RoundedRectangle(cornerRadius: 6))
                                }
                                if state.statusQuotaLabel == nil { description(state.statusQuotaExplanation) }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("已接入工具（\(Tool.registry.count)）", systemImage: "square.grid.2x2").font(.headline)
                            Spacer()
                            Button("恢复工具默认") { state.restoreAutomatic() }.buttonStyle(.bordered).controlSize(.small)
                                .help("恢复自动显示和默认排序，不删除统计数据")
                        }
                        description("当前显示 \(state.visibleTools.count) 个。仅列出已接入统计的工具。")
                        description("自动：有记录才显示；显示：始终显示；隐藏：不显示且不计入汇总。")
                        Card(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(state.preferences.order) { tool in
                                    if tool != state.preferences.order.first { Divider().padding(.horizontal, 12) }
                                    HStack(spacing: 10) {
                                        ToolIcon(tool: tool, size: 20).frame(width: 22)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(tool.rawValue).fontWeight(.medium)
                                            Text(state.visibleTools.contains(tool) ? "当前显示" : "当前隐藏")
                                                .font(.caption).foregroundStyle(muted)
                                        }
                                        Spacer(minLength: 4)
                                        Menu {
                                            ForEach(ToolVisibility.allCases) { mode in
                                                Button { state.setVisibility(mode, for: tool) } label: {
                                                    if state.preferences.mode(tool) == mode { Label(mode.title, systemImage: "checkmark") }
                                                    else { Text(mode.title) }
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Text(state.preferences.mode(tool).title)
                                                Image(systemName: "chevron.down").font(.caption2)
                                            }.font(.system(size: 12)).padding(.horizontal, 9).padding(.vertical, 6)
                                                .background(wash, in: Capsule())
                                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                            .accessibilityLabel("\(tool.rawValue) 显示方式").accessibilityValue(state.preferences.mode(tool).title)
                                        Button { state.move(tool, by: -1) } label: { Image(systemName: "arrow.up").frame(width: 26, height: 26) }
                                            .buttonStyle(.borderless).disabled(state.preferences.order.first == tool).help("上移工具").accessibilityLabel("上移 \(tool.rawValue)")
                                        Button { state.move(tool, by: 1) } label: { Image(systemName: "arrow.down").frame(width: 26, height: 26) }
                                            .buttonStyle(.borderless).disabled(state.preferences.order.last == tool).help("下移工具").accessibilityLabel("下移 \(tool.rawValue)")
                                    }.padding(12)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label("数据状态", systemImage: "clock.arrow.circlepath").font(.headline)
                        Card(padding: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack { Text(state.snapshot.status).fontWeight(.medium); Spacer(); Button("刷新统计") { state.refresh() }.buttonStyle(.bordered).help("仅重读本地统计，不查询账号或费用。") }
                                description(state.snapshot.sourceLine)
                                Divider()
                                HStack {
                                    Text("统计目录")
                                    Spacer()
                                    Text(state.dataDirectory == LocalSnapshot.defaultDirectory ? "默认目录" : "自定义目录")
                                        .font(.caption).foregroundStyle(muted)
                                    Button("选择…") { chooseStatisticsDirectory() }.buttonStyle(.bordered)
                                }
                                if state.dataDirectory != LocalSnapshot.defaultDirectory {
                                    Button("恢复默认目录") { state.setDataDirectory(nil) }.buttonStyle(.borderless)
                                }
                                description("默认使用 ~/.luma。选择包含统计汇总文件的目录，仅进行本地读取。")
                            }
                        }
                    }
                }.padding(1)
            }
            Divider()
            HStack { Spacer(); Button("完成") { dismiss() }.buttonStyle(.borderedProminent).tint(ink).keyboardShortcut(.defaultAction) }
        }.padding(20).frame(width: 500, height: 600).background(.white).foregroundStyle(ink).preferredColorScheme(.light)
    }
    private func chooseStatisticsDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择统计目录"
        panel.message = "请选择包含本地统计汇总文件的文件夹。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.fileExists(atPath: state.dataDirectory.path) ? state.dataDirectory : FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK, let url = panel.url { state.setDataDirectory(url) }
    }
    private var selectedQuota: Quota? { Tool.registry.first { $0.id == state.statusQuotaToolID }.flatMap { state.snapshot.quota($0) } }
    private var quotaPeriodOptions: [String] {
        if state.statusQuotaToolID == "auto" { return ["auto", "5h", "week", "balance"] }
        return ["auto"] + (selectedQuota?.windows.map(\.id) ?? []) + (selectedQuota?.balance == nil ? [] : ["balance"])
    }
    private func quotaPeriodTitle(_ period: String) -> String {
        if let item = selectedQuota?.windows.first(where: { $0.id == period }) { return item.label }
        switch period { case "5h": return "5 小时"; case "week": return "每周"; case "balance": return "绝对余额"; default: return period == "auto" ? "自动选择" : "暂无该额度" }
    }
    private func description(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
    }
}
struct MenuPanel: View {
    @Bindable var state: PreviewState
    var open: (Page,Tool?) -> Void
    private var quotaTools: [Tool] {
        state.visibleTools.filter { state.snapshot.quota($0) != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PulseMark().frame(width: 20, height: 17)
                Text("Luma").font(.system(size: 17, weight: .bold))
                Spacer()
                if let updated = state.snapshot.modified {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        HStack(spacing: 5) {
                            Circle().fill(context.date.timeIntervalSince(updated) > 300 ? accentText : muted).frame(width: 6, height: 6).accessibilityHidden(true)
                            Text(updated, style: .relative).monospacedDigit()
                                .environment(\.locale, Locale(identifier: "zh_CN"))
                            Text("前更新")
                        }.font(.caption).foregroundStyle(context.date.timeIntervalSince(updated) > 300 ? accentText : muted)
                            .help("更新于 \(dateTime(updated)) · 本地数据，非实时")
                            .accessibilityLabel("更新于 \(dateTime(updated))")
                    }
                } else {
                    Text(state.snapshot.status).font(.caption).foregroundStyle(muted)
                }
                Button { state.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28) }
                    .buttonStyle(.borderless).help("重读本地记录").accessibilityLabel("重读本地记录")
                Button { state.showSettings = true; open(.overview, nil) } label: { Image(systemName: "gearshape").frame(width: 28, height: 28) }
                    .buttonStyle(.borderless).accessibilityLabel("设置")
            }
            if state.snapshot.modified != nil && state.snapshot.status != "已读取" {
                Label(state.snapshot.status, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(accentText).fixedSize(horizontal: false, vertical: true)
            }
            if !state.visibleTools.isEmpty {
                if !quotaTools.isEmpty {
                    HStack {
                        Text("剩余额度").font(.caption.weight(.medium)).foregroundStyle(muted)
                        Spacer()
                        if quotaTools.count < state.visibleTools.count {
                            Text("\(quotaTools.count)/\(state.visibleTools.count) 个工具").font(.caption2).foregroundStyle(muted)
                                .help("暂无额度记录：\(state.visibleTools.filter { !quotaTools.contains($0) }.map(\.rawValue).joined(separator: "、"))")
                        }
                    }
                    if quotaTools.count > 2 {
                        ScrollView { quotaGrid }.frame(height: 240)
                    } else {
                        quotaGrid
                    }
                } else {
                    Text("暂无可用额度记录").font(.caption).foregroundStyle(muted)
                }
                let today = state.snapshot.summary(.all, .today, visible: state.visibleTools)
                let usdCoverage = state.visibleTools.filter {
                    state.snapshot.summary($0, .today, visible: state.visibleTools).price.usd != nil
                }.count
                HStack {
                    Text("今日汇总").font(.caption.weight(.medium)).foregroundStyle(muted)
                    Spacer()
                    Text("\(state.visibleTools.count) 个工具").font(.caption2).foregroundStyle(muted)
                }
                HStack(alignment: .top, spacing: 8) {
                    compactMetric("Token", token(today.tokens))
                    compactMetric("估算 USD", today.price.text)
                        .help("按 API 价格估算，非实际订阅账单；仅统计美元金额。")
                }
                if today.knownTools < state.visibleTools.count || usdCoverage < state.visibleTools.count {
                    Text("已知统计：Token \(today.knownTools)/\(state.visibleTools.count)，美元费用 \(usdCoverage)/\(state.visibleTools.count) 工具")
                        .font(.caption2).foregroundStyle(muted)
                }
            } else {
                EmptyState(icon: "square.grid.2x2", message: "暂无可用统计。请先准备本机统计数据，或在设置中管理工具。")
            }
            HStack {
                Button { state.showSettings = true; open(.overview, nil); state.updates.check() } label: {
                    Label("检查更新", systemImage: "arrow.down.circle").font(.caption)
                }.buttonStyle(.borderless).disabled(state.updates.busy)
                Spacer()
                if state.updates.release != nil { Text("有新版本").font(.caption).foregroundStyle(accentText) }
            }
            Button { open(.overview, .all) } label: {
                HStack(spacing: 8) {
                    Text("打开工作台").font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }.foregroundStyle(ink).padding(12).frame(maxWidth: .infinity)
                    .background(wash, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).help("打开 Luma 工作台；费用非订阅账单")
        }.padding(10).frame(width: 320).background(.white).foregroundStyle(ink).preferredColorScheme(.light)
            .task { await state.refreshWhileVisible() }
    }

    private var quotaGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: quotaTools.count == 1 ? 1 : 2)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(quotaTools) { tool in
                if let quota = state.snapshot.quota(tool) {
                    Card(padding: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 5) {
                                ToolIcon(tool: tool, size: 16)
                                Text(tool.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            if let primary = quota.primary {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(percent(primary.window.remaining)).font(.system(size: 25, weight: .bold)).monospacedDigit().foregroundStyle(accentText)
                                    Text(primary.label).font(.caption2).foregroundStyle(muted)
                                }
                            }
                            if let balance = quota.balance { Text(balance).font(.system(size: 18, weight: .semibold)).foregroundStyle(accentText).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                            ForEach(quota.windows) { item in quotaRow(item.label, item.window) }
                        }
                    }
                }
            }
        }
    }

    private func compactMetric(_ label: String, _ value: String) -> some View {
        Card(padding: 9) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption.weight(.medium)).foregroundStyle(muted)
                Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
            }.frame(minHeight: 40, alignment: .topLeading)
        }
    }

    private func quotaRow(_ label: String, _ window: QuotaWindow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.caption.weight(.medium)).foregroundStyle(muted)
                Spacer()
                Text(percent(window.remaining)).font(.caption.weight(.semibold)).monospacedDigit()
            }
            Track(value: window.remaining, height: 5)
            Text(window.isStale ? "\(window.status) · \(window.resetText)" : window.resetText).font(.caption2).foregroundStyle(muted)
        }.padding(8).background(wash, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct MenuRoot: View {
    let state: PreviewState
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        MenuPanel(state: state) { page,tool in
            state.page = page; if let tool { state.tool = tool }
            openWindow(id: "workbench")
            NSApp.activate(ignoringOtherApps: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.white).preferredColorScheme(.light)
    }
}

@main struct LumaApp: App {
    @State private var state: PreviewState
    init() {
        if let index = CommandLine.arguments.firstIndex(of: "--render-app-icon"), CommandLine.arguments.indices.contains(index + 1) {
            let mark = PulseMark().frame(width: 580, height: 440)
                .frame(width: 820, height: 820)
                .background(.white, in: RoundedRectangle(cornerRadius: 180))
                .overlay { RoundedRectangle(cornerRadius: 180).strokeBorder(line, lineWidth: 3) }
                .frame(width: 1024, height: 1024)
            let renderer = ImageRenderer(content: mark)
            renderer.scale = 1
            guard let cg = renderer.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { exit(1) }
            do { try png.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]), options: .atomic) }
            catch { exit(1) }
            exit(0)
        }
        if CommandLine.arguments.contains("--check-menu-icons") {
            ToolIcon.checkMenuImages()
            exit(0)
        }
        if CommandLine.arguments.contains("--self-check") {
            Self.checkSnapshot()
            exit(0)
        }
        if CommandLine.arguments.contains("--render-projects") {
            Self.renderProjectFixtures()
            exit(0)
        }
        if CommandLine.arguments.contains("--check-projects") {
            let projects = ProjectStatistics.read(source: LocalSnapshot.preferredDirectory())
            let supported = ProjectStatistics.supported
            print("\(projects.status)；工具覆盖 \(projects.availableTools.count)/\(supported.count)；项目日记录 \(projects.recordCount)")
            for period in Period.allCases {
                let rows = projects.rows(.all, range: ReportRange(period), visible: supported)
                print("\(period.rawValue)：项目覆盖 \(rows.count)，工具覆盖 \(Set(rows.flatMap(\.tools)).count)/\(supported.count)")
            }
            print("累计项目覆盖 \(projects.rows(.all, range: nil, visible: supported).count)")
            exit(projects.availableTools.isEmpty ? 1 : 0)
        }
        if CommandLine.arguments.contains("--check-local") {
            let snapshot = LocalSnapshot.read(directory: LocalSnapshot.preferredDirectory())
            let active = snapshot.activeTools()
            let visible = ToolPreferences().visible(active: active)
            print("Local snapshot: \(snapshot.status); automatic tool coverage \(visible.count)/\(Tool.registry.count)")
            for period in Period.allCases {
                let summary = snapshot.summary(.all, period, visible: visible)
                print("\(period.key): token coverage \(summary.knownTools)/\(visible.count), model rows \(summary.models.count), cost coverage \(summary.pricedTools)/\(visible.count)")
            }
            for tool in Tool.registry {
                let models = Period.allCases.map { String(snapshot.summary(tool,$0,visible: [tool]).models.count) }.joined(separator: "/")
                let q = snapshot.quota(tool)
                print("\(tool.rawValue): active coverage \(active.contains(tool) ? 1 : 0)/1; models today/week/month \(models); quota window coverage \([q?.short,q?.week].compactMap { $0 }.count)")
                print("  ledger token-day coverage today/week/month: " + Period.allCases.map { String(snapshot.ledger.days(tool, range: ReportRange($0), visible: [tool]).filter { $0.tokens != nil }.count) }.joined(separator: "/"))
            }
            print("Ledger: \(snapshot.ledger.status); history: \(snapshot.history.status)")
            for series in HistorySeries.allCases {
                print("\(series.rawValue): history point coverage \(snapshot.history.samples(series).count); today/week/month " + Period.allCases.map { String(snapshot.history.samples(series, range: ReportRange($0)).count) }.joined(separator: "/"))
            }
            exit(snapshot.status == "已读取" ? 0 : 1)
        }
        let initial = PreviewState()
        initial.startStatusRefresh()
        initial.updates.check(automaticCheck: true)
        _state = State(initialValue: initial)
    }
    var body: some Scene {
        Window("Luma",id: "workbench") {
            Workbench(state: state)
                .frame(minWidth: 890,minHeight: 540)
                .toolbarBackground(.hidden, for: .windowToolbar)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100,height: 720)
        MenuBarExtra {
            MenuRoot(state: state)
        } label: {
            MenuQuotaLabel(reading: state.statusQuotaReading, style: state.statusQuotaStyle)
        }.menuBarExtraStyle(.window)
    }
    // CLI-only offscreen fixtures. No application window, collection or cache reads.
    static func renderProjectFixtures() {
        let range = ReportRange(.week)
        let today = range.key(range.now)
        let start = range.key(range.start)
        let normalPath = "/fixture/workspace/atlas"
        let longPath = "/fixture/" + String(repeating: "extended-workspace-component/", count: 5) + "internationalization-and-observability-platform-with-a-very-long-project-name"
        func encoded(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }
        var snapshot = LocalSnapshot.decode(Data(#"{"claude":{"q5":25},"codex":{"pw":40},"workbuddy":{"ranges":{"week":{"in":100,"out":100}}}}"#.utf8))
        func entry(_ path: String, _ tokens: Int, _ cost: Double, _ model: String) -> [String: Any] {
            ["proj": path, "days": [today: ["in": tokens, "cost": cost, "models": [model: ["in": tokens]]]]]
        }
        snapshot.projects = .decode(encoded([
            "claude": ["a": entry(normalPath, 2_400_000, 18.25, "fixture-sonnet"), "b": entry("/fixture/workspace/harbor", 980_000, 3.81, "fixture-haiku"), "c": ["proj": "/fixture/workspace/unknown", "days": [today: ["cost_cny": 2]]], "d": entry("/fixture/workspace/zero", 0, 0, "fixture-zero")],
            "codex": ["a": entry(normalPath, 1_800_000, 12.50, "fixture-codex")]
        ]))
        var ledgerDays: [String: Any] = [today: ["projects": ["atlas", "harbor", "ledger-only"]]]
        if start != today { ledgerDays[start] = ["projects": ["atlas"]] }
        snapshot.ledger = .decode(encoded(["tools": ["workbuddy": ledgerDays]]))
        var long = snapshot
        long.projects = .decode(encoded(["claude": ["a": entry(longPath, 9_000_000_000_000, 123456789012345.67, String(repeating: "fixture-long-model-", count: 7))]]))
        long.ledger = .decode(encoded(["tools": ["workbuddy": [today: ["projects": [String(repeating: "long-project-name-", count: 7)]]]]]))
        var empty = snapshot
        empty.projects = ProjectStatistics()
        empty.ledger = DailyLedger()
        let defaults = UserDefaults(suiteName: "local.luma.preview.fixture.\(UUID().uuidString)")!
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
        for (name, fixture, activity, cumulative, expanded, query) in [
            ("normal", snapshot, false, false, nil as String?, ""),
            ("complete", snapshot, false, false, nil, ""),
            ("detail", snapshot, false, false, normalPath, ""),
            ("empty", empty, false, false, nil, ""),
            ("long", long, false, true, longPath, ""),
            ("activity", snapshot, true, false, "workbuddy:atlas", ""),
            ("no-match", snapshot, false, false, nil, "not-a-fixture-match")
        ] {
            for (width, height) in [(890, 540), (1100, 720)] {
                let state = PreviewState(snapshot: fixture, defaults: defaults)
                state.page = .projects
                if name == "complete" { state.tool = .claude }
                precondition(state.period == .week)
                let content = Workbench(state: state, fixtureMode: true, activityView: activity, cumulative: cumulative, expanded: expanded, query: query)
                    .frame(width: CGFloat(width), height: CGFloat(height)).environment(\.colorScheme, .light)
                // ImageRenderer cannot draw native ScrollView, Menu and TextField.
                // Capture a detached hosting view instead, without showing a window.
                let host = NSHostingView(rootView: content)
                host.frame = NSRect(x: 0, y: 0, width: width, height: height)
                host.layoutSubtreeIfNeeded()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { preconditionFailure("Fixture rendering failed") }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                precondition(bitmap.size.width == CGFloat(width) && bitmap.size.height == CGFloat(height))
                let file = output.appendingPathComponent("projects-\(name)-\(width).png")
                try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
                print("PASS: offscreen \(name) \(width)x\(height)")
            }
        }
    }
    static func checkSnapshot() {
        // Test-only fixture; never passed to the application state or rendered.
        let fixture = #"{"claude":{"ranges":{"today":{"in":1000000,"out":1000000,"cr":2000000,"cw":1000000,"hit":50,"cost":2,"models":[{"name":"fixture","in":1000000,"out":1000000,"cr":2000000,"cw":1000000,"cost":2}],"perf":{"tps":42,"n":2,"models":{"fixture":{"tps":40,"ttft":1,"n":1}}}}}},"codex":{"p5":null,"pw":25,"pw_stale":true,"ranges":{"today":{"in":0,"cached":0,"out":0,"reason":0,"cost":0,"hit":0}}},"grok":{"ranges":{"today":{"tokens":0,"usage_available":false,"cost":0}}},"workbuddy":{"ranges":{"today":{"in":1000000,"out":1000000,"cr":0,"cw":0,"reason":1000000,"cost":0,"cost_cny":3}}}}"#
        let s = LocalSnapshot.decode(Data(fixture.utf8))
        let visible = ToolPreferences().visible(active: s.activeTools())
        precondition(visible == [.claude,.codex,.buddy])
        let c = s.summary(.claude,.today,visible: visible), b = s.summary(.buddy,.today,visible: visible), a = s.summary(.all,.today,visible: visible)
        precondition(c.tokens == 5 && c.models.first?.tokens == 5 && c.speed == 42 && c.models.first?.speed == 40 && c.cache == 0.5)
        precondition(c.models.first?.input == 1 && c.models.first?.output == 1)
        precondition(b.tokens == 3 && b.price.cny == 3 && b.price.usd == nil)
        precondition(s.summary(.codex,.today,visible: visible).tokens == 0 && s.summary(.codex,.today,visible: visible).cache == nil)
        precondition(s.summary(.grok,.today,visible: [.grok]).tokens == nil && s.summary(.grok,.today,visible: [.grok]).price.usd == nil)
        precondition(a.tokens == 8 && a.knownTools == 3 && a.price.usd == 2 && a.price.cny == 3 && a.speed == nil)
        precondition(a.price.text == "$2.00" && b.price.text == "—" && a.pricedTools == 2 && b.pricedTools == 0)
        precondition(a.price.sortableUSD == 2 && b.price.sortableUSD == nil)
        precondition(s.quota(.codex)?.short == nil && s.quota(.codex)?.week?.remaining == 0.75 && s.quota(.codex)?.week?.isStale == true)
        precondition(s.summary(.claude,.week,visible: visible).tokens == nil && Period.week.rawValue == "本周")
        precondition(LocalSnapshot.decode(Data("{}".utf8)).summary(.all,.today,visible: visible).tokens == nil)
        precondition(LocalSnapshot.decode(Data("invalid".utf8)).status == "记录格式不兼容")
        let quotaOnly = LocalSnapshot.decode(Data(#"{"claude":{"q5":25}}"#.utf8))
        precondition(quotaOnly.quota(.claude)?.short?.remaining == 0.75 && quotaOnly.activeTools() == [.claude])
        precondition(quotaOnly.summary(.claude,.today,visible: [.claude]).tokens == nil)
        let missingName = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"models":[{"out":1}]}}},"codex":{"ranges":{"today":{"in":1,"out":2,"cached":0}}}}"#.utf8))
        precondition(missingName.summary(.claude,.today,visible: [.claude]).models.isEmpty && missingName.summary(.codex,.today,visible: [.codex]).tokens != nil)
        let costOnly = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"cost":4.5}}}}"#.utf8))
        precondition(costOnly.summary(.claude,.today,visible: [.claude]).price.usd == 4.5 && costOnly.summary(.claude,.today,visible: [.claude]).tokens == nil && costOnly.activeTools() == [.claude])
        let unavailable = LocalSnapshot.decode(Data(#"{"grok":{"ranges":{"today":{"usage_available":false,"models":[{"name":"synthetic","tokens":0,"cost":0}]}}}}"#.utf8))
        precondition(unavailable.summary(.grok,.today,visible: [.grok]).models.count == 1 && unavailable.activeTools().isEmpty)
        precondition(unavailable.summary(.grok,.today,visible: [.grok]).models.first?.tokens == nil && unavailable.summary(.grok,.today,visible: [.grok]).models.first?.price.usd == nil)
        checkProviderAccounting()
        SourceChecks.run()
        let placeholder = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"in":1000,"out":500,"cr":0,"cw":0,"cost":2,"models":[{"name":"<synthetic>","in":200,"out":0,"cr":0,"cw":0},{"name":" <Synthetic> ","in":0,"out":100,"cr":0,"cw":0},{"name":"合成","in":0,"out":0,"cr":0,"cw":0,"cost":0},{"name":"real-model","in":800,"out":400,"cr":0,"cw":0}]}}}}"#.utf8))
        for tool in [Tool.claude, .all] {
            let summary = placeholder.summary(tool, .today, visible: [.claude])
            precondition(summary.models.map(\.name) == ["real-model"] && summary.tokens == 0.0015 && summary.price.usd == 2)
        }
        precondition(placeholder.activeTools() == [.claude])
        checkToolManagement(s)
        print("PASS: offline snapshot decoding, token conventions, provider/model performance, placeholder filtering, partial totals, currency separation, zero vs missing, quota staleness, calendar range, invalid data")
        checkHistoryAndLedger()
        checkProjectStatistics()
    }
    static func checkProviderAccounting() {
        // 与上游各工具区间及模型统计字段对应的离线用例。
        let fixture = #"{"claude":{"ranges":{"today":{"in":100,"out":200,"cr":300,"cw":400,"cost":1,"models":[{"name":"Claude fixture","in":100,"out":200,"cr":300,"cw":400,"cost":1}]}}},"codex":{"ranges":{"today":{"in":100,"cached":200,"out":300,"reason":250,"cost":2,"models":[{"name":"Codex fixture","in":100,"out":300,"cr":200,"cw":0,"reason":250,"cost":2}]}}},"grok":{"ranges":{"today":{"usage_available":true,"tokens":1200,"in":250,"out":120,"cr":700,"cw":50,"reason":80,"hit":70,"cost":0.24,"models":[{"name":"Grok fixture","in":250,"out":120,"cr":700,"cw":50,"reason":80,"cost":0.24}]}}},"workbuddy":{"ranges":{"today":{"in":100,"out":200,"cr":300,"cw":400,"reason":500,"cost":0,"cost_cny":2,"models":[{"name":"WorkBuddy fixture","in":100,"out":200,"cr":300,"cw":400,"reason":500,"cost":0,"cost_cny":2}]}}}}"#
        let snapshot = LocalSnapshot.decode(Data(fixture.utf8))
        let tools = Tool.registry
        let expected: [Double] = [1000, 600, 1200, 1500]
        for (tool, raw) in zip(tools, expected) {
            let summary = snapshot.summary(tool, .today, visible: tools)
            precondition(summary.tokens == raw / 1_000_000 && summary.models.first?.tokens == summary.tokens)
        }
        let total = snapshot.summary(.all, .today, visible: tools)
        precondition(abs((total.tokens ?? -1) - 0.0043) < 1e-12 && total.knownTools == 4 && total.pricedTools == 3)
        precondition(abs((total.price.usd ?? -1) - 3.24) < 1e-12 && total.price.cny == 2)
        let grok = snapshot.summary(.grok, .today, visible: tools)
        precondition(grok.cache == 0.7 && grok.models.first?.cache == 0.7)
        let failed = LocalSnapshot.decode(Data(#"{"_errors":{"claude":"fixture scan error","unknown":"ignored"},"claude":{"q5":30,"ranges":{"today":{"in":0,"out":0,"cr":0,"cw":0,"cost":0}}}}"#.utf8))
        let unavailable = failed.summary(.claude, .today, visible: [.claude])
        precondition(failed.status != "已读取" && failed.quota(.claude) != nil && unavailable.tokens == nil && unavailable.price.usd == nil && unavailable.knownTools == 0 && unavailable.pricedTools == 0)
        let credits = LocalSnapshot.decode(Data(#"{"workbuddy":{"ranges":{"today":{"in":0,"out":0,"cr":0,"cw":0,"reason":0,"credits":2,"cost":0,"models":[{"name":"credit model","in":0,"out":0,"cr":0,"cw":0,"reason":0,"credits":2,"cost":0}]}}}}"#.utf8))
        let creditSummary = credits.summary(.buddy, .today, visible: [.buddy])
        precondition(credits.activeTools() == [.buddy] && creditSummary.tokens == nil && creditSummary.price.usd == nil && creditSummary.models.first?.tokens == nil && creditSummary.models.first?.price.usd == nil)
        print("PASS: four-provider range and model accounting, Codex subset exclusion, Grok cache creation, USD/CNY separation, collector failure and credit-only activity")
    }
    static func checkProjectStatistics() {
        let fixture = #"""
        {"claude":{
          "entry-a":{"proj":"/fixture/a/demo","days":{
            "2026-11-30":{"in":10,"cost":1},
            "2026-12-01":{"in":20,"cost":2},
            "2026-12-07":{"in":100,"out":20,"cr":30,"cw":40,"reason":10,"cost":3,"models":{"model-a":{"in":200},"<synthetic>":{"in":1},"合成":{"in":0}}},
            "2026-12-10":{"in":80,"out":20,"cost":4,"models":{"model-b":{"in":100}}},
            "2026-12-11":{"in":999,"cost":999},"2026-02-30":{"in":999}}},
          "entry-b":{"proj":"/fixture/b/demo","days":{"2026-12-10":{"in":0,"cost":0}}},
          "entry-c":{"proj":"/fixture/missing","days":{"2026-12-10":{"cost_cny":8,"models":{"model-c":{"in":-1}}}}},
          "entry-d":{"proj":"?","days":{"2026-12-10":{"in":999}}},
          "entry-e":{"proj":"/fixture/invalid","days":{"2026-12-10":{"in":-2,"cost":-1}}}},
         "codex":{"entry-a":{"proj":"/fixture/a/demo","days":{"2026-12-10":{"in":40,"cr":10,"out":30,"reason":20,"cost":5,"models":{"model-x":{"in":100}}}}}},
         "grok":{"ignored":{"proj":"/fixture/a/demo","days":{"2026-12-10":{"in":999}}}},
         "workbuddy":{"ignored":{"proj":"/fixture/a/demo","records":[{"date":"2026-12-10","in":999}]}},
         "unknown":{"ignored":{"proj":"/fixture/a/demo","days":{"2026-12-10":{"in":999}}}}}
        """#
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let cache = ProjectStatistics.decode(Data(fixture.utf8), calendar: calendar)
        precondition(cache.availableTools == [.claude,.codex])
        let visible = Tool.registry
        func rows(_ period: Period?, _ tool: Tool = .all, _ tools: [Tool] = Tool.registry) -> [ProjectSummary] {
            cache.rows(tool, range: period.map { ReportRange($0, now: now, calendar: calendar) }, visible: tools, now: now)
        }
        func demo(_ period: Period?, _ tool: Tool = .all, _ tools: [Tool] = Tool.registry) -> ProjectSummary {
            rows(period, tool, tools).first { $0.path == "/fixture/a/demo" }!
        }
        precondition(demo(.today).tokens == 200 && demo(.week).tokens == 400 && demo(.month).tokens == 420 && demo(nil).tokens == 430)
        precondition(demo(.week).sessions == 2 && demo(.week).cost == 12 && demo(.week).dates.count == 2)
        precondition(demo(.week, .claude).sessions == 1 && demo(.week, .claude).tokens == 300 && demo(.week, .claude).cost == 7)
        precondition(demo(.week, .all, [.codex]).tokens == 100 && demo(.week, .all, [.codex]).sessions == 1)
        precondition(rows(.week, .claude, [.codex]).isEmpty && rows(nil, .grok).isEmpty && rows(nil, .buddy).isEmpty)
        let week = rows(.week)
        precondition(week.count == 4 && week.filter { $0.displayName == "demo" }.count == 2)
        precondition(demo(.week).models == ["model-a", "model-b", "model-x"])
        let missing = week.first { $0.path == "/fixture/missing" }!
        precondition(missing.tokens == nil && missing.cost == nil && missing.sessions == 1 && missing.priceText == "—")
        let zero = week.first { $0.path == "/fixture/b/demo" }!
        precondition(zero.tokens == 0 && zero.cost == 0 && zero.priceText == "$0.00")
        for sort in [ProjectSort.tokens, .cost, .sessions] {
            let desc = ProjectStatistics.filtered(week, query: "", sort: sort, descending: true)
            precondition(desc.first?.path == "/fixture/a/demo")
        }
        precondition(ProjectStatistics.filtered(week, query: "", sort: .cost, descending: false).first?.path == zero.path)
        precondition(ProjectStatistics.filtered(week, query: "DEMO", sort: .date, descending: true).count == 2)
        precondition(ProjectStatistics.filtered(week, query: "model-x", sort: .tokens, descending: true).count == 1)
        let ledger = DailyLedger.decode(Data(#"{"tools":{"workbuddy":{"2026-11-30":{"projects":["legacy"]},"2026-12-10":{"projects":["demo"]}}}}"#.utf8))
        precondition(ledger.projectActivity(.all, range: ReportRange(.week, now: now, calendar: calendar), visible: visible).count == 1)
        precondition(ledger.projectActivity(.all, range: nil, visible: visible, now: now).count == 2)
        precondition(ProjectStatistics().rows(.all, range: nil, visible: visible).isEmpty)
        for invalid in ["[]", "invalid", "null"] {
            precondition(ProjectStatistics.decode(Data(invalid.utf8)).status == "项目统计缓存格式不兼容")
        }
        precondition(ProjectStatistics.decode(Data("{}".utf8)).availableTools.isEmpty)
        print("PASS: project cache allowlist, counters, session dedup, calendar scope, visibility, path identity, models, missing vs zero, USD, sorting, ledger fallback, invalid cache")
        checkProjectShards(calendar: calendar, now: now)
    }
    static func checkProjectShards(calendar: Calendar, now: Date) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("luma-shard-test-\(UUID().uuidString)")
        let directory = root.appendingPathComponent("cache")
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }
            func write(_ name: String, _ json: String) throws {
                try Data(json.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
            }
            func manifest(_ sources: [String: Any]) throws {
                try JSONSerialization.data(withJSONObject: ["format": 1, "meta": [:], "shards": sources]).write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
            }
            func read() -> ProjectStatistics { .read(directory: directory, calendar: calendar) }
            func rows(_ cache: ProjectStatistics, _ period: Period? = nil) -> [ProjectSummary] {
                cache.rows(.all, range: period.map { ReportRange($0, now: now, calendar: calendar) }, visible: Tool.registry, now: now)
            }
            let entry = #"{"proj":"/fixture/project","days":{"2026-12-07":{"in":10,"cost":1},"2026-12-10":{"in":20,"cost":2,"models":{"fixture":{"in":20}}},"2026-12-11":{"in":999}}}"#
            let other = #"{"proj":"/fixture/project","days":{"2026-12-10":{"out":5,"cost":1}}}"#
            try write("claude.a.json", "{\"items\":[[0,\"a\",\(entry)]]}")
            try write("claude.b.json", "{\"items\":[[0,\"a\",\(entry)],[1,\"b\",\(other)]]}")
            try write("codex.a.json", "{\"a\":\(other)}")
            try write("claude.stale.json", "{\"items\":[[2,\"stale\",\(other)]]}")
            try manifest(["claude": ["claude.a.json", "claude.b.json", "claude.a.json"], "codex": "codex.a.json", "grok": "../ignored.json"])
            let full = read()
            precondition(full.availableTools == [.claude, .codex] && full.recordCount == 5)
            precondition(rows(full).count == 1 && rows(full).first?.sessions == 3 && rows(full).first?.tokens == 40)
            precondition(rows(full, .today).first?.tokens == 30 && rows(full, .week).first?.tokens == 40)
            precondition(rows(full).first?.models.count == 1 && rows(full).first?.dates.count == 2)
            // Later position replaces the same opaque key, matching the producer.
            try write("claude.b.json", "{\"items\":[[2,\"a\",\(other)]]}")
            precondition(rows(read()).first?.tokens == 10 && rows(read()).first?.sessions == 2)
            // A corrupt or missing bucket invalidates Claude; the direct Codex shard survives.
            for broken in ["claude.b.json", "claude.missing.json"] {
                try write("claude.b.json", "{\"items\":[[0,\"a\"]]}")
                try manifest(["claude": ["claude.a.json", broken], "codex": "codex.a.json"])
                let partial = read()
                precondition(partial.status.contains("部分可用") && partial.availableTools == [.codex] && rows(partial).first?.tokens == 5)
            }
            let outside = root.appendingPathComponent("claude.outside.json")
            try Data("{\"a\":\(entry)}".utf8).write(to: outside)
            try fm.createSymbolicLink(at: directory.appendingPathComponent("claude.link.json"), withDestinationURL: outside)
            try fm.createDirectory(at: directory.appendingPathComponent("claude.dir.json"), withIntermediateDirectories: false)
            for bad in [outside.path, "../claude.outside.json", "claude.\\../outside.json", "claude.link.json", "claude.dir.json", "codex.a.json", "manifest.json"] {
                try manifest(["claude": bad, "codex": "codex.a.json"])
                let partial = read()
                precondition(partial.availableTools == [.codex] && partial.status.contains("部分可用"))
            }
            try write("manifest.json", "invalid")
            precondition(read().availableTools.isEmpty && read().status.contains("不可用"))
            try fm.removeItem(at: directory.appendingPathComponent("manifest.json"))
            precondition(read().recordCount == 0)
        } catch { preconditionFailure("Synthetic shard fixture failed") }
        print("PASS: manifest shards, direct and multiple buckets, duplicate keys and files, range, stale exclusion, damaged or missing shards, unsafe paths and symlinks")
    }
    static func checkToolManagement(_ snapshot: LocalSnapshot) {
        let zero = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"in":0,"out":0,"cr":0,"cw":0,"cost":0,"models":[{"name":"zero","in":0,"out":0,"cr":0,"cw":0,"cost":0}]}}},"unregistered-tool":{"ranges":{"today":{"tokens":99999999,"cost":999}}},"unregistered-alias":{"ranges":{"today":{"tokens":99999999}}}}"#.utf8))
        precondition(zero.activeTools().isEmpty && zero.summary(.all,.today,visible: [.claude]).tokens == 0)
        precondition(zero.summary(.all,.today,visible: []).tokens == nil && zero.summary(.all,.today,visible: []).price.usd == nil)
        let modelOnly = LocalSnapshot.decode(Data(#"{"workbuddy":{"ranges":{"month":{"models":[{"name":"model","out":1}]}}},"grok":{"ranges":{"today":{"usage_available":false,"tokens":10}}}}"#.utf8))
        precondition(modelOnly.activeTools() == [.buddy,.grok])
        precondition(modelOnly.summary(.grok,.today,visible: [.grok]).tokens == nil)
        precondition(modelOnly.summary(.all,.today,visible: [.grok,.buddy]).tokens == nil)
        let performanceOnly = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"perf":{"tps":42,"n":2}}}}}"#.utf8))
        precondition(performanceOnly.activeTools() == [.claude])
        let partial = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"in":1},"unknown":{"cost":99}}},"codex":{"ranges":{"unknown":{"in":99}}}}"#.utf8))
        precondition(partial.activeTools() == [.claude] && partial.summary(.all,.today,visible: [.claude]).tokens == nil)
        let defaultsName = "luma.selfcheck.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let initial = ToolPreferences(ids: ["workbuddy","unknown","all","workbuddy","codex"], visibility: ["unknown":"shown","grok":"shown","claude":"hidden","codex":"invalid"])
        initial.save(to: defaults)
        let state = PreviewState(snapshot: snapshot, defaults: defaults)
        precondition(state.updates.automatic)
        state.updates.automatic = false
        let restoredUpdates = PreviewState(snapshot: snapshot, defaults: defaults).updates
        precondition(!restoredUpdates.automatic)
        restoredUpdates.check(automaticCheck: true)
        precondition(!restoredUpdates.busy && restoredUpdates.status == "尚未检查更新")
        precondition(Array(state.preferences.order.prefix(4)) == [.buddy,.codex,.claude,.grok] && state.preferences.order.count == Tool.registry.count && state.visibleTools == [.buddy,.codex,.grok])
        precondition(state.statusQuotaLabel?.hasPrefix("Codex 每周 ") == true)
        precondition(state.statusQuotaStyle == .compact)
        guard let reading = state.statusQuotaReading else { preconditionFailure("菜单栏额度缺失") }
        precondition(reading.tool == .codex && reading.text(for: .minimal) == "75% !" && reading.text(for: .compact) == "75% !")
        precondition(reading.text(for: .standard) == "周 75% !" && reading.text(for: .full) == "Codex 每周 75% !")
        precondition(MenuQuotaStyle.compact.showsToolIcon && MenuQuotaStyle.standard.showsToolIcon && !MenuQuotaStyle.minimal.showsToolIcon && !MenuQuotaStyle.full.showsToolIcon)
        let low = MenuQuotaReading(tool: .codex, period: "5 小时", value: "5%", warning: "剩余较少")
        precondition(low.text(for: .standard) == "5h 5% !" && low.text(for: .full) == "Codex 5 小时 5% !")
        let balance = MenuQuotaReading(tool: .buddy, period: nil, value: "剩余 2,100 积分", warning: nil)
        precondition(balance.text(for: .compact) == "2,100 积分" && balance.text(for: .standard) == "余额 2,100 积分")
        state.statusQuotaStyle = .standard
        precondition(PreviewState(snapshot: snapshot, defaults: defaults).statusQuotaStyle == .standard)
        state.showStatusQuota = false
        precondition(state.statusQuotaLabel == nil)
        let restoredMenu = PreviewState(snapshot: snapshot, defaults: defaults)
        precondition(!restoredMenu.showStatusQuota && restoredMenu.statusQuotaLabel == nil)
        state.showStatusQuota = true
        precondition(state.statusQuotaLabel?.hasPrefix("Codex 每周 ") == true)
        state.statusQuotaToolID = "codex"
        state.statusQuotaPeriod = "5h"
        precondition(state.statusQuotaLabel == nil)
        state.statusQuotaPeriod = "week"
        precondition(state.statusQuotaLabel?.hasPrefix("Codex 每周 ") == true)
        let restoredQuota = PreviewState(snapshot: snapshot, defaults: defaults)
        precondition(restoredQuota.statusQuotaToolID == "codex" && restoredQuota.statusQuotaPeriod == "week")
        state.statusQuotaToolID = "claude"
        precondition(state.statusQuotaLabel == nil)
        state.statusQuotaToolID = "auto"
        state.statusQuotaPeriod = "auto"
        precondition(state.snapshot.summary(.all,.today,visible: state.visibleTools).tokens == 3)
        precondition(state.snapshot.summary(.claude,.today,visible: state.visibleTools).tokens == nil)
        state.tool = .buddy
        state.setVisibility(.hidden, for: .buddy)
        precondition(state.tool == .all && state.visibleTools == [.codex,.grok])
        state.move(.grok, by: -1)
        state.move(.grok, by: -1)
        precondition(state.visibleTools == [.grok,.codex])
        let restored = PreviewState(snapshot: snapshot, defaults: defaults)
        precondition(restored.visibleTools == state.visibleTools && restored.preferences.mode(.buddy) == .hidden)
        restored.restoreAutomatic()
        precondition(restored.visibleTools == [.claude,.codex,.buddy] && restored.preferences.order == Tool.registry)
        restored.tool = .codex
        restored.replaceSnapshot(zero)
        precondition(restored.tool == .all && restored.visibleTools.isEmpty)
        restored.setVisibility(.shown, for: .claude)
        precondition(restored.visibleTools == [.claude] && restored.snapshot.summary(.all,.today,visible: restored.visibleTools).tokens == 0)
        restored.setVisibility(.automatic, for: .claude)
        precondition(restored.visibleTools.isEmpty)
        print("PASS: registered source allowlist, automatic discovery, zero-only hiding, manual zero display, persistent order/visibility, selection fallback, scoped totals")
    }
    static func checkHistoryAndLedger() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let today = ReportRange(.today, now: now, calendar: cal)
        let week = ReportRange(.week, now: now, calendar: cal)
        let month = ReportRange(.month, now: now, calendar: cal)
        precondition(today.days.count == 1 && week.days.count == 4 && month.days.count == 10)
        precondition(week.key(week.start) == "2026-12-07" && month.key(month.start) == "2026-12-01")
        let t = today.start.timeIntervalSince1970
        let history = QuotaHistory.decode(Data("""
        {"points":[{"timestamp":\(t-86400),"codexWeekRemaining":25},{"timestamp":\(t),"codexWeekRemaining":0},{"timestamp":\(t+60),"codexWeekRemaining":null},{"timestamp":\(t+120),"codexWeekRemaining":100},{"timestamp":\(t+180),"codexWeekRemaining":101},{"timestamp":\(t+86400),"codexWeekRemaining":50}]}
        """.utf8))
        precondition(history.samples(.codexWeek, range: today).map(\.remaining) == [0,1])
        precondition(history.samples(.codexWeek, range: week).count == 3 && history.samples(.claudeWeek).isEmpty)
        precondition(history.samples(.codexWeek).count == 4 && QuotaHistory.decode(Data("{}".utf8)).status != "已读取")
        let ledger = DailyLedger.decode(Data(#"{"tools":{"claude":{"2026-12-07":{"in":1000000,"out":1000000,"cr":1000000,"cw":1000000,"cost":2,"calls":999},"2026-12-09":{"in":0,"out":0,"cr":0,"cw":0,"cost":0}},"codex":{"2026-12-07":{"in":3000000,"cached":2000000,"out":2000000,"reason":1000000,"cost":3}},"workbuddy":{"2026-12-07":{"in":1000000,"out":1000000,"cr":0,"cw":0,"reason":1000000,"cost":0,"cost_cny":4},"2026-12-11":{"in":1000000}},"grok":{"2026-12-07":{"cost":0,"calls":10},"2026-12-10":{"in":-1}}}}"#.utf8))
        let projectLedger = DailyLedger.decode(Data(#"{"tools":{"claude":{"2026-12-07":{"projects":["demo","demo"]},"2026-12-10":{"projects":["demo","second"]},"2026-12-11":{"projects":["future"]}},"workbuddy":{"2026-12-10":{"projects":["demo"]}},"codex":{"2026-12-10":{"projects":{},"in":1,"out":2}}}}"#.utf8))
        let projectRows = projectLedger.projectActivity(.all, range: week, visible: [.claude,.buddy,.codex])
        precondition(projectRows.count == 3 && projectRows.first { $0.tool == .claude && $0.name == "demo" }?.dates.count == 2)
        precondition(projectLedger.projectActivity(.all, range: today, visible: [.buddy]).count == 1)
        precondition(projectLedger.projectActivity(.codex, range: today, visible: [.codex]).isEmpty && projectLedger.days(.codex, range: today, visible: [.codex])[0].tokens != nil)
        let visible: [Tool] = [.claude,.codex,.buddy]
        let c = ledger.days(.claude,range: week,visible: visible), x = ledger.days(.codex,range: week,visible: visible), a = ledger.days(.all,range: week,visible: visible)
        precondition(c.map(\.tokens) == [4,nil,0,nil] && c.map(\.activity) == ["活跃","缺失","无活动","缺失"])
        precondition(x[0].tokens == 5 && a[0].tokens == 12 && a[0].knownTools == 3 && a[0].pricedTools == 2 && a[0].expectedTools == 3 && a[0].price.usd == 5 && a[0].price.cny == 4)
        let grokLedger = DailyLedger.decode(Data(#"{"tools":{"grok":{"2026-12-10":{"in":250,"out":120,"cr":700,"cw":50,"reason":80,"cost":0.24}},"claude":{"2026-12-10":{"cost":1}}}}"#.utf8))
        let partialDay = grokLedger.days(.all, range: today, visible: [.grok,.claude,.codex])[0]
        precondition(partialDay.tokens == 0.0012 && partialDay.knownTools == 1 && partialDay.pricedTools == 2 && partialDay.expectedTools == 3)
        precondition(partialDay.isActive && partialDay.activity == "活跃（部分缺失）")
        precondition(abs((partialDay.price.usd ?? -1) - 1.24) < 1e-12)
        let creditLedger = DailyLedger.decode(Data(#"{"tools":{"workbuddy":{"2026-12-10":{"in":0,"out":0,"cr":0,"cw":0,"reason":0,"credits":2,"cost":0}}}}"#.utf8))
        let creditDay = creditLedger.days(.buddy, range: today, visible: [.buddy])[0]
        precondition(creditLedger.hasActivity(.buddy, now: now) && creditDay.isActive && creditDay.tokens == nil && creditDay.price.usd == nil && creditDay.activity == "活跃（Token 未知）")
        precondition(a[2].activity == "部分缺失" && a[3].tokens == nil)
        let filtered = ledger.days(.all,range: week,visible: [.claude])
        precondition(filtered[0].tokens == 4 && filtered[0].expectedTools == 1 && filtered[0].price.cny == nil && filtered[2].activity == "无活动")
        precondition(ledger.days(.all,range: week,visible: []).allSatisfy { $0.tokens == nil && $0.expectedTools == 0 && $0.activity == "缺失" })
        precondition(ledger.days(.buddy,range: today,visible: visible)[0].tokens == nil && ledger.days(.buddy,range: week,visible: visible)[0].price.usd == nil)
        precondition(ledger.days(.grok,range: week,visible: [.grok]).allSatisfy { $0.tokens == nil && $0.price.usd == nil })
        precondition(DailyLedger.decode(Data("{}".utf8)).status != "已读取")
        let incomplete = DailyLedger.decode(Data(#"{"tools":{"claude":{"2026-12-10":{"in":0,"out":null,"cost":0}}}}"#.utf8))
        precondition(incomplete.days(.claude,range: today,visible: visible)[0].activity == "缺失")
        precondition(incomplete.days(.claude,range: today,visible: visible)[0].price.usd == nil)
        let oldSnapshot = LocalSnapshot.decode(Data(#"{"claude":{"ranges":{"today":{"in":1,"out":2,"cr":0,"cw":0,"cost":1}}}}"#.utf8), modified: Date(timeIntervalSince1970: 1000))
        precondition(oldSnapshot.summary(.claude,.today,visible: visible).tokens == nil && oldSnapshot.activeTools() == [.claude])
        var historical = LocalSnapshot()
        historical.history = QuotaHistory.decode(Data("{\"points\":[{\"timestamp\":\(t),\"codexWeekRemaining\":0}]}".utf8))
        precondition(historical.activeTools(now: now) == [.codex]) // valid exhausted quota, not an empty usage placeholder
        historical.history = QuotaHistory()
        historical.ledger = DailyLedger.decode(Data(#"{"tools":{"claude":{"2026-12-09":{"in":0,"out":0,"cr":0,"cw":0,"cost":0}},"codex":{"2026-12-09":{"in":1}},"grok":{"2026-99-99":{"in":1}},"workbuddy":{"2099-01-01":{"in":1}}}}"#.utf8))
        precondition(historical.activeTools(now: now) == [.codex])
        historical.ledger = ledger
        historical.history = history
        precondition(historical.activeTools(now: now) == Set(visible + [.grok]))
        precondition(history.series(.all, visible: [.codex,.claude]) == [.codexWeek,.claudeShort,.claudeWeek,.claudeFable])
        precondition(history.series(.all, visible: [.buddy]).isEmpty && history.series(.codex, visible: [.claude]).isEmpty)
        print("PASS: synthetic history percentages, null/invalid points, future exclusion, Monday/month ranges, ledger token whitelist, currency separation, explicit zero vs missing, partial coverage")
    }
}
