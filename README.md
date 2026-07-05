# spinach — 報連相ジェネレーター

頭の中のぐちゃぐちゃな状況をそのまま放り込むと、Ollama が上司にそのまま送れる報告文（結論ファースト）に整形する Mac アプリ。

## 必要なもの

- macOS 14+ / Swift 6
- Ollama が起動していること（`ollama serve`）、モデルが1つ以上 pull 済みであること

## 起動

開発中はこれだけ:

```sh
swift run
```

### Dock から起動できるようにする

```sh
./make-app.sh   # dist/spinach.app を生成
open dist/     # Finder が開くので spinach.app を Dock へドラッグ
```

（`dist/spinach.app` を `~/Applications` に移してもよい。コード変更後は `./make-app.sh` を再実行）

アプリアイコンは `AppIcon.icns`（プロジェクト直下）。差し替える場合は元画像から `.iconset` を作り直し、`iconutil -c icns` で `AppIcon.icns` を上書きしてから `./make-app.sh` を再実行する。

## 使い方

1. 左のタブでモードを選ぶ（進捗報告 / 相談・質問 / 仕様確認 / 障害一報）
2. タブの下に「出力の型」が表示されるので、整形前にどんな形で出るかわかる
3. テキストエリアに思いつくままに書いて「整形する」
4. 右に整形結果、「上司に聞かれそうな質問」（最大3つ）、「補足すると良さそうな情報」（AIからの提案、最大3つ）が出る
5. 「コピー」でそのまま Slack へ。「もっと短く」で再生成
6. 入力に含まれない情報は捏造されず `（←要記入）` として残る

## プロンプトの調整

「整形する」ボタン横の歯車アイコンから、LLMに渡すシステムプロンプトを直接編集できる。
`{{MODE}}` `{{TEMPLATE}}` `{{MODE_NOTE}}` `{{Q_SEP}}` `{{S_SEP}}` が生成時に置換される。
編集内容は `~/Library/Application Support/spinach/prompt_template.txt` に保存され、「デフォルトに戻す」でいつでも初期状態に戻せる。

## 履歴

生成結果は `~/Library/Application Support/spinach/history.json` に直近20件自動保存され、右端のサイドバーから閲覧・再コピーできる。
