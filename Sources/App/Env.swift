import Foundation

/// dev版（Fily Dev）と常用版で変わる値をまとめる
enum Env {
    #if DEBUG
    static let isDev = true
    static let dataDirName = "Fily Dev"
    static let logFileName = "fily-dev.log"
    #else
    static let isDev = false
    static let dataDirName = "Fily"
    static let logFileName = "fily.log"
    #endif

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    static var versionLabel: String {
        isDev ? "Fily v\(version) (dev)" : "Fily v\(version)"
    }

    /// 対象にするホーム。dev版だけ、環境変数`FILY_HOME`か`defaults write <bundle id> home <パス>`で差し替えられる
    /// （fixtureのフォルダで確認するため。フルディスクアクセスを許可していないMacで、保護されたフォルダを読まないためにも使う）
    static let home: String = {
        #if DEBUG
        let override = ProcessInfo.processInfo.environment["FILY_HOME"] ?? UserDefaults.standard.string(forKey: "home")
        if let override, !override.isEmpty { return (override as NSString).standardizingPath }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser.path
    }()

    /// 場所の一覧に出すホームの名前
    static var homeName: String {
        home == FileManager.default.homeDirectoryForCurrentUser.path ? NSUserName() : (home as NSString).lastPathComponent
    }

    static let logURL: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/fily", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(logFileName)
    }()
}
