# tiny-win32-zig

[English](README.md)

![QRコード作成](docs/demo.gif)

Zig と Win32 API だけで書いた Windows ソフト 16 本です。全部で 2.2 MB、1 本あたり 73〜218 KB。libc も GUI ツールキットも外部パッケージも使っていません。Win32 の宣言も自前です。

中身は Excel、PDF、ファイル名の変更、QR コード、画面キャプチャなど、事務仕事で使う道具です。見た目はわざと Windows XP のころのフリーソフトに寄せています。

自分でビルドする場合 (Zig 0.17.1。Linux や macOS からでも作れます):

```
git clone https://github.com/csrich010-ux/tiny-win32-zig
cd tiny-win32-zig
zig build
```

zig-out/ja と zig-out/en にできます。使うだけなら下の zip で足ります。

![画面](docs/screenshots-ja.png)

## ダウンロード

| | x64 | ARM64 |
|---|---|---|
| 日本語版 | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-ja-x64.zip) | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-ja-arm64.zip) |
| 英語版 | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-en-x64.zip) | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-en-arm64.zip) |

ふつうのパソコンは x64 です。ARM64 は、最近の Surface Pro など Snapdragon の機種用です。解凍して、使いたいものを起動するだけです。

変更点は[リリースのページ](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest)にあります。

署名をしていないので、最初に「Windows によって PC が保護されました」と出ることがあります。「詳細情報」→「実行」で起動できます。

Windows 10 / 11（64bit）用です。

## 入っているもの

ファイルの整理

- ファイル名一括変更: 置き換え、日付、連番。元に戻せます
- ファイル一覧作成: フォルダの中身を Excel や CSV の表に
- 重複ファイル探し: 中身が同じファイルを見つけて、ごみ箱へ
- かんたんバックアップ: 変わったファイルだけコピー。上書き前の版も残します
- 文字まとめて置き換え: たくさんのテキストの同じ言葉を一度に直す

表と記録

- Excel・CSVまとめ: 見出しの名前で列を合わせて 1 つの表に
- 出欠管理ツール: 手持ちの名簿を開いて、さがして、出欠を付ける
- かんたんタイムカード: 出勤と退勤を押すと勤務時間を集計
- 日付計算: 和暦、営業日、年齢、勤続年数
- 定型文とコピー履歴: よく使う文と、前にコピーした文

PDF と画像

- PDF結合・分割ツール
- PDF暗号化ツール: PDF にパスワードをかける（AES 128bit）
- 画像をPDFに
- 画像まとめて縮小
- 画面キャプチャツール
- QRコード作成

ネットには一切つなぎません。設定は exe の隣の ini ファイルに入るので、フォルダごと消せば何も残りません。

## 作り

Zig で約 12,000 行、使っているのは Windows に最初から入っている DLL だけです。書き方の例を探している人は、このあたりを見てください。

- `src/win32.zig`: Win32 の宣言。使うものだけ手で書いています
- `src/app.zig`、`src/ui.zig`: 画面、配置、仮想リスト、裏の処理、DPI、自前で描くボタン
- `src/pdf.zig`: PDF の読み書きと AES での暗号化
- `src/book.zig`、`src/zip.zig`、`src/inflate.zig`: xlsx をそのまま書き換える部分。zip と DEFLATE も自前です
- `src/qrcode.zig`: QR コードの生成
- `src/lang.zig`: コンパイル時の翻訳。`@hasDecl` と `@field` で引くので、使わない言語は exe に入らず、訳が抜けているとコンパイルが止まります
- `build.zig`: アイコンとバージョン情報付きの exe 32 個を、どの OS からでも作れます

AES、MD5、SHA-256 の計算は Zig の標準ライブラリです。

同じ小さなソフトを Zig・Rust・Go・Python で作った結果（57 KB、254 KB、1.7 MB、10.3 MB）と、Zig でつらかった点は [ZIG.ja.md](ZIG.ja.md) に書きました。

## できないこと

- 古い `.xls`、パスワード付きの Excel、iPhone の HEIC は開けません。
- PDF を結合・分割すると、しおりと入力フォームは消えます。
- 動作確認は今のところ Wine が中心です。CI では x64 と ARM64 の Windows で全部起動していますが、いろいろな実機では試せていません。おかしな所があれば Issue で教えてください。名前の変更、置き換え、削除をするものは、最初はコピーしたフォルダで試すのが安全です。

## ビルド

Zig 0.17 だけあれば作れます。Linux や macOS からでも作れます。

```
zig build              # 全部（zig-out/ja と zig-out/en）
zig build -Dtool=qr    # 1 本だけ
zig build -Darm64      # ARM64 の Windows 用
zig build test
```

ソースの文は日本語で、英語は `src/en.zig` にあります。

## ライセンス

[MIT](LICENSE)
