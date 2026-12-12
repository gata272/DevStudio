import Foundation

struct GHError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct GitHubClient {
    let token: String

    private func request(method: String, path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "https://api.github.com" + path) else {
            throw GHError(message: "URLが不正です")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(code) else {
            let msg = json["message"] as? String ?? "不明なエラー"
            throw GHError(message: "GitHub API エラー (\(code)): \(msg)")
        }
        return json
    }

    func currentUser() async throws -> String {
        let json = try await request(method: "GET", path: "/user")
        return json["login"] as? String ?? "?"
    }

    /// files を1コミットで branch にアップロードする。戻り値はコミットSHA（全体）。
    func uploadFiles(owner: String, repo: String, branch: String,
                       files: [(path: String, data: Data)],
                       message: String,
                       progress: @escaping (Int, Int) -> Void) async throws -> String {
        let base = "/repos/\(owner)/\(repo)"
        let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch

        // 現在のブランチ先端を取得（空のリポジトリなら無し）
        var parentCommit: String? = nil
        var baseTree: String? = nil
        if let ref = try? await request(method: "GET", path: "\(base)/git/ref/heads/\(encodedBranch)"),
           let object = ref["object"] as? [String: Any],
           let sha = object["sha"] as? String {
            parentCommit = sha
            if let commit = try? await request(method: "GET", path: "\(base)/git/commits/\(sha)"),
               let tree = commit["tree"] as? [String: Any],
               let treeSha = tree["sha"] as? String {
                baseTree = treeSha
            }
        }

        // 各ファイルを blob 化
        var treeItems: [[String: Any]] = []
        for (i, file) in files.enumerated() {
            progress(i + 1, files.count)
            let blob = try await request(method: "POST", path: "\(base)/git/blobs", body: [
                "content": file.data.base64EncodedString(),
                "encoding": "base64",
            ])
            guard let sha = blob["sha"] as? String else {
                throw GHError(message: "blobの作成に失敗しました: \(file.path)")
            }
            treeItems.append(["path": file.path, "mode": "100644", "type": "blob", "sha": sha])
        }

        // tree 作成
        var treeBody: [String: Any] = ["tree": treeItems]
        if let baseTree { treeBody["base_tree"] = baseTree }
        let tree = try await request(method: "POST", path: "\(base)/git/trees", body: treeBody)
        guard let treeSha = tree["sha"] as? String else {
            throw GHError(message: "treeの作成に失敗しました")
        }

        // commit 作成
        var commitBody: [String: Any] = ["message": message, "tree": treeSha]
        if let parentCommit { commitBody["parents"] = [parentCommit] }
        let commit = try await request(method: "POST", path: "\(base)/git/commits", body: commitBody)
        guard let commitSha = commit["sha"] as? String else {
            throw GHError(message: "commitの作成に失敗しました")
        }

        // ref 更新（新規ブランチなら作成）
        if parentCommit != nil {
            _ = try await request(method: "PATCH", path: "\(base)/git/refs/heads/\(encodedBranch)", body: ["sha": commitSha])
        } else {
            _ = try await request(method: "POST", path: "\(base)/git/refs", body: ["ref": "refs/heads/\(branch)", "sha": commitSha])
        }
        return commitSha
    }
}

// MARK: - リポジトリ作成 / Actions / 成果物

struct RunInfo: Identifiable, Hashable {
    let id: Int
    let name: String
    let status: String        // queued / in_progress / completed
    let conclusion: String?   // success / failure / cancelled ...
    let htmlURL: String
    let headSHA: String
    var headBranch: String = ""
    var event: String = ""
    var displayTitle: String = ""
    var createdAt: Date? = nil
    var updatedAt: Date? = nil
    var runStartedAt: Date? = nil

    var isRunning: Bool { status != "completed" }
    var isFailure: Bool {
        status == "completed" && conclusion != nil && conclusion != "success"
    }
    /// 所要時間（秒）。開始時刻が無ければ作成時刻から数える。
    var durationSeconds: Int? {
        guard let start = runStartedAt ?? createdAt else { return nil }
        let end = status == "completed" ? (updatedAt ?? Date()) : Date()
        return max(0, Int(end.timeIntervalSince(start)))
    }
}

