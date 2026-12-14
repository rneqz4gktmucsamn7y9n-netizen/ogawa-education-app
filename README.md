# 小川商店 教育アプリ

## 画面

- `index.html`: 既存のアルバイト名簿・評価管理
- `employees.html`: 既存の社員名簿・評価管理
- `parttime/index.html`: アルバイト本人の学習・習得申請・レシピ
- `training/index.html`: 管理者・店長・育成担当の教育管理、判定、登録QR

新アプリの利用前に `database/learner-app.sql` をSupabase SQL Editorで実行します。詳細は [導入手順](docs/learner-rollout.md) と [変更記録](docs/learner-changelog.md) を参照してください。

既存の名簿・評価配列・既存メンバーは保持します。新しいアルバイトは旧社員編集権限を取得しません。担当店舗・指導者権限は管理者が設定します。既存名簿との結合は、管理者が本人確認後に明示的に行います。

会話で確定したドリンク17種類と教育・提供ルールを取り込みました。追加の `database/drink-training.sql` の実行が必要です。[追加手順](docs/drink-training-rollout.md) と [原文の整理](docs/drink-rules-source.md) を参照してください。生ビール・ハイボール・チューハイ・ソフトドリンクの詳細は確認待ちです。商品写真は未登録です。推測の分量・加熱設定は登録していません。料理・仕込み・盛り付けの登録形式も用意しています。

`database/open-registration.sql` や `approval-setup.sql` は旧手順の履歴です。本人用アプリを導入した後に旧自動editor付与の設定へ戻さないでください。

退職した社員の完全削除は追加の `database/delete-employee.sql` が必要です。[設定と操作手順](database/delete-employee.md) を参照してください。

指導者によるドリンクの一発合格は `database/drink-direct-pass.sql` を追加実行します。[設定と操作手順](docs/drink-direct-pass.md) を参照してください。

## テスト

- `tests/learner-security.cjs`: PGlite（PostgreSQL）を使ったRLS・登録・判定・移行・既存データ保持テスト
- `tests/drink-security.cjs`: 実技＋営業中3回連続・再確認・再教育・店舗設定承認・既存データ保持のPostgreSQLテスト
- `tests/drink-browser.cjs`: ドリンクの確認記録・判定・教育予定・店舗設定・本人表示のスマホ操作テスト
- `tests/learner-browser.cjs`: PlaywrightとモックAPIによるスマホ幅の操作テスト
- `tests/delete-employee-security.cjs`: 社員削除の管理者権限・対象確認・アカウント保護・ロールバックのPostgreSQLテスト
- `tests/delete-employee-browser.cjs`: 社員ページの削除操作と権限・エラー表示のスマホ操作テスト
- `tests/delete-part-time.test.cjs`: 既存の管理者限定完全削除機能のテスト

公開コードにはPublishable keyのみを使います。Secret key・service_role keyはブラウザへ配置しません。
