# 引き継ぎメモ

- 更新日:2026-12-21(初版 2026-11-06)
- 対象:次のチャットを始める Claude とひろみ
- 最初に読むもの:`CLAUDE.md` → このメモ → `docs/decision-log.md`(新しい順)→ `docs/07_mvp-scope.md`

---

## 1. 今どこまで来ているか

| 区切り | 状態 | PR |
|---|---|---|
| 企画フェーズ(docs/01〜10) | ✅ 2026-11-06 | #1 |
| 土台(R18):Next.js+Supabase+Netlify、メール+パスワードのログイン | ✅ | #2 |
| IFRA の取り込みと整形(R7・R8):第51次改正の基準・上限・Annex、例外表6件の決定 | ✅ | #3・#4 |
| 精油の登録と Annex との結びつき(R5・R9):一覧・登録・編集の画面、二重登録の防止 | ✅ | #5 |
| 確認の計算と表示・判断の記録(R10〜R12):処方の登録、SQL のビューでの計算、結果の画面、判断・確認の記録、上部メニュー | ✅(3処方で答え合わせ済み) | #7 |
| R10〜R12 の画面の直し(ひろみが使って気になったところ。中身はまだ聞いていない) | ⬜ 後回し(2026-11-15 決定) | |
| **写真の読み取りと確認画面(R1〜R4)**:写真を上げる → Claude API が下書き → 確認・修正して保存。写真は非公開で残す | ✅ 2026-11-21(3回試して、数字の読み間違い0。読み取り 11〜13秒) | #8 |
| **表記揺れ辞書(R6)**:確認画面の「この書き方を覚える」、辞書の画面(精油 → 書き方の辞書) | ✅ 2026-11-21(2回目の読み取りで自動で結びつくことを確認) | #9 |
| **Evals(R16)**:保存した処方を正解に、アプリの画面で3つのモデルを採点 | ✅ | #10 |
| 計測(R17) | 🔄 Looker Studio の接続 ✅(2026-12-04)/北極星(段階1)をひろみが書き、Looker Studio に表示 ✅(2026-12-16、1/12=8.3%)。②「Annex になし」の精油の判断 ✅(PR #12)/③ 週1回の指標(K3・K4・K5・K9)✅(PR #13)。次は ④ 月1回の自己申告の表と月1回の指標 | (ブランチ `claude/ecstatic-johnson-ln1vri`) |

- 【事実】ひろみが、事前検証の3処方(HOPE・GRACE・INNOCENT)をツールに登録した(P00001〜P00003。2026-11-15)。精油は、販売中のピローミスト12処方に出てくるもの(【推測】30本前後)を順に登録中。
- 【事実】答え合わせの結果:計算は3処方とも手計算と合った。食い違って見えた3つは、計算以外の理由だった(フランキンセンスを sacra で登録/ベルガモットを「原料そのものの基準」に結びつけていなかった/GRACE は事前検証のあとで処方を調整していた)。くわしくは `docs/ax/learning-log.md` の 2026-11-14〜15。
- 確認済みの販売中ピローミスト:3 / 12(事前検証のとき)。ツールでは、3処方を登録したが、判断の記録と販売名はこれから。

## 2. 使っているもの(ツールの地図は `docs/ax/questions-log.md` の先頭)

| もの | 中身 |
|---|---|
| 本番の画面 | https://pole-aroma-work-management.netlify.app(Netlify。`main` をマージすると組み立て直る) |
| 確認版 | PR を作ると Netlify が `deploy-preview-<PR番号>--pole-aroma-work-management.netlify.app` を作る |
| データベース | Supabase(東京)。表は `supabase/migrations/` の SQL を、ひろみが SQL Editor で番号順に実行して作る |
| キー | Netlify の環境変数 `SUPABASE_URL`・`SUPABASE_PUBLISHABLE_KEY`(どちらも秘密ではないが、チャット・リポジトリには書かない)。Claude API のキーはひろみが用意済み(まだどこにも入れていない) |

## 3. データベースの今の形

- IFRA:`ifra_amendments`/`ifra_standards`/`ifra_standard_cas`/`ifra_limits`(18カテゴリ)/`ifra_annex`/`ifra_review_items`(例外表)/`ifra_sum_groups`(柑橘のフロクマリンの足し算グループ)
  - **確認の計算(R10)は、ビュー `ifra_limits_11b_effective`(11B の「使う上限」=Excel の値に例外表の決定を重ねたもの)と `ifra_annex` を使う**
  - 柑橘(IFRA_STD_089)は `effective_kind = 'sum_group'`。グループ `furocoumarin` の8つの精油について「使用量 ÷ 上限」の合計が 100% を超えないかで見る
- 精油:`essential_oils`(名前・学名・種類・抽出部位[配列]・抽出方法・ブランド・メモ・登録の番号)/`oil_annex_links`(一致/近似/なし。Annex の精油は「名前+ISO の区分」で決まる)/`oil_standard_links`(原料そのものの基準)
- 権限:すべての表に RLS と GRANT(ログインした人=ひろみだけ)。**新しい表を作るときは、RLS と GRANT の両方を付ける**(付け忘れで permission denied になったことがある)
- 処方:`products`(ピローミスト=11B)/`formulas`(不変 ID は P+5桁を自動で振る)/`formula_lines`(精油・ノートの数字・試作時の希釈率・グループ)/`formula_sale_names`(販売名の履歴)。保存は関数 `save_formula`(処方と配合行をまとめて入れる)
- 確認の計算(ビューを順に重ねている):`formula_line_concentrations` → `formula_oil_concentrations` → `formula_check_contributions` → `formula_check_items`(基準ごとの合計と段階)→ `formula_check_board`(最新の判断を重ねたもの。画面はこれを読む)。一覧用は `formula_status`
  - Annex は、同じ行が2回入っている精油があるので、`ifra_annex_constituents`(1行にまとめたもの)を使う
- 判断と確認の記録:`formula_judgments`(足していくだけ。最新の1件を使う。画面の選択肢は「意図して超える」「処方を変える」の2つ)/`formula_checks`・`formula_check_results`(そのときの結果の写し。**判断を記録するたびに自動で保存する**。関数 `record_formula_check`)
  - 判断したあとで上限との比が上がった・段階が変わった対象は、もう一度「判断がいるもの」に出る(ひろみ「必ず入れてほしい」)
- 写真の読み取り:`formula_readings`(写真の場所・状態・AI の下書き `draft`・人が保存した配合行 `final_lines`・モデル・指示文の版・時間・トークン数)。写真は Storage の非公開の置き場所 `note-photos`(見るときは期限つきの URL を作る)
  - 写真を上げた時刻(`created_at`)と保存した時刻(`saved_at`)があるので、記録にかかった時間(R17)を出せる
- 表記揺れ辞書:`oil_aliases`(ならした書き方 `alias_key` → 精油。「毎回選ぶ」・使った回数)。保存のときに関数 `remember_oil_aliases` でまとめて覚える
- Evals:`eval_runs`(採点1回=モデル×指示文の版×思考の深さ)/`eval_results`(写真1枚ごとの採点と行ごとの見比べ)/ビュー `eval_run_summary`(一致率・1枚の時間・費用)。正解から外す印は `formula_readings.eval_excluded`
- まだ表がないもの:作業時間の記録(R17)
- 指標(R17):置き場所(スキーマ)`metrics`。Looker Studio は見るだけのユーザー `looker_reader` でつなぐ(`metrics` の中だけ見える。元の表は見えない)。`migrations/20261204000001_metrics_reader.sql`(ひろみが Run 済み)
  - **`metrics` のビューは、「作った人の権限で動く関数」(security definer)で集計し、ビューはその関数を呼ぶだけにする。`looker_reader` に関数の EXECUTE も付ける**。今のビュー(`formula_status` など)は「実行した人の権限で読む」作りなので、直接使うと permission denied になる(手元で確認。decision-log 2026-12-04)

## 4. 次にやること

### 計測(R17)(2026-12-04〜。進める順番は decision-log 2026-12-04)
- ✅ Looker Studio の接続(`docs/notes/2026-12-04_looker-studio-connection.md`。つまずき3つは手順書の 7)。`metrics.connection_test` の数がアプリと一致した
- ✅ ① **北極星(段階1)の SQL を、ひろみが書いた**(2026-12-09)。`migrations/20261209000002_metrics_north_star.sql`(関数 `metrics.north_star_stage1_calc()`+ビュー `metrics.north_star_stage1`。Claude が足したのは「確認の結果が1行もない処方は数えない」「0で割らない」の2か所)。ひろみが Run し、Looker Studio(SSL あり)で 1/12=8.3% を確認(2026-12-16)
  - 確認を終えた = 最新の改正で `formula_check_board` の判断待ち(undecided・changed・hold)も、直すもの(`fix`=未確認・本文の確認が必要)も0件の処方
  - 分母は「販売中の商品の数」を手で入れる表 `metrics.on_sale_counts`(decision-log 2026-12-09。`migrations/20261209000001_metrics_on_sale_counts.sql`)
  - 2026-12-04 の時点:本文の確認が必要 0件(5処方とも)/未確認 P00003・P00005 に1件ずつ/判断待ち P00005 に3件
- ✅ ② 「Annex になし」の精油に、精油ごとの判断(理由は必須・資料は任意)。`migrations/20261216000001_annex_none_decision.sql`(ひろみが Run 済み)。「本文の確認が必要」のボタンは作らない(例外表で決める。decision-log 2026-12-16)
  - 試していて、「Annex になし」と記録していたサイプレス・ライムが Annex に載っていたと分かり、結びつけ直した(サイプレス=Cypress oil E2.12、ライム=Lime oil, expressed G2.5+原料そのものの基準)。判断と記録の欄に「英語の名前でも探しましたか?」の注意を出した
  - 判断の機能は、実際の画面ではまだ動かしていない(手元の PostgreSQL では確認済み)。本当に「Annex になし」の精油が出たときに確かめる
- ✅ ③ 週1回の指標(K3・K4・K5・K9)(PR #13。数え方は `docs/notes/2026-12-16_r17-metrics-design.md`、決定は decision-log 2026-12-16)
  - `migrations/20261216000002_metrics_weekly.sql` と `20261216000003_metrics_weekly_fix.sql`(ひろみが両方 Run 済み)。ビューは `metrics.reading_checks`(読み取りごと)・`metrics.weekly_readings`(週ごと)・`metrics.ai_error_free_streak`(K4)
  - アプリは保存のときに、行ごとの「最初に入れておいた数字・グループ」(`initial_amount`・`initial_group`)も `final_lines` に残す(2026-12-16 から)
  - 辞書より前(2026-11-21 10:33 より前)の保存は「最初に選んでおいた精油」の記録がないので、書き方の違いと K5 の分母から外す。2026-12-16 の時点の値:読み取り2回・8行・AI の読み間違い0・K4=2・書き方の違いと K5 は空欄(分からない)
  - **まだ確かめていないこと**:新しい保存で、数字を変えた行が `n_ai_error` に数えられるか(手元の PostgreSQL では確認済み)。本番で写真を1枚読み取り、1行の数字を変えて保存 → `select * from metrics.reading_checks order by saved_at;` のいちばん下の行で `n_ai_error` が1以上、`n_dict_base` が写真から読んだ行の数と同じになるか
  - 2026-12-21:Claude API のキーが期限切れで読み取りができなかった。ひろみが Claude Console で新しいキーを作り、Netlify の `ANTHROPIC_API_KEY`(すべての場面)を入れ替えて、Retry deploy する(途中)
  - Looker Studio の週1回のページはまだ(手順書の「10. 週1回のページ」)
- ④ 次の区切り:月1回の自己申告の表(完成した処方の数・そのうち販売用・満足度・ひと言)→ K1・北極星の段階2・K10、月1回の指標(K6・K7)、K2・K8、Looker Studio の月1回のページ(設計メモの「3. 月ごとの自己申告の表(案)」から始める)

### 写真の読み取り(R1〜R4)(#8 で取り込み済み。メモとして残す)
- ひろみの作業:① Netlify の環境変数に `ANTHROPIC_API_KEY` を入れる(値はチャットに書かない)② SQL Editor で `supabase/migrations/20261115000001_formula_readings.sql` を Run ③ 確認版で、ノートの写真を上げて読み取り → 確認・修正 → 保存
- 気をつけること:Netlify のサーバーの処理には待ち時間の上限がある(【要確認】秒数は未確認)。読み取りが途中で止まったら、確認画面の「同じ写真で読み直す」で再実行できる。止まることが多ければ、モデル・思考の深さ(環境変数 `CLAUDE_MODEL`・`CLAUDE_EFFORT`)か、処理の仕組みを見直す
- 画面:処方の一覧の「写真から登録」→ `/formulas/readings`(上げる・一覧)→ `/formulas/readings/<番号>`(写真と下書きを見比べて直す)
- Netlify の環境変数:`ANTHROPIC_API_KEY`(Secret・すべての deploy context に同じ値)。ひろみが 2026-11-21 に設定
- 試して分かったこと:ひろみはノートに英語で書き、精油はカタカナで登録している → 名前は全部「不明」になる。グループはかっこの左に英語(top・middle・base)で書く(指示文 2026-11-21.1 で対応)
- 計測(R17)の注意:「直した行」は ① AI の読み間違い と ② 書き方の違い(辞書で減る)を分けて数える(learning-log 2026-11-21)

### Evals(R16)(#10 で取り込み済み)
- ひろみの作業:SQL Editor で `supabase/migrations/20261121000002_evals.sql` を Run → 確認版の「読み取りの精度(Evals)」で、正解に使う写真を確かめ(調整した処方は外す)→ 3つのモデルで採点
- モデルを選ぶ条件:今より 0.5秒以上遅くなるモデルは選ばない。精度が同じなら安いほう。ふだんのモデルは Netlify の環境変数 `CLAUDE_MODEL` で変える
- 1回目(2026-12-04、写真2枚):Opus 87.5%・8.2秒・5.8円/Sonnet 75.0%・5.0秒・2.5円/Haiku 75.0%・5.9秒・1円未満。差は1行ぶんで判断できず、**Opus のまま**。写真からの処方が10枚くらいたまったら、本番の /evals で採点し直して決める(decision-log 2026-12-04)

### 表記揺れ辞書(R6)(#9 で取り込み済み)
- ひろみの作業:SQL Editor で `supabase/migrations/20261121000001_oil_aliases.sql` を Run → 確認版で写真を読み取り、精油を選んで保存 → 同じ書き方のページをもう一度読み取って、自動で結びつくかを見る
- 確認画面で選んだ精油を「この書き方を覚える」(最初からオン)で辞書に入れ、次から自動で結びつける。「マジョラム」のような曖昧な書き方は「毎回選ぶ」にできる。間違えて覚えた書き方は一覧から消せる・直せる(07 の決定)
- ひろみは英語で書くので、最初の数回で辞書がそろう見込み【推測】

### R10〜R12 の画面の直し(後回し)
- ひろみ「上限の設定確認UIを丁寧に修正する必要がありそう」「もっと細かいことを言うといろいろある」。**中身はまだ聞いていない。まず箇条書きで聞き、直す順番を一緒に決める**
- ひろみの方針:「まずはさわれるものとして作りきってしまいたい」(2026-11-15)。細かい直しに時間をかけすぎず、次の区切り(写真の読み取り)に進めるようにする
- ひろみがまだ試していないもの:販売名をつける、判断の記録(#7 を取り込む前に試す予定だった。済んだかを最初に確かめる)
- 判断の流れは 2026-11-15 に整理した(decision-log)。きっかけは、ひろみがボタンを取り違えたこと。北極星の数え方(確認済み=判断待ち0件・未確認の精油なし)は、計測(R17)のときに確定する

### 精油と IFRA の結びつけ(運用で気をつけること)
- 精油の画面の結びつけは2つ:① Annex(成分の量)と、②「原料そのものの基準」(精油そのものの上限)。**②がある精油は33ほど**。一覧は `docs/notes/2026-11-15_ifra-natural-material-standards.md`
- ②を結びつけ忘れると、黄が出ないまま問題なしに見える。当面は、精油を登録したら `supabase/checks/oil_standard_candidates.sql` を Run して「★まだ」がないかを見る(2026-11-15 決定。仕組みを入れるかは、精油の登録が一段落したら見直す)
- 学名も ISO の区分も同じで、名前だけが違う精油がある(芳樟とクスノキ、マンダリンとタンジェリン)。選ぶ画面に、精油の CAS 番号と RIFM の番号を出している


## 5. まだ決まっていない・残っていること

- 例外表の Annex の2件(`0..3` の値=Cassia bark oil × Cinnamic alcohol、Benzyl trans-cinnamate の結びつき)は pending。ひろみの精油に関係するかを見て決める(関係する精油を処方で使うと、結果に「確認が必要」と出る)
- 実装の中で Claude が置いた前提(`docs/decision-log.md` 2026-11-14 の表の10件)。赤の範囲(#1)はひろみが決定。残りは、使ってみて違和感があれば変える
- カモミール・ローマンは Annex が「未設定」のまま(事前検証では Annex に載っていないと分かっている。「Annex になし」として記録するとよい)
- ルームミスト・インヘラーの IFRA カテゴリ(MVP は 11B のみ)
- リポジトリを公開するかと、公開版の整え方(商品名、IFRA のデータの扱い)
- パスワードの再設定の画面はない(忘れたら Supabase でユーザーを作り直す。復習リスト Q28)

## 6. 進め方の約束(このチャットで決まったこと)

- 区切りごとに PR を作り(最初は下書き)、ひろみが確認版で動かして確かめてからマージ。Claude は PR を見張る
- SQL はひろみが SQL Editor で実行する。確認用の SQL(期待する値つき)も一緒に用意する
- 返事がほしい質問は、メッセージの最後に「▶ お返事がほしいこと」としてまとめる(ひろみは読み飛ばしやすいと自覚している)
- ひろみの質問と迷いは `docs/ax/questions-log.md` に記録(復習用)。節目は `docs/ax/learning-log.md`、決定は `docs/decision-log.md`
- 確認は「実際に使う人(ログインした人)の立場」で行う
- Claude の手元には Supabase がないので、画面を実際のデータベースにつないで動かす確認は、ひろみが確認版で行う。SQL は、手元の PostgreSQL に `supabase/` の migrations と seed を入れて試せる(IFRA のデータはリポジトリにある)
- 画面の写しを送るときは、配合が写らない部分(「確認の結果」など)だけにする。ドキュメントには配合を書かない

## 7. このリポジトリにないもの

- 処方の配合・精油の登録データ(データベースにだけ置く)
- IFRA の Excel と基準の PDF(ひろみがダウンロードした。取り直す場所は `docs/notes/2026-11-05_ifra-official-sources.md`)
- ノート写真(ひろみの Google ドライブ)
