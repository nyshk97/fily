# Fily

全画面で作業しているときに、ホットキーでカーソルの横に出して、ファイルを探して掴んで渡すための自分用アプリ。
Finderの代わりに、よく使う操作だけを持つ。Finderは消さないので、頻度の低い操作はFinderに残す。

兄弟アプリの`~/mycast`・`~/capit`と同じ型で作っている。Swift + AppKit（パネルの中身はSwiftUI）+ XcodeGen。`project.yml`が正で、`.xcodeproj`は生成物。
計画と決定の経緯は`docs/plans/`、見た目は`DESIGN.md`と`docs/mocks/`（パネルは`panel-columns.html`、検索の範囲は`search-scope.html`の「A」）、動作確認は`VERIFY.md`。

- 表示名は`Fily`、リポジトリは`nyshk97/fily`（PUBLIC）、caskは`nyshk97/tap/fily`
- 2026-12-15にv0.1.0をリリースした。残っているのは、MacBookでの動作確認とホットキーの決定（`docs/plans/2026-12-15-1301-Fily初期実装.md`の「動作確認」）

## 作る理由

- 全画面のアプリにファイルをドラッグ&ドロップしたいとき、Finderを出して並べるのが面倒
- 渡したいのは、最近のファイル（直前に撮った・ダウンロードした・書き出したもの）が多い
- Finderの検索が思うように当たらない
- 選択中のファイルの絶対パスをコピーするのが手間

## 固定の挙動（設定画面は作らない）

挙動は固定値としてコードに書く。変えたくなったら、コードを直してリリースする。

- ホットキーは、常用が⌥Space（仮）、devが⌥⇧Space → `Sources/App/HotKeys.swift`
- パネルは720 × 400。カーソルのある画面で、パネルの左上をカーソルの右下に置く。下に入らなければ上、右に入らなければ左へずらす → `Sources/Core/PanelPlacement.swift`
- 前面のアプリは切り替えない。パネルだけがキー入力を受ける（mycastは自分をアクティブにするが、Filyはしない）
- 背景は透かさない（`windowBackgroundColor`）
- 開くたびに、検索はやめた状態、場所は「最近」、いちばん新しいファイルを選んだ状態に戻す
- 左に場所の一覧（最近・ダウンロード・デスクトップ・Capit・ホーム・Dropbox）、右に3つの列。フォルダを選ぶと次の列に中身、ファイルを選ぶと次の列にプレビュー
- 「最近」は`~/Downloads`・`~/Desktop`・`~/Library/Caches/capit/`の直下。追加した日時と変更した日時の新しいほうで並べ、上から200件
- 検索欄は、下の虫眼鏡を押すか⌘Fで出したときだけ出る。出すと入力ソースをABCに切り替え、検索をやめるか閉じると戻す。語を入れると、列の代わりに検索結果を出す
- 検索の範囲は、検索欄を出したときに見ていた場所（「最近」・左の場所・選んでいる列のフォルダ）で、検索欄の左にチップで出す。もう一度⌘F（か虫眼鏡）を押すとホーム全体に広げ、さらに押すと元の範囲に戻す。欄が空のときのBackspaceと、チップの×でもホーム全体に広げる。打った語は、範囲を変えても残す。結果の下に、もう一方の範囲で当たる件数を出す。ホームを見ているときはホーム全体なので、チップは出さない → `Sources/Core/SearchScope.swift`
- フォルダの範囲は、インデックスで下の階層まで探す。インデックスに中身が入っていないフォルダ（`node_modules`の中、深い場所のリンクの先など）は、そのフォルダの直下だけを絞る
- 語は、スペースで区切ったものをすべて含む部分一致で、大文字小文字とNFC・NFDの違いは無視する。範囲がフォルダのときは、そのフォルダより下の部分にだけ当てる（「ダウンロード」で`downloads`と打っても全部は当たらない）。ドットで始まる語（`.png`）は拡張子として、ファイルの名前の末尾にだけ当てる。すべての語が名前に含まれるものが先、その中では変更日時の新しい順（「最近」は「最近」の並び）、上から200件
- インデックスに入れないものは`Sources/Core/FileIndex/FileIndex.swift`の`IndexRules`。`node_modules`・`.git`・`build`などの中、`~/Library`（Capitのキャッシュだけは入れる）、`~/OrbStack`、隠しファイル、ドットで始まるフォルダ、パッケージの中身
- ホームの直下のシンボリックリンクは、リンク先をたどって対象にし、パスはリンクの側（`~/station/…`）で持つ。深い場所のリンクは、列では入れるが、検索の対象にはしない
- 操作は、Enterで前面のアプリにペースト、⌘Enterとダブルクリックで開く、spaceでQuick Look（⌘Yでも同じ）、⌘RでFinderで表示。対象は1件だけ
- 下のキーの案内には、Enterでペーストする先のアプリをアイコンと名前で出す（「Slackにペースト」）。2枚の画面のとき、パネルと前面のアプリが別の画面にあることがあるため → `Sources/Core/PasteHint.swift`
- Quick Lookは、Finderと同じくspaceで出し入れする。出している間は、矢印キーやクリックで選択を変えると中身も変わる。検索欄に打っている間のspaceは語の区切りで、↑↓で結果を選んだあとのspaceがQuick Lookになる
- Escは、Quick Look → 検索 → パネルの順に閉じる
- 絶対パスのコピーは、行の右クリック（controlを押しながらのクリックでも同じ）のメニューから行う。メニューは、開く・Finderで表示・Quick Look・パスをコピー
- ⌘⇧.で、隠しファイルを列に出すかどうかを切り替える。次に開いたときも同じ状態にする。隠しファイルは薄く出す。「最近」と検索には出さない
- ファイルを掴むとパネルが消え、落とすと閉じる。落とし損ねると、同じ場所・同じ選択で戻る

