# Filyの動作確認

## ビルドとテスト

```sh
mise run test    # 単体テスト（Sources/Coreの純粋関数。検索の時間も測る）
mise run run     # dev版をビルドして/Applications/Fily Dev.appに置き、起動し直す
mise run log     # dev版のログ（~/Library/Logs/fily/fily-dev.log）
```

検索の時間は、テストのログの`SPEED`の行に出る。

```sh
grep SPEED build/xcodebuild-test.log
```

## 検証用のホーム

フルディスクアクセスを許可していないMacや、決まった中身で確認したいときは、検証用のホームを作ってdev版に読ませる。

```sh
FB="$HOME/Library/Application Support/Fily Dev/verify"
python3 scripts/verify/make_fixture_home.py "$FB"
defaults write io.github.nyshk97.fily.dev home "$FB/home"   # 元に戻すときは defaults delete io.github.nyshk97.fily.dev home
mise run run
```

`$FB/home`がホーム、`$FB/outside`がホームの外（リンク先）になる。中身は、ホームの外へのリンク（`station`）、Dropboxのリンク、iCloud Drive（`~/Library/Mobile Documents/com~apple~CloudDocs`）、深い場所のリンク、リンク先がないリンク、隠しファイル、パッケージ、`node_modules`・`.git`・`build`、NFDの名前のファイル。

環境変数`FILY_HOME`でも差し替えられるが、`open`で起動したアプリには届かないので、`defaults`を使う。

## 検証フック（dev版だけ）

動いているdev版に、実行ファイルを引数付きで起動して渡す。引数は左から順に実行される。

```sh
B="/Applications/Fily Dev.app/Contents/MacOS/Fily Dev"
"$B" --show 300,900 --dump /tmp/fily.json --snapshot /tmp/fily.png
```

| 引数 | 動き |
|---|---|
| `--open [x,y]` | ホットキーと同じ処理で開く。キー入力を取る。座標はAppKitの画面座標 |
| `--show [x,y]` | キー入力も入力ソースも取らずに、表示だけする |
| `--hide` | 閉じる |
| `--key down\|up\|left\|right\|escape\|space\|hidden\|shift-down\|shift-up\|all` | 実際のキーと同じ処理を通す。`space`はQuick Lookの出し入れ、`hidden`は⌘⇧.、`shift-down`・`shift-up`は⇧↓・⇧↑、`all`は⌘Aと同じ |
| `--search` | 検索欄を押す・⌘Fと同じ。検索していなければ、今いる場所を範囲にして出し、出していれば範囲を切り替える |
| `--select <列>,<行>` | クリックと同じ選び方をする。列0が場所の一覧 |
| `--click <列>,<行> [cmd\|shift]` | 行を押すのと同じ選び方をする。`cmd`は⌘クリック、`shift`は⇧クリック。列を`-1`にすると、検索結果の行 |
| `--query <文字列>` | 検索欄を出して、語を入れる。結果は別のスレッドで出るので、続けて`--dump`する |
| `--action open\|copyPath\|reveal\|quickLook` | 選んでいるものに対して行う。実際に開く |
| `--reload` | 列の中身を読み直す |
| `--appearance light\|dark\|system` | パネルの見た目を切り替える |
| `--dump <json>` | 状態を書き出す。列・選択・検索結果・検索の範囲（`scope`・`localScope`・`scopeTabs`・`homeTotal`・`subtreeTotal`）・インデックスの件数・権限・ペーストボード・最後の操作・複数選択（`targets`・`multiColumn`・`resultMulti`・`columns[].selected`）・検索結果の行の中心（`resultRowCenters`） |
| `--dump-index <txt>` | インデックスに入っているパスをすべて書き出す |
| `--snapshot <png>` | パネルを画像で保存する |

`--show`と`--dump`と`--snapshot`は、フォーカスを取らないので、人が作業中でも使える。

## 列の並び

どの場所・どのフォルダの列も、新しい順（追加した日時と変更した日時の新しいほう）になる。検証用のホームは作った直後なので、あとから作ったものが上に来る。

- 左のダウンロードを選んで（`--select 0,1`）`--dump` → `columns`の列1を控える。`touch`でいちばん下のファイルの変更日時を今にし、新しいファイルを1つ作ってから開き直す → 新しいファイルが先頭、`touch`したファイルがその次に来る
- 左のhome（`--select 0,4`）の列も同じで、中身を書き換えたフォルダ（上の`Downloads`）が先頭に来る

## dev版を起動し直す

終了した直後の`open`は、エラーを出さずに何もしないことがある。その状態で検証フックを渡すと、渡したコマンドがアプリ本体として起動し、戻ってこなくなる（2026-12-26）。`pgrep -x "Fily Dev"`で起動したことを確認してから渡す。

