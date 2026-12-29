# Homebrew の Sigstore アテステーション検証 — 再現実験

Homebrew 7.0.22 が導入した、ボトル（ビルド済みパッケージ）の **Sigstore 来歴証明
（build provenance attestation）検証** を、Linux 実機で動かして検証した記録です。

きっかけは Homebrew 7.0.22 の変更紹介記事（Andrew Nesbitt,
"This Week in Package Management", 2026-12-26）で、ボトルと並べて公開された
Sigstore バンドルで来歴証明を検証し、通ったものだけを展開する仕組みと、
環境変数 `HOMEBREW_VERIFY_ATTESTATIONS` で有効化できることが紹介されていたためです。

## 結論サマリー

- `brew verify hello` で、hello 2.12.3 の x86_64_linux ボトルについて
  **「has a valid attestation」** を確認しました。
- `HOMEBREW_VERIFY_ATTESTATIONS=1 brew install hello` で、検証を有効にした
  インストールが正常に完了しました（検証はダウンロードキューの `:verifying`
  フェーズで pour の前に実行されます）。
- 検証器レベルの負例テスト（インストーラと同じ入口関数を使用）では、
  **改竄した署名・改竄した in-toto ペイロード・誤ったボトルダイジェスト・
  誤った署名リポジトリポリシー・バンドル欠落** のすべてが正しく拒否されました。
- 検証は **完全オフライン** で動作します。Homebrew 7.0.22 は Sigstore 検証を
  純 Ruby + OpenSSL の自前実装（`Library/Homebrew/attestation/verifier.rb`）で
  行い、信頼ルートはソースにピン留めされた `attestation/trusted_root.json` を
  使います。`gh` CLI・GitHub トークン・アテステーション API へのリクエストは
  不要です。
- 7.0.22 時点で検証は **オプトイン**（`HOMEBREW_VERIFY_ATTESTATIONS`）であり、
  `HOMEBREW_NO_VERIFY_ATTESTATIONS` が常に優先するオプトアウトとして用意
  されています。

## 環境

| 項目 | 値 |
|---|---|
| OS | Ubuntu 24.04.5 LTS (x86_64) |
| Homebrew | 7.0.22（タグ 7.0.22 / commit `32a8866f741cf6a8768c5ce368005f2c52a9b1f0`） |
| Homebrew Ruby | Portable Ruby 4.0.10 |
| 検証対象 | hello 2.12.3 `x86_64_linux` ボトル |

## 再現手順

```bash
# 1. Homebrew 7.0.22 のセットアップ（Portable Ruby 含む）
scripts/setup-homebrew-7.0.22.sh

# 2. ボトルをインストールせずにアテステーションだけを検証
HOMEBREW_DEVELOPER=1 brew verify hello
# => hello--2.12.3.x86_64_linux.bottle.1.tar.gz has a valid attestation

# 3. 検証を有効にしてインストール
HOMEBREW_VERIFY_ATTESTATIONS=1 brew install hello

# 4. 検証器レベルの正例・負例テスト（CASE1〜CASE6）
brew ruby scripts/attestation_verifier_test.rb
```

実行ログの抜粋は [repro-output.txt](repro-output.txt)、詳細な分析は
[REPORT.md](REPORT.md) にあります。

## 注意（実験環境の制約）

- この VM では ghcr.io の blob ダウンロードが応答なしで滞留したため
  （`curl: (52) Empty reply from server`）、GHCR オブジェクトの輸送には
  公開ミラー（ghcr.nju.edu.cn、`HOMEBREW_ARTIFACT_DOMAIN`）を使いました。
  完全性の錨（formula の SHA-256、マニフェストのダイジェスト、Homebrew に
  ピン留めされた Sigstore 信頼ルート）は輸送経路に依存しません。詳細は
  REPORT.md の「環境上の問題と対処」を参照してください。
- 改竄したバンドルを **インストール経路** に流し込んで pour が中断される
  ところまでは再現していません（マニフェストがダイジェストで取得・
  キャッシュされ、改竄はアテステーション検証より前に弾かれる設計のため）。
  中断動作はソースで確認し、検証器の拒否は同一入口関数で再現しました。
