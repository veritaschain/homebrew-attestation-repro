# REPORT — Homebrew 7.0.22 の Sigstore アテステーション検証 再現実験

実験日: 2026-12-29（JST）
対象: Homebrew 7.0.22（タグ `7.0.22`、commit `32a8866f741cf6a8768c5ce368005f2c52a9b1f0`）
環境: Ubuntu 24.04.5 LTS / x86_64 / Linuxbrew（`/home/linuxbrew/.linuxbrew`）

---

## 1. 目的

Homebrew 7.0.22 は、ボトル（ビルド済みパッケージ）と並べて公開された Sigstore
バンドルで来歴証明を検証し、通ったものだけを展開する。検証は環境変数
`HOMEBREW_VERIFY_ATTESTATIONS` を設定すると有効になる——という紹介記事
（Andrew Nesbitt, "This Week in Package Management", 2026-12-26）の内容を、
実機で再現・裏取りする。

## 2. 仕組み（7.0.22 ソースで確認した事実）

参照したソースは手元の Homebrew 7.0.22 クローン
（`Library/Homebrew/attestation.rb`、`attestation/verifier.rb`、
`utils/attestation.rb`、`formula_installer.rb`、`env_config.rb`、
および内部計画文書 `plans/sigstore-attestations.md`）。

### 2.1 有効化とオプトアウト

- `HOMEBREW_VERIFY_ATTESTATIONS` が **オプトイン**。7.0.22 時点では既定オフ
  （後述の実測でも未設定時は `verify_attestations? => false`）。
- `HOMEBREW_NO_VERIFY_ATTESTATIONS` はオプトアウトで、`env_config.rb` の
  `disabled_by` により VERIFY より優先される（両方設定時は false を実測）。
- 内部計画文書のゴールは「既定で検証」だが、現行状態の記述でも CI と
  `brew test-bot` がオプトインしている段階と明記されている。つまり
  **「オプトイン → CI で先行 → 既定化」という移行の途中**にある。

### 2.2 バンドルの配布経路

- バンドルはボトルの OCI マニフェストの注釈 `sh.brew.attestation` に埋め込まれ、
  ボトルと一緒に GitHub Packages (ghcr.io) から匿名で取得される。別の API を
  叩かない。
- 2026-12-05 以降にアップロードされたボトルは公開時にバンドル付き。それ以前の
  ボトルには Trail of Bits の backfill プロジェクト
  （`trailofbits/homebrew-brew-verify`）によるアテステーションが付き、検証側は
  core のポリシーで失敗した場合に backfill ポリシーでも試す。ただし backfill は
  `BACKFILL_CUTOFF = 2024-03-14` より後の署名を受け付けない（backfill 用署名
  ワークフローが侵害されても新しい偽造を受け付けないための締切）。
- マニフェストはダイジェストで取得され、キャッシュもダイジェスト名で保存・
  再読時に照合される（改竄されたキャッシュは破棄される）。

### 2.3 検証器

- `Homebrew::Attestation::Verifier` は **純 Ruby + OpenSSL のオフライン検証器**。
  旧来の vendored Sigstore 依存は削除され、信頼ルートは
  `Library/Homebrew/attestation/trusted_root.json` にピン留め（TUF リポジトリと
  日次で照合するワークフローが別途ある）。
- 検証内容: Sigstore バンドル v0.3（Rekor v1 の DSSE エントリ、inclusion proof /
  checkpoint）の検証、Fulcio 証明書チェーンと証明書拡張に埋め込まれた
  GitHub Actions OIDC クレームの確認、in-toto ステートメント
  （predicate `https://slsa.dev/provenance/v1`）の subject がボトルの
  ファイル名と formula の SHA-256 に一致することの確認。
- **信頼ポリシーはコードとして固定**されている: 署名リポジトリ
  （`Homebrew/homebrew-core`）の許可ワークフロー・ref、GitHub-hosted ランナー
  であること、リポジトリ ID / オーナー ID が期待値であること。

### 2.4 インストーラとの統合