## 検索の範囲

検証用のホームに差し替えたdev版で、検証フックを渡し、`--dump`の`scope`・`showsResults`（結果の一覧を出しているか）・`filterColumn`（その場で絞り込んでいる列。なければ-1）・`homeTotal`・`scopeTabs`（範囲の帯のタブごとの名前・選択・件数）と`columns`を見る。ホームの名前は、差し替えたホームのフォルダ名（検証用のホームなら`home`）になる。列と行の番号は、そのときの`--dump`の`columns`で調べる。

`--show`で開いたパネルは、検索を始めるとキー入力を取り、次に検証フックを渡したときにフォーカスを失って閉じることがある。1つの場面は、`--show`から`--dump`まで1回の起動にまとめて渡す（その場の絞り込みは、その場で終わるので、同じ起動の`--dump`に出る）。

```sh
"$B" --show 300,300 --select 0,1 --search --query png --dump /tmp/fily.json --snapshot /tmp/fily.png
```

- 「最近」: `--open --search --query png` → `scope`が「最近」。続けて`--search`でホーム、もう一度で「最近」に戻る。切り替えたあとも、`scopeTabs`の件数がタブと入れ替わっていない
- 検索欄のキー: `--open --select 0,1 --search --query "photo png"`のあと、`desktop`系のツールの`key`で実際のキーを送る（`app`は前面のアプリ）。`cmd+Right Left Left Left ctrl+k` → `query`が`photo `になる。`cmd+a z` → `z`だけになる。`pbcopy`でクリップボードに文字を入れてから`cmd+v` → その文字が入る。`cmd+a cmd+c`と`cmd+a cmd+x` → `pbpaste`に語が出る（カットは`query`が空になる）。`cmd+z`で戻り、`cmd+shift+z`でやり直す。`BackSpace`を語の文字数より多く送る → `query`が空になっても、`scope`は変わらない。Escで検索をやめてから`ctrl+k` → 選択が1つ上へ動く
- ホームから検索: 左のホームを選んで（`--select 0,4`）`--search --query png` → `scopeTabs`がホームの1つだけ。もう一度`--search`しても変わらない
- その場の絞り込み: 左のダウンロードを選んで（`--select 0,1`）`--search --query png` → `showsResults`がfalse、`filterColumn`が1、`columns`の列1が`photo.png`だけ。続けて`--key escape` → 列1が4件に戻り、`photo.png`を選んだまま
- 範囲の切り替え: 上に続けて`--search` → `showsResults`がtrueで、`scopeTabs`のhomeが選ばれる。もう一度`--search`で、同じ絞り込みに戻る
- 選んだフォルダが範囲: 左のhome（`--select 0,4`）→ `notes`を選んだだけで（`--select 1,<notesの行>`）`--search --query md` → `scopeTabs`の先頭が`notes`で、`filterColumn`が2、`focus`が2。`--snapshot`を`--search`の前に撮ると、ツールバーの名前が`notes`になっている。語を`zzz`にして`--key escape` → `focus`が1に戻り、`notes`を選んだまま
- ファイルを選んでいるときは、その列のフォルダ: 上の`notes`に`--key right`で入り、`README.md`を選んで（`--select 2,<README.mdの行>`）`--search --query md` → `scopeTabs`の先頭が`notes`。`--key right`で入った直後は先頭の行が選ばれていて、それがフォルダなら、そのまま`--search`すると範囲はそのフォルダになる
- 「最近」の例外: 検証用のホームの`Desktop`に、ファイルを1つ入れたフォルダを一時的に作る（「最近」の先頭に出る。確認のあとに消す）。`--show --search --query png` → フォルダが選ばれていても、`scopeTabs`の先頭が「最近」で、`filterColumn`が1。`--show --key right --search` → そのフォルダが範囲になる
- フォルダより下: 左のhome（`--select 0,4`）→ `notes`を選んで（`--select 1,<notesの行>`）`--search --query md` → `scopeTabs`が`notes`（1件）・`notes/**`（2件）・`home`の3つで、`filterColumn`が2。続けて`--search` → `showsResults`がtrueで、`results`が`~/notes/README.md`と`~/notes/ideas/pricing.md`だけ。もう一度`--search`でhome、さらに`--search`で直下の絞り込みに戻る
- フォルダより下のタブが出ない場面: 左のダウンロード（サブフォルダがない）、`notes`の中の`deep-link`（深い場所のリンク）、`proj`の中の`node_modules`を選んで`--search` → `scopeTabs`が2つのまま。「最近」も2つ、ホームは1つ
- フォルダだけ: 左のhome（`--select 0,4`）→ `proj`を選んで（`--select 1,<projの行>`）`--search --query /` → 列2が`build`・`dist`・`node_modules`・`src`の4つだけ（並びは列のまま。`Sample.app`と`README.md`は消える）。`--key down`で次の行へ動く
- 場所を押してやめる: 上に続けて`--select 0,0` → `searchActive`がfalseになり、列1が「最近」の中身になる
- パスを入れる: `--show --query "~/.claude/skills/weekly_notes/SKILL.md "` → `showsPath`がtrueで、`results`がその1件。`/etc/hosts`（ホームの外）と`~/proj/node_modules/pkg/index.js`（インデックスにないもの）も同じ。`~/station/docs/oper`（途中まで）は`showsPath`がfalseで、`operations.md`が出る
- パスの一部を入れる: 「最近」のまま`--query skills/weekly_notes/SKILL.md` → ⌘Fを押さなくても`scope`が`home`で、`~/Dropbox/dotfiles/.claude/skills/weekly_notes/SKILL.md`の1件。`.claude/skills/weekly_notes/SKILL.md:12`も同じ。`notes`を範囲にして`ideas/pri` → `scopeTabs`が`notes/**`と`home`の2つ
- 隠しフォルダ: `--dump-index`に、`Dropbox/dotfiles/.claude`の中があり、`.claude`・`.config`（ホームの直下）、`proj/.git`、`proj/.DS_Store`、`proj/.claude/worktrees`の中がない。`~/Dropbox/dotfiles/.claude`にファイルを作って2秒後に探すと出て、消すと出なくなる
- 隠しファイルを切り替えても絞り込みが残る: 絞り込んだまま`--key hidden` → 読み直した中身を同じ語で絞る。確認のあとは`--key hidden`で戻す（次に開いたときも残るため）

