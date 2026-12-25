import SwiftUI

/// ビルドタブ。選択中リポジトリの過去のビルド履歴と、失敗時のログ取得。
struct BuildView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selectedTab: Int

    @State private var runs: [RunInfo] = []
    @State private var isLoading = false
    @State private var errorText = ""
    @State private var loadedRepo = ""
    @State private var path: [RunInfo] = []
    @State private var latestIPAURL: URL? = nil
    @State private var latestIPARepo = ""
    @State private var isFetchingLatest = false
    @State private var latestErrorText = ""
    @State private var runFilter: Int = 0  // 0=すべて 1=失敗 2=実行中
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: Theme.spaceS) {
                RepoHeaderView(showsBranch: false)
                    .padding(.horizontal, Theme.spaceM)
                    .padding(.top, Theme.spaceS)
                latestArtifactSection
                    .padding(.horizontal, Theme.spaceM)
                content
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(Theme.pageBackground)
            .navigationTitle("ビルド")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: RunInfo.self) { run in
                RunDetailView(run: run)
                    .environmentObject(store)
            }
            .task(id: store.selectedRepo) {
                await reload()
                await openPendingIfNeeded()
            }
            .task(id: autoRefreshKey) {
                await autoRefreshLoop()
            }
            .onAppear {
                // 別経由（Museのpush等）のビルドも、タブを開くたびに拾う
                Task { await reload() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await reload() }
                }
            }
        }
    }

    /// 実行中ランがある間だけ自動更新するためのキー。
    private var autoRefreshKey: String {
        let running = runs.contains(where: { $0.isRunning })
        return "\(store.selectedRepo)|\(running)|\(store.pendingBuildSHA ?? "")"
    }

    /// 最新の成功ビルド。履歴をタップしなくても成果物を取れるように常時出す。
    private var latestSuccessRun: RunInfo? {
        runs.first(where: { $0.status == "completed" && $0.conclusion == "success" })
    }

    private var latestArtifactReason: String? {
        if store.token.isEmpty { return "設定タブでPATを入れると取得できます。" }
        if store.parsedRepo == nil { return "先にリポジトリを選んでください。" }
        if isLoading, runs.isEmpty { return "ビルド履歴を取得中です。" }
        if runs.isEmpty {
            return "成功したビルドがまだありません。ビルドが成功すると、ここから成果物を取得できます。"
        }
        if latestSuccessRun == nil {
            return "成功したビルドがまだありません。ビルドが成功すると、ここから成果物を取得できます。"
        }
        return nil
    }

    private var latestArtifactSection: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.spaceS) {
                if let latestIPAURL, latestIPARepo == store.selectedRepo {
                    ShareLink(item: latestIPAURL) {
                        Label("最新のIPAを共有（LiveContainerへ送る）",
                              systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .primaryButton()
                    Button("最新の成果物を取り直す") {
                        Task { await fetchLatestArtifact() }
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(isFetchingLatest)
                } else {
                    Button {
                        Task { await fetchLatestArtifact() }
                    } label: {
                        HStack(spacing: Theme.spaceS) {
                            if isFetchingLatest { ProgressView() }
                            Label(isFetchingLatest ? "成果物を取得中…" : "最新の成果物を取得",
                                  systemImage: "arrow.down.circle")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .primaryButton()
                    .disabled(isFetchingLatest || store.token.isEmpty || store.parsedRepo == nil)
                }
                if let run = latestSuccessRun {
                    Text(latestRunCaption(run))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if let reason = latestArtifactReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !latestErrorText.isEmpty {
                    Text(latestErrorText)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                }
            }
        }
    }

    private func latestRunCaption(_ run: RunInfo) -> String {
        var parts = ["最新の成功ビルド"]
        if !run.headSHA.isEmpty { parts.append(String(run.headSHA.prefix(7))) }
        if let created = run.createdAt {
            parts.append(Format.dateTime.string(from: created))
        }
        return parts.joined(separator: "  ")
    }

    private func fetchLatestArtifact() async {
        guard let target = store.parsedRepo else { return }
        isFetchingLatest = true
        latestErrorText = ""
        defer { isFetchingLatest = false }
        // 別経由でビルドされた分も拾えるよう、取得前に履歴を必ず取り直す
        await reload()
        guard let run = latestSuccessRun else {
            latestErrorText = "成功したビルドがまだありません。ビルド完了後に、もう一度試してください。"
            return
        }
        do {
            let client = GitHubClient(token: store.token)
            let artifacts = try await client.listArtifacts(owner: target.owner,
                                                           repo: target.repo,
                                                           runId: run.id)
            guard let artifact = artifacts.first else {
                latestErrorText = "最新の成功ビルドに成果物がありません。workflowでartifactを添付しているか確かめてください。"
                return
            }
            let data = try await client.downloadArtifact(owner: target.owner,
                                                         repo: target.repo,
                                                         artifactId: artifact.id)
            latestIPAURL = try ZipFiles.extractFirstIPA(data: data)
            latestIPARepo = store.selectedRepo
        } catch {
            latestErrorText = "成果物の取得に失敗しました。通信とPATの権限（Actionsの読み取り）を確かめて、もう一度試してください。(\(error.localizedDescription))"
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.token.isEmpty {
            emptyState(title: "PATが未設定です",
                       message: "設定タブでPATを入れると、ビルド履歴とログを取得できます。",
                       buttonTitle: "設定を開く") { selectedTab = 4 }
        } else if store.parsedRepo == nil {
            emptyState(title: "リポジトリが未選択です",
                       message: "上のカードからリポジトリを選ぶと、そのビルド履歴が並びます。",
                       buttonTitle: nil, action: nil)
        } else if isLoading, runs.isEmpty {
            VStack(spacing: Theme.spaceM) {
                ProgressView()
                Text("ビルド履歴を取得中…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !errorText.isEmpty, runs.isEmpty {
            emptyState(title: "ビルド履歴を取得できませんでした",
                       message: errorText,
                       buttonTitle: "もう一度取得") {
                Task { await reload() }
            }
        } else if runs.isEmpty {
            emptyState(title: "ビルドはまだありません",
                       message: "アップロードタブからZIPを置くか、GitHubへpushすると、ここに履歴が並びます。",
                       buttonTitle: "アップロードを開く") { selectedTab = 0 }
        } else {
            runList
        }
    }

    private var filteredRuns: [RunInfo] {
        switch runFilter {
        case 1: return runs.filter { $0.isFailure }
        case 2: return runs.filter { $0.isRunning }
        default: return runs
        }
    }

    private var runList: some View {
        List {
            if !errorText.isEmpty {
                Section {
                    HStack(alignment: .top, spacing: Theme.spaceS) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.danger)
                            .accessibilityHidden(true)
                        Text(errorText)
                            .font(.subheadline)
                    }
                }
            }
            Section {
                Picker("状態", selection: $runFilter) {
                    Text("すべて").tag(0)
                    Text("失敗").tag(1)
                    Text("実行中").tag(2)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                if filteredRuns.isEmpty {
                    Text(runFilter == 1 ? "失敗したビルドはありません。" : "実行中のビルドはありません。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(filteredRuns) { run in
                    NavigationLink(value: run) {
                        RunRow(run: run)
                    }
                    .frame(minHeight: 44)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12,
                                              bottom: 6, trailing: 12))
                }
            } header: {
                Text("直近\(filteredRuns.count)件")
                    .monospacedDigit()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await reload() }
    }

    private func emptyState(title: String, message: String,
                            buttonTitle: String?, action: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceM) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let buttonTitle, let action {
                Button(buttonTitle) { action() }
                    .frame(minHeight: 44)
            }
            Spacer()
        }
        .padding(Theme.spaceM)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 取得

    private func reload() async {
        guard !store.token.isEmpty, let target = store.parsedRepo else {
            runs = []
            return
        }
        let repoName = store.selectedRepo
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await GitHubClient(token: store.token)
                .listRuns(owner: target.owner, repo: target.repo, perPage: 30)
            guard store.selectedRepo == repoName else { return }
            // Pagesのデプロイはビルドではないので除く
            runs = fetched.filter { $0.name != "pages build and deployment" }
            loadedRepo = repoName
            errorText = ""
        } catch {
            guard store.selectedRepo == repoName else { return }
            errorText = "通信とPATの権限（Actionsの読み取り）を確かめて、もう一度取得してください。(\(error.localizedDescription))"
        }
    }

    /// アップロード直後のコミットに対応するランがあれば、その詳細を開く。
    private func openPendingIfNeeded() async {
        guard let sha = store.pendingBuildSHA else { return }
        if let run = runs.first(where: { $0.headSHA == sha }) {
            store.pendingBuildSHA = nil
            if path.last?.id != run.id {
                path = [run]
            }
        }
    }

    private func autoRefreshLoop() async {
        // アップロード直後でランがまだ現れていない間も含め、必要な間だけ回す
        while !Task.isCancelled {
            let needsRefresh = runs.contains(where: { $0.isRunning })
                || store.pendingBuildSHA != nil
            guard needsRefresh, !store.token.isEmpty, store.parsedRepo != nil else { return }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled { return }
            await reload()
            await openPendingIfNeeded()
            // 詳細を開いている間は、状態が変わったときだけ表示中のランを差し替える
            if let current = path.last,
               let fresh = runs.first(where: { $0.id == current.id }),
               fresh.status != current.status || fresh.conclusion != current.conclusion {
                path = [fresh]
            }
        }
    }
}

/// ビルド履歴の1行。
private struct RunRow: View {
    let run: RunInfo

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceS) {
            statusIcon
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.name.isEmpty ? "ビルド" : run.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if !run.displayTitle.isEmpty {
                    Text(run.displayTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Text(detailLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer()
            Text(statusLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(run.isFailure ? Theme.danger : Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if run.isRunning {
            ProgressView()
        } else if run.conclusion == "success" {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else if run.isFailure {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "minus.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var statusLabel: String {
        if run.isRunning {
            return run.status == "queued" ? "待機中" : "実行中"
        }
        switch run.conclusion {
        case "success": return "成功"
        case "failure": return "失敗"
        case "cancelled": return "中止"
        case "skipped": return "省略"
        default: return run.conclusion ?? "終了"
        }
    }

    private var detailLine: String {
        var parts: [String] = []
        if !run.headBranch.isEmpty { parts.append(run.headBranch) }
        if !run.headSHA.isEmpty { parts.append(String(run.headSHA.prefix(7))) }
        if let created = run.createdAt {
            parts.append(Format.dateTime.string(from: created))
        }
        if let seconds = run.durationSeconds {
            parts.append(Format.duration(seconds))
        }
        return parts.joined(separator: "  ")
    }
}

/// ラン詳細。ジョブとステップ、成果物、ログアーカイブ、エラー行。
struct RunDetailView: View {
    @EnvironmentObject private var store: AppStore
    let run: RunInfo

    @State private var jobs: [JobInfo] = []
    @State private var artifacts: [ArtifactInfo] = []
    @State private var isLoading = false
    @State private var errorText = ""
    @State private var busyLabel = ""
    @State private var logArchiveURL: URL? = nil
    @State private var ipaURL: URL? = nil
    @State private var errorLinesByJob: [Int: [String]] = [:]
    @State private var jobLogURLByJob: [Int: URL] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceL) {
                summarySection
                if isLoading, jobs.isEmpty {
                    HStack(spacing: Theme.spaceM) {
                        ProgressView()
                        Text("ジョブを取得中…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if !errorText.isEmpty {
                    HStack(alignment: .top, spacing: Theme.spaceS) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.danger)
                            .accessibilityHidden(true)
                        Text(errorText)
                            .font(.subheadline)
                    }
                }
                jobsSection
                artifactsSection
                logsSection
            }
            .padding(Theme.spaceM)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.pageBackground)
        .navigationTitle(run.name.isEmpty ? "ビルド" : run.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task(id: run.id) { await reload() }
        .task(id: run.status) { await autoRefreshLoop() }
    }

    // MARK: - 概要

    private var summarySection: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.spaceS) {
                InfoRow(label: "状態", value: statusLabel)
                if !run.displayTitle.isEmpty {
                    InfoRow(label: "タイトル", value: run.displayTitle)
                }
                if !run.headBranch.isEmpty {
                    InfoRow(label: "ブランチ", value: run.headBranch)
                }
                if !run.headSHA.isEmpty {
                    InfoRow(label: "コミット", value: String(run.headSHA.prefix(7)))
                }
                if let created = run.createdAt {
                    InfoRow(label: "開始", value: Format.dateTime.string(from: created))
                }
                if let seconds = run.durationSeconds {
                    InfoRow(label: "所要時間", value: Format.duration(seconds))
                }
                if let url = URL(string: run.htmlURL), !run.htmlURL.isEmpty {
                    Link("GitHubで開く", destination: url)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private var statusLabel: String {
        if run.isRunning {
            return run.status == "queued" ? "待機中" : "実行中"
        }
        switch run.conclusion {
        case "success": return "成功"
        case "failure": return "失敗"
        case "cancelled": return "中止"
        case "skipped": return "省略"
        default: return run.conclusion ?? "終了"
        }
    }

    // MARK: - ジョブとステップ

    @ViewBuilder
    private var jobsSection: some View {
        if !jobs.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceS) {
                SectionLabel(title: "ジョブ")
                ForEach(jobs) { job in
                    jobCard(job)
                }
            }
        }
    }

    private func jobCard(_ job: JobInfo) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.spaceS) {
                HStack(spacing: Theme.spaceS) {
                    jobStatusIcon(job)
                    Text(job.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(jobStatusLabel(job))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(job.isFailure ? Theme.danger : Color.secondary)
                }
                .frame(minHeight: 28)

                ForEach(job.steps) { step in
                    HStack(spacing: Theme.spaceS) {
                        stepStatusIcon(step)
                            .frame(width: 20)
                        Text(step.name)
                            .font(.caption)
                            .foregroundStyle(step.isFailure ? Theme.danger : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                    }
                    .frame(minHeight: 22)
                }

                if job.isFailure {
                    Divider()
                    errorLinesView(job)
                }
            }
        }
    }

    @ViewBuilder
    private func errorLinesView(_ job: JobInfo) -> some View {
        if let lines = errorLinesByJob[job.id] {
            if lines.isEmpty {
                Text("ログ内に「error:」の行は見つかりませんでした。下のログアーカイブで全文を確認できます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Theme.spaceS) {
                    Text("エラー行（\(lines.count)件）")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.danger)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if let url = jobLogURLByJob[job.id] {
                ShareLink(item: url) {
                    Label("ジョブのログを共有", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }
            }
        } else {
            Button {
                Task { await fetchJobLog(job) }
            } label: {
                HStack(spacing: Theme.spaceS) {
                    if busyLabel == "job-\(job.id)" { ProgressView() }
                    Text("エラーを表示")
                }
                .frame(minHeight: 44)
            }
            .disabled(!busyLabel.isEmpty)
        }
    }

    @ViewBuilder
    private func jobStatusIcon(_ job: JobInfo) -> some View {
        if job.status != "completed" {
            ProgressView()
        } else if job.conclusion == "success" {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else if job.isFailure {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "minus.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private func jobStatusLabel(_ job: JobInfo) -> String {
        if job.status != "completed" {
            return job.status == "queued" ? "待機中" : "実行中"
        }
        switch job.conclusion {
        case "success": return "成功"
        case "failure": return "失敗"
        case "cancelled": return "中止"
        case "skipped": return "省略"
        default: return job.conclusion ?? "終了"
        }
    }

    @ViewBuilder
    private func stepStatusIcon(_ step: StepInfo) -> some View {
        if step.status != "completed" {
            ProgressView()
                .controlSize(.small)
        } else if step.conclusion == "success" {
            Image(systemName: "checkmark")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else if step.isFailure {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "minus")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    // MARK: - 成果物

    @ViewBuilder
    private var artifactsSection: some View {
        if !artifacts.isEmpty || ipaURL != nil {
            VStack(alignment: .leading, spacing: Theme.spaceS) {
                SectionLabel(title: "成果物")
                Card {
                    VStack(alignment: .leading, spacing: Theme.spaceM) {
                        ForEach(artifacts) { artifact in
                            Button {
                                Task { await fetchArtifact(artifact) }
                            } label: {
                                HStack(spacing: Theme.spaceS) {
                                    if busyLabel == "artifact-\(artifact.id)" {
                                        ProgressView()
                                    }
                                    Label("\(artifact.name) を取得（\(Format.bytes(artifact.size))）",
                                          systemImage: "arrow.down.circle")
                                }
                                .frame(minHeight: 44)
                            }
                            .disabled(!busyLabel.isEmpty)
                        }
                        if let ipaURL {
                            ShareLink(item: ipaURL) {
                                Label("IPAを共有（LiveContainerへ送る）",
                                      systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .primaryButton()
                        }
                    }
                }
            }
        }
    }

    // MARK: - ログ

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "ログ")
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    if run.isRunning {
                        Text("ビルドが終わると、ログアーカイブを取得できます。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if let logArchiveURL {
                        ShareLink(item: logArchiveURL) {
                            Label("ログアーカイブを共有", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .primaryButton()
                        Text("保存済み: \(logArchiveURL.lastPathComponent)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Button {
                            Task { await fetchLogArchive() }
                        } label: {
                            HStack(spacing: Theme.spaceS) {
                                if busyLabel == "logs" { ProgressView() }
                                Text("ログアーカイブを取得")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .primaryButton()
                        .disabled(!busyLabel.isEmpty)
                        Text("全ジョブのログをZIPで取得します。共有先で保存できます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 処理

    private func reload() async {
        guard let target = store.parsedRepo else { return }
        isLoading = true
        defer { isLoading = false }
        let client = GitHubClient(token: store.token)
        do {
            jobs = try await client.listJobs(owner: target.owner,
                                             repo: target.repo, runId: run.id)
            artifacts = (try? await client.listArtifacts(owner: target.owner,
                                                         repo: target.repo,
                                                         runId: run.id)) ?? []
            errorText = ""
        } catch {
            errorText = "ジョブを取得できませんでした。通信とPATの権限を確かめて、下に引いて再取得してください。(\(error.localizedDescription))"
        }
    }

    private func autoRefreshLoop() async {
        while run.isRunning, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled { return }
            await reload()
        }
    }

    private func fetchLogArchive() async {
        guard let target = store.parsedRepo else { return }
        busyLabel = "logs"
        defer { busyLabel = "" }
        do {
            let data = try await GitHubClient(token: store.token)
                .downloadRunLogs(owner: target.owner, repo: target.repo, runId: run.id)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("run-\(run.id)-logs.zip")
            try? FileManager.default.removeItem(at: url)
            try data.write(to: url, options: .atomic)
            logArchiveURL = url
            errorText = ""
        } catch {
            errorText = "ログアーカイブを取得できませんでした。PATの権限（Actionsの読み取り）を確かめて、もう一度試してください。(\(error.localizedDescription))"
        }
    }

    private func fetchJobLog(_ job: JobInfo) async {
        guard let target = store.parsedRepo else { return }
        busyLabel = "job-\(job.id)"
        defer { busyLabel = "" }
        do {
            let text = try await GitHubClient(token: store.token)
                .downloadJobLog(owner: target.owner, repo: target.repo, jobId: job.id)
            errorLinesByJob[job.id] = Self.extractErrorLines(text)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("job-\(job.id).log")
            try? FileManager.default.removeItem(at: url)
            try Data(text.utf8).write(to: url, options: .atomic)
            jobLogURLByJob[job.id] = url
            errorText = ""
        } catch {
            errorText = "ジョブのログを取得できませんでした。PATの権限（Actionsの読み取り）を確かめて、もう一度試してください。(\(error.localizedDescription))"
        }
    }

    /// ログテキストから「error:」を含む行を抜き出す。行頭のタイムスタンプは外す。
    static func extractErrorLines(_ text: String) -> [String] {
        var lines: [String] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            guard line.contains("error:") else { continue }
            lines.append(stripTimestamp(line))
            if lines.count >= 50 { break }
        }
        return lines
    }

    private static func stripTimestamp(_ line: String) -> String {
        // 例: 2026-12-12T07:31:25.2520620Z /path/File.swift:497:9: error: ...
        guard line.count > 28, line.contains("Z ") else { return line }
        let parts = line.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].contains("T"), parts[0].hasSuffix("Z") else {
            return line
        }
        return String(parts[1])
    }

    private func fetchArtifact(_ artifact: ArtifactInfo) async {
        guard let target = store.parsedRepo else { return }
        busyLabel = "artifact-\(artifact.id)"
        defer { busyLabel = "" }
        do {
            let data = try await GitHubClient(token: store.token)
                .downloadArtifact(owner: target.owner, repo: target.repo,
                                  artifactId: artifact.id)
            ipaURL = try ZipFiles.extractFirstIPA(data: data)
            errorText = ""
        } catch {
            errorText = "成果物の取得に失敗しました。もう一度試してください。(\(error.localizedDescription))"
        }
    }
}

extension StepInfo {
    var isFailure: Bool {
        status == "completed" && conclusion != nil && conclusion != "success"
            && conclusion != "skipped"
    }
}

extension Format {
    static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)秒" }
        let m = seconds / 60
        let s = seconds % 60
        if m < 60 { return s == 0 ? "\(m)分" : "\(m)分\(s)秒" }
        let h = m / 60
        return "\(h)時間\(m % 60)分"
    }
}