- `formula_installer.rb` の `verify_bottle_attestation?` が
  `EnvConfig.verify_attestations?` を見て、ダウンロードキューに
  `check_attestation:` 付きでボトルを積む。検証は `:verifying` フェーズとして
  マニフェストとボトルの両方が揃った時点で走り、**ステージング（pour）は
  それを待つ**。
- 失敗時は `Utils::Attestation.check_attestation` が
  `CannotInstallFormulaError` に変換し、インストールを中断する。メッセージには
  理由、`brew update` の案内、報告先、そしてオプトアウト方法
  （`HOMEBREW_NO_VERIFY_ATTESTATIONS=1`）までが含まれる。
- アテステーション欠落（`MissingAttestationError`）は、`Attestation.required?`
  が真のプラットフォーム（macOS 以外のタグ＝Linux を含む、および
  portable-ruby）では致命的。それ以外の tap のボトル
  （`UnsupportedTapError`）は検証対象外として素通りする。
- 開発者コマンド `brew verify <formula>` はボトル本体をダウンロードせずに、
  マニフェストだけを取得して同じ検証を行う。

## 3. 実験結果

### 3.1 `brew verify hello`（正例）

```
✔︎ Bottle Manifest hello (2.12.3)
==> hello--2.12.3.x86_64_linux.bottle.1.tar.gz has a valid attestation
```

hello 2.12.3 の x86_64_linux ボトルについて、公開バンドルによる来歴証明が
有効であることを確認した。

### 3.2 バンドルの中身

hello のマニフェスト注釈から取り出したバンドル:

- 形式: `application/vnd.dev.sigstore.bundle.v0.3+json`、17,407 バイト
- **1 つのバンドルに 35 件の subject**（7 フォーミュラ: hello, gmp, json-c,
  libtiff, lz4, pyenv, tmux の各プラットフォーム分）。公開ジョブがビルドした
  ボトル群をまとめて `actions/attest` で証明したもの。
- predicate: `https://slsa.dev/provenance/v1`（SLSA Provenance）
- builder: `Homebrew/homebrew-core` の `.github/workflows/publish-commit-bottles.yml`
  （ref `refs/heads/main`）
- 当該ボトルの subject: `hello--2.12.3.x86_64_linux.bottle.1.tar.gz` /
  sha256 `ab40f4006173c63e0d138bdd2b6634ee467f4685c2b130a3edaa712bfee0809a`
  —— 実ファイルの SHA-256 および formula のチェックサムと一致。
- Rekor 統合時刻: 2026-09-02T14:33:41Z（バンドル内の検証結果より）

### 3.3 検証有効化インストール（正例）

`HOMEBREW_VERIFY_ATTESTATIONS=1 brew install hello` は正常完了し、`hello`
バイナリが動作した。成功経路では検証自体は静か（`quiet: true`）だが、
`--verbose` ログの比較では、検証有効時に pour の前段でマニフェストの
再読み・照合が追加で走ることが観察できた（検証フェーズがマニフェストから
バンドルを取り出すため）。検証なしインストールも当然ながら成功する
（差が出るのは失敗時）。

### 3.4 検証器レベルの正例・負例（インストーラと同一の入口関数）

`scripts/attestation_verifier_test.rb` を `brew ruby` で実行。
`Homebrew::Attestation.check_formula_attestation` /
`verify_bottle_bundles` はインストーラが使うそのものの関数である。

| ケース | 内容 | 結果 |
|---|---|---|
| CASE1 | 正規バンドル（インストーラ入口 `check_formula_attestation`） | **PASS**（Rekor 統合時刻と subject を取得） |
| CASE2 | DSSE 署名を 1 文字改竄 | REJECTED — `invalid DSSE signature` |
| CASE3 | ボトルダイジェストを誤値に差し替え | REJECTED — `None of in-toto subjects matches artifact` |
| CASE4 | 署名リポジトリポリシーを `Homebrew/homebrew-cask` に差し替え | REJECTED — `no trust policy for Homebrew/homebrew-cask` |
| CASE5 | バンドル欠落（空リスト） | REJECTED — `no attestation bundle` |
| CASE6 | in-toto ペイロード（subject 名）を改竄 | REJECTED — `invalid DSSE signature` |

