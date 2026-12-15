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

`$FB/home`がホーム、`$FB/outside`がホームの外（リンク先）になる。中身は、ホームの外へのリンク（`station`）、Dropboxのリンク、深い場所のリンク、リンク先がないリンク、隠しファイル、パッケージ、`node_modules`・`.git`・`build`、NFDの名前のファイル。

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
| `--key down\|up\|left\|right\|escape\|space\|backspace\|hidden` | 実際のキーと同じ処理を通す。`space`はQuick Lookの出し入れ、`hidden`は⌘⇧.と同じ |
| `--search` | 虫眼鏡・⌘Fと同じ。検索欄を出していなければ、今いる場所を範囲にして出し、出していれば範囲を切り替える |
| `--select <列>,<行>` | クリックと同じ選び方をする。列0が場所の一覧 |
| `--query <文字列>` | 検索欄を出して、語を入れる。結果は別のスレッドで出るので、続けて`--dump`する |
| `--action paste\|open\|copyPath\|reveal\|quickLook` | 選んでいるものに対して行う。実際に貼る・開く |
| `--reload` | 列の中身を読み直す |
| `--appearance light\|dark\|system` | パネルの見た目を切り替える |
| `--dump <json>` | 状態を書き出す。列・選択・検索結果・検索の範囲（`scope`・`localScope`・もう一方の件数の`otherTotal`）・インデックスの件数・権限・ペーストボード・Enterの案内の文言（`pasteHint`）・最後の操作 |
| `--dump-index <txt>` | インデックスに入っているパスをすべて書き出す |
| `--snapshot <png>` | パネルを画像で保存する |

`--show`と`--dump`と`--snapshot`は、フォーカスを取らないので、人が作業中でも使える。

## Enterの案内（ペーストする先）

前面にしたいアプリを`osascript`で前面にしてから`--show`し、`--dump`の`front`と`pasteHint`を見る。`--show`はFilyを前面にしないので、そのアプリがペーストする先のまま残る。見た目は`--snapshot`の画像の下端（2倍の画像なら、上から698pxより下）を切り出して見る。

```sh
osascript -e 'tell application "Finder" to activate'
"$B" --show 300,900 --dump /tmp/fily.json --snapshot /tmp/fily.png   # pasteHintが「Finderにペースト」
```

許可がないときの「コピー」と、前面がFily自身のときの「ペースト」は、`PasteHintTests`で見る。

## 検索の範囲

検証用のホームに差し替えたdev版で、検証フックを順に渡し、`--dump`の`scope`・`resultTotal`・`otherTotal`を見る。列と行の番号は、そのときの`--dump`の`columns`で調べる。

- 「最近」: `--open --search --query png` → `scope`が「最近」。続けて`--search`でホーム全体、もう一度で「最近」に戻る
- 欄が空のときのBackspace: `--query "" --key backspace` → ホーム全体になる。語があるときは変わらない
- フォルダ: 左のダウンロードを選んで（`--select 0,1`）`--search --query downloads` → 0件で、`otherTotal`はダウンロードの下の件数（範囲のフォルダ名には当てない）
- インデックスにないフォルダ: `proj/node_modules/pkg`まで列で入ってから`--search --query pkg` → `pkg`だけが出る（直下だけを絞る）

見た目は`--snapshot`で撮る。⌘FとBackspaceは、`desktop`系のツールの`key`で実際のキーも送る（`BackSpace`）。チップの×と件数の行のクリックは、`desktop`系のツールでは押せず（Filyが前面のアプリにならないため）、プロセスに直接送ったクリックも届かないので、人が確認する。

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

- フルディスクアクセスとアクセシビリティの許可（システム設定のスイッチ）
- MacBookの全画面のアプリでの、掴んで落とす操作の手触り
- 内蔵だけのときと、内蔵 + Studio Displayのときの、パネルの出る位置
- 普段渡しているアプリで、Enterで貼ったものがファイルとして受け取られるか
- かなで変換している途中のEnter・⌃J・⌃Kが、IMEに渡るか