struct StepInfo: Identifiable, Hashable {
    let number: Int
    let name: String
    let status: String
    let conclusion: String?
    var id: Int { number }
}

struct JobInfo: Identifiable, Hashable {
    let id: Int
    let name: String
    let status: String
    let conclusion: String?
    let htmlURL: String
    var startedAt: Date? = nil
    var completedAt: Date? = nil
    var steps: [StepInfo] = []

    var isFailure: Bool {
        status == "completed" && conclusion != nil && conclusion != "success"
    }
}

struct ArtifactInfo: Identifiable {
    let id: Int
    let name: String
    let size: Int
}

extension GitHubClient {
    /// POST /user/repos で自分のアカウントにリポジトリを作成する
    func createRepository(name: String, isPrivate: Bool) async throws -> (fullName: String, defaultBranch: String) {
        let json = try await request(method: "POST", path: "/user/repos", body: [
            "name": name,
            "private": isPrivate,
            "auto_init": false,
        ])
        return (json["full_name"] as? String ?? name,
                json["default_branch"] as? String ?? "main")
    }

    private static func parseDate(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    private func runInfo(from r: [String: Any]) -> RunInfo {
        RunInfo(id: r["id"] as? Int ?? 0,
                name: r["name"] as? String ?? "",
                status: r["status"] as? String ?? "",
                conclusion: r["conclusion"] as? String,
                htmlURL: r["html_url"] as? String ?? "",
                headSHA: r["head_sha"] as? String ?? "",
                headBranch: r["head_branch"] as? String ?? "",
                event: r["event"] as? String ?? "",
                displayTitle: r["display_title"] as? String ?? "",
                createdAt: Self.parseDate(r["created_at"]),
                updatedAt: Self.parseDate(r["updated_at"]),
                runStartedAt: Self.parseDate(r["run_started_at"]))
    }

    /// 直近のActions実行一覧（新しい順）。アップロードしたコミットSHAと照合して使う。
    func recentRuns(owner: String, repo: String, branch: String) async throws -> [RunInfo] {
        let b = branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? branch
        let json = try await request(method: "GET", path: "/repos/\(owner)/\(repo)/actions/runs?branch=\(b)&per_page=10")
        let runs = json["workflow_runs"] as? [[String: Any]] ?? []
        return runs.map { runInfo(from: $0) }
    }

    /// ビルド履歴（新しい順、ブランチを問わない）。
    func listRuns(owner: String, repo: String, perPage: Int = 30) async throws -> [RunInfo] {
        let o = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
        let r = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? repo
        let json = try await request(method: "GET",
                                     path: "/repos/\(o)/\(r)/actions/runs?per_page=\(perPage)")
        let runs = json["workflow_runs"] as? [[String: Any]] ?? []
        return runs.map { runInfo(from: $0) }
    }

    /// ラン内のジョブとステップ。
    func listJobs(owner: String, repo: String, runId: Int) async throws -> [JobInfo] {
        let o = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
        let r = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? repo
        let json = try await request(method: "GET",
                                     path: "/repos/\(o)/\(r)/actions/runs/\(runId)/jobs?per_page=30")
        let jobs = json["jobs"] as? [[String: Any]] ?? []
        return jobs.map { j in
            let steps = (j["steps"] as? [[String: Any]] ?? []).map { s in
                StepInfo(number: s["number"] as? Int ?? 0,
                         name: s["name"] as? String ?? "",
                         status: s["status"] as? String ?? "",
                         conclusion: s["conclusion"] as? String)
            }
            return JobInfo(id: j["id"] as? Int ?? 0,
                           name: j["name"] as? String ?? "",
                           status: j["status"] as? String ?? "",
                           conclusion: j["conclusion"] as? String,
                           htmlURL: j["html_url"] as? String ?? "",
                           startedAt: Self.parseDate(j["started_at"]),
                           completedAt: Self.parseDate(j["completed_at"]),
                           steps: steps)
        }
    }

    /// ラン全体のログアーカイブ（ZIP）。
    func downloadRunLogs(owner: String, repo: String, runId: Int) async throws -> Data {
        let o = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
        let r = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? repo
        guard let url = URL(string: "https://api.github.com/repos/\(o)/\(r)/actions/runs/\(runId)/logs") else {
            throw GHError(message: "URLが不正です")
        }
        return try await ArtifactDownloader.download(url: url, token: token)
    }

    /// ジョブ1件のログ（テキスト）。
    func downloadJobLog(owner: String, repo: String, jobId: Int) async throws -> String {
        let o = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
        let r = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? repo
        guard let url = URL(string: "https://api.github.com/repos/\(o)/\(r)/actions/jobs/\(jobId)/logs") else {
            throw GHError(message: "URLが不正です")
        }
        let data = try await ArtifactDownloader.download(url: url, token: token)
        return String(decoding: data, as: UTF8.self)
    }

    func listArtifacts(owner: String, repo: String, runId: Int) async throws -> [ArtifactInfo] {
        let json = try await request(method: "GET", path: "/repos/\(owner)/\(repo)/actions/runs/\(runId)/artifacts")
        let arr = json["artifacts"] as? [[String: Any]] ?? []
        return arr.map { ArtifactInfo(id: $0["id"] as? Int ?? 0,
                                      name: $0["name"] as? String ?? "artifact",
                                      size: $0["size_in_bytes"] as? Int ?? 0) }
    }

    func downloadArtifact(owner: String, repo: String, artifactId: Int) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/actions/artifacts/\(artifactId)/zip") else {
            throw GHError(message: "URLが不正です")
        }
        return try await ArtifactDownloader.download(url: url, token: token)
    }
}