見た目は`--snapshot`で撮る。タブが3つのときの幅は、検証用のホームの`notes`の中に、長い名前のフォルダとその中のサブフォルダを一時的に作って撮る（確認のあとに消す）。⌘Fは、`desktop`系のツールの`key`で実際のキーも送る。範囲の帯のタブのクリックは、`desktop`系のツールでは押せず（Filyが前面のアプリにならないため）、プロセスに直接送ったクリックも届かないので、人が確認する。

## ドラッグ

パネルは前面のアプリを切り替えないので、`station`のMCPの`desktop`系のツールではドラッグできない。合成したマウスのイベントを送るツールを使う。

```sh
swiftc -O scripts/verify/drag.swift -o /tmp/fily-drag
/tmp/fily-drag <x1> <y1> <x2> <y2> "Fily Dev"            # 落とす
/tmp/fily-drag <x1> <y1> <x2> <y2> "Fily Dev" escape     # Escで取り消す（落とし損ねる）
```

- 座標は、左上が原点の画面座標。行の中心は`--dump`の`panes[].rowCenters`に出る
- 開始点のいちばん手前のウィンドウが指定のアプリでなければ、何もせずに終わる
- Claude CodeのBashからは、sandboxを無効にして実行する
- 判定は、ログの`drag.ended operation=`で行う。1なら落ちて`panel.closed reason=dropped`、0なら`panel.restored_after_drag`
- 落とす先は、全画面にしたテキストエディットのリッチテキストの書類が使える。実行する前に`ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1000000000); exit}'`で、人が画面を触っていないことを確認する
- 落ちたファイルの数とパスまで見るときは、落とすだけのウィンドウを出すツールを使う。Finderのウィンドウに落とすと、カラム表示ではどのフォルダに落ちたかが分かりにくい（2026-12-17に、受け取られたのにコピーが見つからなかった）

```sh
swiftc -O scripts/verify/droptarget.swift -o /tmp/fily-droptarget
/tmp/fily-droptarget 1150 480 300 200 40 > /tmp/drop.out &    # 左上が(1150,480)の300 × 200に出し、40秒待つ
```

落ちると、`/tmp/drop.out`に`DROPPED count=3`と、パスが1行に1つ出る。

## 複数選択

検証用のホームに差し替えたdev版で確認する。