## v1に入れないもの

- リネーム・移動・ゴミ箱、複数選択、ファイルの中身の検索、タグ、ネットワークのボリューム
- v1を使って足りないと感じたものから足す

## コマンド

`.mise.toml`のtasksを見る。主なものは、`mise run build` / `test` / `run`（devを/Applicationsに置いて起動）/ `signing` / `icon` / `release`。

## 構成

- `Sources/Core/` — 純粋関数（テストの対象。テストはアプリをホストにせず、このフォルダだけをコンパイルする）。列の状態（`ColumnBrowser`）、インデックス（`FileIndex/`）、「最近」の並び、パネルの位置
- `Sources/App/` — 起動・単一インスタンス・ホットキー・入力ソース・メニューバー・Sparkle
- `Sources/Files/` — フォルダの読み込み、場所と「最近」、ホームを歩いてインデックスを作る処理（`HomeIndex`）、FSEvents、サムネイル
- `Sources/Panel/` — パネルの開閉・キー操作・ドラッグ・Quick Look（`PanelController`）、画面（`PanelView`）、貼り付けと知らせ（`Actions`）

## 会社貸与PCでの制約

会社貸与PC（判定はグローバルのCLAUDE.md）では、Claude Codeのセッションからkeychainに触らない。
`mise run signing`・`mise run release`・`generate_keys` / `sign_update`は、自分のTerminalで叩く。
セッションのビルドは、署名のxcconfigがなければad-hocになる（`scripts/ensure-signing-xcconfig.sh`）。

## 罠

