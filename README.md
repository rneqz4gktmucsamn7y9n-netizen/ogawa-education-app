# 小川商店 教育アプリ

## 画面

- `index.html`: 既存のアルバイト名簿・評価管理
- `employees.html`: 既存の社員名簿・評価管理
- `parttime/index.html`: アルバイト本人の学習・習得申請・レシピ
- `training/index.html`: 管理者・店長・育成担当の教育管理、判定、登録QR

新アプリの利用前に `database/learner-app.sql` をSupabase SQL Editorで実行します。詳細は [導入手順](docs/learner-rollout.md) と [変更記録](docs/learner-changelog.md) を参照してください。

既存の名簿・評価配列・既存メンバーは保持します。新しいアルバイトは旧社員編集権限を取得しません。担当店舗・指導者権限は管理者が設定します。既存名簿との結合は、管理者が本人確認後に明示的に行います。

レシピExcel2点は未受領のため、実際のレシピ内容・写真は未取り込みです。推測の分量や手順は登録していません。料理・仕込み・盛り付けの登録形式も用意しています。

`database/open-registration.sql` や `approval-setup.sql` は旧手順の履歴です。本人用アプリを導入した後に旧自動editor付与の設定へ戻さないでください。

## テスト

- `tests/learner-security.cjs`: PGlite（PostgreSQL）を使ったRLS・登録・判定・移行・既存データ保持テスト
- `tests/learner-browser.cjs`: PlaywrightとモックAPIによるスマホ幅の操作テスト
- `tests/delete-part-time.test.cjs`: 既存の管理者限定完全削除機能のテスト

公開コードにはPublishable keyのみを使います。Secret key・service_role keyはブラウザへ配置しません。