- 列: `--show 300,900 --click 1,1 --click 1,3 cmd --click 1,4 shift --dump` → `columns[1].selected`が`[1, 3, 4]`、`multiColumn`が1、`panes`がプレビューなしで、`targets`が3件。⇧クリックは、⌘クリックで足した1を残したまま、起点の3から4までを足す
- 掴んで渡す: 上のあと、`fily-droptarget`を出してから、3の行を`fily-drag`で掴んで落とす → ログが`drag.started count=3`、`/tmp/drop.out`が`DROPPED count=3`で、パスが列の並び。選んでいない2の行を掴むと`count=1`。`escape`で取り消すと`columns[1].selected`が`[1, 3, 4]`のまま
- 選んでいる行を押して離す: `fily-click`で4の行を押す → `columns[1].selected`が`[4]`になり、プレビューが出る
- 検索結果: `--show 300,900 --query md --search --dump <json> --click -1,0 --click -1,2 cmd --dump <json>` → `resultMulti`がtrueで、`targets`が2件。結果は別のスレッドで出るので、`--click`の前に`--dump`を挟んで待つ（挟まないと、結果が出る前の`--click`が何もせず、あとの⇧クリックが0の行から範囲を取る）。行の中心は`resultRowCenters`
- キー: `--open`で開いてから、`desktop`系のツールの`key`で`shift+Down shift+Down` → `[0, 1, 2]`。`cmd+a` → 列を全部。`Up` → 主の行の1つ上だけになり、プレビューが出る
- Quick Look: 2件を選んで`space` → ログが`quicklook.items n=2`。`Right`で`quicklook.step index=1`になり、画像が次のものに変わる。`Escape`のあとの`--dump`で`quickLookVisible`がfalse、選択は2件のまま

⌘クリック・⇧クリックは、`fily-click`の最後に`cmd`・`shift`を付けて送る（`fily-click <x> <y> "Fily Dev" shift`）。ツールは修飾キーを押して離す。マウスのイベントに修飾キーを付けるだけにすると、システムの状態にshiftが押したままで残り、次の`fily-drag`が⇧クリックになって掴めない（2026-12-17）。残っていないかは、`CGEventSource.flagsState(.hidSystemState)`に`0x20000`（shift）・`0x100000`（⌘）が入っていないかで見る

## パネルを動かす

ツールバーの検索欄の外と、場所の一覧の上の帯を`fily-drag`で掴んで動かし、`--dump`の`frameTopLeft`が動かした分だけ変わるのを見る。検索欄・場所の行・列の中を掴んだときは変わらない。ファイルの行を掴んで`escape`で取り消すと、動かした位置のまま戻る（`panel.restored_after_drag`）。

`fily-drag`は押している間に揺れを送るので、SwiftUIのタップ（検索欄を押す）はこれでは起きない。押すだけの確認は、クリックだけを送るツールを使う。

```sh
swiftc -O scripts/verify/click.swift -o /tmp/fily-click
/tmp/fily-click <x> <y> "Fily Dev"
```

## 右クリック

行の右クリックのメニューも、`desktop`系のツールでは出せない。合成した右クリックを送るツールを使う。

```sh
swiftc -O scripts/verify/rightclick.swift -o /tmp/fily-rightclick
/tmp/fily-rightclick <x> <y> "Fily Dev"
```

出たかどうかは、ログの`menu.shown`で分かる。メニューの項目は、`desktop`系のツールの`key`で`Down`と`Enter`を送って選べる。

## キー入力

`desktop`系のツールの`key`と`type`は、前面のアプリを指定すれば、キー入力を受けているFilyのパネルに届く。↑↓・←→・space・⌘F・⌘⇧.・ホットキー（dev版は⌥⇧Space）を確認できる。

Quick Lookを閉じたあとは、`--dump`の`quickLookVisible`がfalseになっていることまで見る。ログの`quicklook.closed`だけでは、ウィンドウが画面に残っていても気づけない。

Quick Lookの出し入れは、検証フックではなく、`desktop`系のツールの`key`で実際のキーを送って確認する。フックはキーの処理を通らず、キーウィンドウの取り合いも起きないので、次の3つを見逃す。

- 開いてすぐ出す: `key`で`alt+shift+space space`と続けて送り、すぐに`screenshot`する。画面の左下に「項目が選択されていません」が写れば、出し方が崩れている。続けて`Down`を送り、中身が次のファイルに変わることで、キー入力がFilyに戻っているのを見る（ログの`quicklook.key_retaken`）
- 素早く出し直す: 出している間に`space space`と送る。閉じるアニメーションの途中の2回目が、ログの`quicklook.pending` → `quicklook.pending_done`を通って、Quick Lookが出たままになる
- 全画面のアプリの上: 全画面にしたテキストエディットの上で同じことをして、最後にテキストエディットの書類が空のままか（キーが漏れていないか）を`osascript -e 'tell application "TextEdit" to get text of front document'`で見る

`/System/Library/Desktop Pictures/`の`.heic`を`sips -s format png`で`~/Desktop`に書き出すと、「最近」の先頭に画像が並ぶ。終わったら消す。

## 人が確認するもの

- フルディスクアクセスの許可（システム設定のスイッチ）
- MacBookの全画面のアプリでの、掴んで落とす操作の手触り
- 内蔵だけのときと、内蔵 + Studio Displayのときの、パネルの出る位置
- かなで変換している途中のEnter・⌃J・⌃Kが、IMEに渡るか