- 掴んでいる間にパネルを隠す方法は`orderOut`にする。`alphaValue = 0`と`ignoresMouseEvents = true`で隠すと、ドラッグの終わりの知らせが来なくなる（2026-12-15）
- `QLPreviewPanel`は`makeKeyAndOrderFront`で出さない。アクティブでないアプリではキー入力を受けられず、打ったキーが前面のアプリへ流れる。`orderFront`で出し、キーはFilyのパネルで処理する。Quick Lookは広がるアニメーションを終えると自分をキーウィンドウにするので、`onResignKey`でFilyのパネルが取り直す。`orderFrontRegardless`は使わない。Quick Lookの出し方を通らず、画面の左下に「項目が選択されていません」で出てから中身に合わせて動き、カクつく（2026-12-15）
- `QLPreviewPanel`は、`updateController()`と`reloadData()`を済ませてから出す。キー入力の受け先がテキストの入力欄でないとき、`updateController()`を呼ばないとパネルに中身の問い合わせが来ず、「項目が選択されていません」になる。閉じるのは`close()`で、`orderOut`だと画面に残ることがある（2026-12-15）
- `QLPreviewPanel`の`close()`は、閉じるアニメーション（約0.2秒）が終わってから本当に閉じる。その途中で出し直すと、閉じ終わったときに出したばかりのQuick Lookも閉じる。`isVisible`がfalseになるのを待ってから出す（`quickLookPending`。2026-12-15）
- 右クリックのメニューやQuick Lookを閉じた直後は、パネルが一時的にキー入力を失う。その間は「キー入力を失ったら閉じる」を止めて、取り直す（`keepOpenUntil`・`menuOpen`）
- `FileManager.contentsOfDirectory(at:)`は、シンボリックリンクのURLを渡すと中身を返さない。リンク先を読んで、パスだけリンクの側に付け替える（`DirectoryLister.entries(in:)`）
- FSEventsは実体のパスで知らせてくる。ホームから見たパスに直してから、除外のルールを当てる（`HomeIndex.apply`）。順番を逆にすると、`~/Library`の下に実体があるDropboxとCapitのキャッシュの変更が捨てられる
- 検索の時間はビルドの最適化で10倍以上変わる。テストとdev版も`-O`でコンパイルしている（`project.yml`）
- dev版は、ホームを差し替えていないと実際のホームを読む。フルディスクアクセスを許可していないMacでは、検証用のホームに差し替えてから起動する（`VERIFY.md`）
- `station`のMCPの`desktop`系のツールは、Filyのパネルからのドラッグを断る。`scripts/verify/drag.swift`を使う
- Sparkleの署名の鍵は、miniのkeychainに置かない。`scripts/release.sh`は、keychainに鍵があるとそちらを使い、Stationの会話から叩くと許可のダイアログで止まる。miniでは`Dropbox/secrets/sparkle-ed25519-fily-private.key`で署名する（2026-12-15）
- フルディスクアクセスの一覧には、アプリが自動では出ない。「＋」から`/Applications/Fily.app`を選んで足す
- Brewfileでは、miniに入れない条件を付けている。miniではdev版（Fily Dev）だけを、確認のときに起動する。確認が終わったら`pkill -x "Fily Dev"`で止める

## まだ決めていないこと

- 常用のホットキー。仮の⌥Spaceで作ってあり、実機で触ってから決める。使用中のキーは、mycastの⌃L・⌃⌘Space・⇧⌘V、Capitの⌘⇧3〜6、Memodeの左Shift 2回。⌃⌥Spaceは入力ソースの切り替えと重なる

## 却下した案と、取り下げた決定

- mycastの画面として足す: 常駐するインデックス、フルディスクアクセス、ファイル操作を持つので、「Raycastで使っていた機能だけ」というmycastの範囲を超える
- RustとTauriで作る: 画面がWebViewになり、ファイルを掴んで外に落とす操作やQuick Lookを自分でつなぐことになる。検索の速さを決めるのは言語ではなく、自前のインデックスを持つかどうか
- 最初からRustのコアとSwiftの画面に分ける: ビルドと受け渡しが二重になる。50万件で1回の検索が12ms以内に収まったので、置き換える理由がない
- Finderと同じ機能をひととおり作る: 使えるようになるまでが長く、全画面でのドラッグの解消が遅れる
- サムネイルのグリッド・行の一覧・横1列の帯を主役にする: 普段のFinderをカラム表示で使っているので、同じ形に寄せた
- 「フォルダ階層をたどる画面を主役にしない」「カラム表示はFinderに残す」は、2026-12-15に取り下げた
