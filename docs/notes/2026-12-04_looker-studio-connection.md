# Looker Studio と Supabase の接続テスト(R17 の最初の一歩)

- 作成日:2026-12-04
- 目的:指標のビューを書く前に、Looker Studio が Supabase(PostgreSQL)につながるかを確かめる(10 の【要確認】、decision-log 2026-11-06)
- 所要時間の目安【推測】:20〜30分

---

## 0. しくみ(何をつなぐか)

```
Looker Studio ──(見るだけのユーザー looker_reader)──▶ Supabase の「セッションプーラー」──▶ metrics の中のビューだけ
                                                                                     (元の表=配合などは見えない)
```

- 【事実】Supabase の直接の接続先(`db.<番号>.supabase.co`)は IPv6 だけ。IPv4 しか使えない相手からは、**セッションプーラー**(ポート 5432、ユーザー名は `ユーザー名.<プロジェクトの番号>`)を使う(出典:Supabase「Connect to your database」 https://supabase.com/docs/guides/database/connecting-to-postgres 確認日 2026-12-04)
- 【推測】Looker Studio は IPv4 で接続するので、セッションプーラーを使う。
- 【事実】Looker Studio の PostgreSQL コネクタは、ホスト名・ポート・データベース・ユーザー名・パスワードでつなぎ、SSL は「SSL を有効にする」で設定する(出典:Google「PostgreSQL に接続する」 https://docs.cloud.google.com/looker/docs/studio/connect-to-postgresql?hl=ja 確認日 2026-12-04)
- 【推測】`postgres`(何でもできるユーザー)ではなく、専用の **見るだけのユーザー** でつなぐ。Looker Studio にパスワードを預けるので、もし漏れても、集計の結果しか見えず、書きこみもできないようにする。

## 1. SQL を Run する(表を作るのと同じ手順)

1. Supabase の左メニュー **SQL Editor** →「New query」
2. `supabase/migrations/20261204000001_metrics_reader.sql` の中身を貼って **Run**
3. 「Success. No rows returned」が出れば OK

## 2. 確認(SQL Editor で)

```sql
select * from metrics.connection_test;
```

- 期待:1行。`formulas`(処方の数)・`essential_oils`(精油の数)・`readings`(写真の読み取りの数)が、アプリの画面で見える数と同じ

## 3. looker_reader のパスワードを付ける

パスワードは **リポジトリにもチャットにも書かない**。

1. パスワードを作る:20文字以上の、記号を含まないランダムな英数字(パスワード管理アプリなどで作って、そこに保存)
   - 【推測】記号を避けるのは、接続の文字列で記号が別の意味になり、つながらない原因になりやすいため
2. SQL Editor で **新しい query を開いて**、次の1行の `ここにパスワード` を置きかえて Run

   ```sql
   alter role looker_reader with password 'ここにパスワード';
   ```

3. Run したら、**その query を消す**(SQL Editor は書いた SQL を残すので、パスワードが残らないように)

## 4. Supabase で、つなぐ先の情報を見る

1. プロジェクトの画面の上の **「Connect」** を押す
2. 接続の方法を選ぶ欄(プルダウン。最初は「Direct connection」になっている)を開いて、**「Session pooler」** を選ぶ(2026-12-04 追記:欄が並んでいるのではなく、プルダウンで切りかえる形だった)
3. 次の3つを控える
   - **host**:`aws-…pooler.supabase.com` のような名前
   - **port**:`5432`
   - **user**:`postgres.<英数字の番号>` の形 → このうち **`.` より後ろ(プロジェクトの番号)** を使う
4. SSL の証明書をダウンロードする:**Project Settings → Database → SSL Configuration →「Download certificate」**(`prod-ca-2021.crt` のような名前)【要確認】画面の名前は変わっていることがある

## 5. Looker Studio でつなぐ

1. https://lookerstudio.google.com →「作成」→「データソース」→ コネクタの一覧から **「PostgreSQL」**
2. 「基本」の欄に入れる

   | 項目 | 入れるもの |
   |---|---|
   | ホスト名または IP | 4 で控えた host |
   | ポート | `5432` |
   | データベース | `postgres` |
   | ユーザー名 | `looker_reader.<プロジェクトの番号>`(`postgres.` の部分を `looker_reader.` にかえる) |
   | パスワード | 3 で付けたパスワード |

3. **「SSL を有効にする」** にチェック → 「サーバー証明書」に、4 でダウンロードした証明書を選ぶ(クライアント証明書・鍵は空のまま)【要確認】
4. 「認証」を押す
5. 表の一覧の下の **「カスタムクエリ」** を選び、次を入れて「追加」

   ```sql
   select * from metrics.connection_test
   ```

6. 項目(checked_at・formulas・essential_oils・readings)が並べば **接続成功**。「レポートを作成」で、表のグラフに数が出るかも見る

## 6. うまくいかないとき

| 出たもの | 考えられる原因 | 次にやること |
|---|---|---|
| `Tenant or user not found` | ユーザー名の `.<プロジェクトの番号>` が抜けている・違う | 4 の user と見比べる |
| 上を直しても `Tenant or user not found` | 【推測】自分で作ったユーザーが、プーラーに認識されていない(コミュニティで同じ報告がある) | Claude に知らせる。別の方法(Supabase の見るだけ用の既存ユーザー/接続先の変更など)を、トレードオフつきで一緒に考える。**`postgres` でつなぐのは、相談してから** |
| `password authentication failed` | パスワードの打ちまちがい/3 を Run していない | 3 をやり直す |
| タイムアウト・接続できない | Direct connection の host を使っている/Supabase の「Network Restrictions」で外からの接続を止めている | 4 の Session pooler の host か確かめる |
| SSL のエラー | 証明書の選び方 | 一度「SSL を有効にする」を外して試し、結果を Claude に知らせる(外したまま使い続けるかは相談) |
| `permission denied` | 1 の SQL の途中で止まった | 1 をやり直す前に Claude に知らせる |

- 【事実】Looker Studio が動作を確かめている PostgreSQL の版は 9.6〜14(上の Google の資料)。Supabase はもっと新しい版なので、動かない可能性がある【推測】。そのときも Claude に知らせる。

## 7. 1回目の結果(2026-12-04)

- 【事実】接続できた。SSL も有効にできた。
- つまずいたところ(次に同じことをする人のために)
  1. Connect の画面の「Session pooler」は、並んだ欄ではなく **プルダウンで切りかえる** 形だった
  2. SSL の証明書は、拡張子 `.crt` のままでは Looker Studio に上げられなかった。**`.pem` に名前を変えたら上げられた**(中身は同じ)
  3. 「アクセスが拒否されました」のエラーが出た。Looker Studio の文面では理由が分からず、**Supabase の Logs の Pooler の記録** に `password authentication failed for user "postgres"` が残っていた → ユーザー名が Connect の画面の **`postgres.<番号>` のまま** だった。`looker_reader.<番号>` に直してつながった
- 【事実】Pooler の記録が残ったので、自分で作ったユーザーをプーラーが認識しない問題(ネットの報告)は、今回は起きなかった

## 8. 結果を残す

- つながったか/かかった時間/つまずいたところ → `docs/ax/learning-log.md`
- 10 と decision-log 2026-11-06 の【要確認】を「確認済み」にする

## 9. 2つ目からのデータソース(2026-12-16 追記)

- 指標のビューを足すたびに、レポートの「データを追加」→「PostgreSQL」で、**1〜5 と同じ値** を入れる。違うのはカスタムクエリだけ(例:`select * from metrics.north_star_stage1`)
- 【事実】2回目も、ユーザー名でつまずいた(番号だけを入れていた)。**ユーザー名は `looker_reader.` + プロジェクトの番号**。番号は Supabase の URL の `project/` の後ろでも見られる
- 【事実】2026-12-16 の時点で、Looker Studio は「データポータル」という名前に変わっていた(画面のお知らせ)。手順は同じ

## 10. 週1回のページ(K3・K4・K5・K9。2026-12-16 追記)

9 と同じ手順で、カスタムクエリを3つ足す。

| データソース | カスタムクエリ | ページに置くもの |
|---|---|---|
| 週ごと | `select * from metrics.weekly_readings` | 表(週・`ai_error_rate`(K3)・`writing_rate`・`n_readings_over_20pct`・`dictionary_rate`(K5)・`avg_read_sec`・`avg_cost_yen`(K9))。たまってきたら `ai_error_rate` の折れ線 |
| 続いている回数 | `select * from metrics.ai_error_free_streak` | スコアカード(`streak`=K4) |
| 読み取りごと | `select * from metrics.reading_checks` | 表(どの読み取りで直したかを見る) |

- 割合は 0〜1 の数。Looker Studio で項目の型を「パーセント」にすると % で出る