### 3.5 環境変数の意味論（実測）

`brew ruby` で `Homebrew::EnvConfig.verify_attestations?` を確認:

| 設定 | 値 |
|---|---|
| `HOMEBREW_VERIFY_ATTESTATIONS=1` | true |
| 未設定 | false |
| 両方設定 | false（NO_VERIFY が優先） |
| `HOMEBREW_NO_VERIFY_ATTESTATIONS=1` | false |

## 4. 環境上の問題と対処（ブートストラップ）

この VM では ghcr.io の **blob ダウンロードだけが滞留**した（トークン取得と
github.com は正常。brew 自身の取得は進捗後に `curl: (52) Empty reply from
server` で失敗し、直接の curl でも 90 秒で 0 バイト）。これは前任の試行でも
同じ場所で失敗していたもので、Homebrew 側の問題ではない。

対処として Portable Ruby の tarball を公開 GHCR ミラー（ghcr.nju.edu.cn）から
取得し、**Homebrew のソースにピン留めされた SHA-256
（`de39ccc6…`、`vendor/portable-ruby-x86_64-linux` 記載）と一致**することを
確認したうえで Homebrew のダウンロードキャッシュへ配置し、
`brew vendor-install ruby` 自身にチェックサム検証と pour を行わせた。
ボトル／マニフェストの取得にも `HOMEBREW_ARTIFACT_DOMAIN` で同じミラーを
輸送に使ったが、完全性の錨（formula の SHA-256、マニフェストのダイジェスト、
ピン留めされた Sigstore 信頼ルート）は輸送経路から独立している。

## 5. 未実施・未確認

- **インストール経路での中断の再現は未実施。** 改竄バンドルを流し込んでも、
  マニフェストがダイジェスト取得・ダイジェスト名キャッシュで保護されている
  ため、アテステーション検証に到達する前に弾かれる（これは設計どおりの
  多層防御）。悪意あるレジストリの用意は本実験の範囲外とした。中断動作
  （`CannotInstallFormulaError`）はソースで確認し、拒否そのものは検証器
  レベルで同一入口関数により再現した（3.4）。
- macOS ボトルの検証は未実施（Linux VM のため）。対象は x86_64_linux のみ。
- backfill（Trail of Bits）側のアテステーションで検証が通るケースは未実施
  （現行ボトルは core ポリシーで検証が通ったため、backfill 経路は踏んでいない）。
- 検証の性能計測（インストール時間への影響）は未実施。

## 6. VAP / Sigstore 文脈での所見

- **「検証を通ったものだけを展開する」が、大規模な実運用のパッケージ
  マネージャに入った。** しかも検証は外部ツール（`gh`）やオンライン API に
  依存せず、ピン留めした信頼ルートによるオフライン検証である。配布物の
  検証を「現場のツールが、ネットワークなしで、完結させる」設計は、
  VAP が透明性サービスの接続面を考えるときの参照例になる。
- **バンドルは成果物と一緒に運ばれる。** OCI マニフェストの注釈に載せて
  レジストリから匿名取得する方式は、「証明を別途問い合わせる」のではなく
  「成果物のメタデータとして同梱する」モデルであり、検証側の可用性が
  レジストリの可用性と一致する。
- **ポリシーはコードで固定し、失敗時の UX まで設計されている。**
  許可ワークフロー・ref・ランナー種別・リポジトリ ID までを検証条件に含め、
  失敗メッセージには理由・更新案内・報告先・明示的なオプトアウトが揃う。
  導入はオプトイン → CI 先行 → 既定化の段階設計で、逃げ道
  （`HOMEBREW_NO_VERIFY_ATTESTATIONS`）を最初から文書化している。
  検証を「既定で必須」にする移行の進め方として実践的な前例である。
- **複数 subject バンドルによるコスト償却**（計画文書の計測では追加 subject
  あたり約 200 バイト）も、バッチ公開する配布基盤では参考になる。