/// 成果物ZIPのダウンロード用。リダイレクト先（署名付きURL）には認証ヘッダを付けない。
final class ArtifactDownloader: NSObject, URLSessionDataDelegate {
    private var buffer = Data()
    private var continuation: CheckedContinuation<Data, Error>?
    private var statusCode = 0

    static func download(url: URL, token: String) async throws -> Data {
        let d = ArtifactDownloader()
        var req = URLRequest(url: url)
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return try await withCheckedThrowingContinuation { cont in
            d.continuation = cont
            let session = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
            session.dataTask(with: req).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var r = request
        r.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(r)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
        } else if statusCode == 200 {
            continuation?.resume(returning: buffer)
        } else {
            continuation?.resume(throwing: GHError(message: "取得に失敗しました (HTTP \(statusCode))"))
        }
        continuation = nil
    }
}

// MARK: - リポジトリ一覧 / Release一覧

extension GitHubClient {
    private func requestList(method: String, path: String) async throws -> [[String: Any]] {
        guard let url = URL(string: "https://api.github.com" + path) else {
            throw GHError(message: "URLが不正です")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let msg = json["message"] as? String ?? "不明なエラー"
            throw GHError(message: "GitHub API エラー (\(code)): \(msg)")
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    /// トークンでアクセスできる自分のリポジトリ一覧（更新が新しい順、最大100件）
    func listMyRepos() async throws -> [RepoInfo] {
        let arr = try await requestList(method: "GET", path: "/user/repos?per_page=100&sort=updated")
        return arr.compactMap { r in
            guard let fn = r["full_name"] as? String else { return nil }
            return RepoInfo(fullName: fn,
                            defaultBranch: r["default_branch"] as? String ?? "main",
                            isPrivate: r["private"] as? Bool ?? false)
        }
    }

    /// Release一覧（配布ソース生成用）。トークンが無ければ未認証で公開分だけ読む。
    func listReleases(owner: String, repo: String) async throws -> [[String: Any]] {
        let o = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
        let r = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? repo
        return try await requestList(method: "GET", path: "/repos/\(o)/\(r)/releases?per_page=10")
    }
}
