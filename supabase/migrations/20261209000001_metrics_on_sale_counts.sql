-- =====================================================================
-- 北極星(段階1)の分母:販売中の商品の数(手で入れる)
-- 実行方法:Supabase の SQL Editor に貼って Run(1回だけ)
--
-- なぜ手で入れるか(decision-log 2026-12-09)
--   販売名は、ツールに登録した処方にしかつけられない。
--   販売名のある処方だけで割ると、まだ登録していない商品が分母に入らず、
--   「3処方だけ登録して 3/3 = 100%」のように見えてしまう。
--
-- 使い方
--   - 販売中の商品の数が変わったら(新しい商品・販売終了)、その日付で1行足す(上書きしない)
--   - 「今の数」= 今日以前でいちばん新しい行
--   - 例:insert into metrics.on_sale_counts (counted_on, product_count, memo)
--         values ('2027-01-15', 13, '新しいピローミストを販売開始');
-- =====================================================================

create table metrics.on_sale_counts (
  counted_on     date primary key,                  -- この数になった日
  product_count  int  not null check (product_count >= 0),  -- 販売中の商品の数(ピローミスト=11B のみ。MVP の範囲)
  memo           text,                              -- 数が変わった理由
  created_at     timestamptz not null default now()
);

-- 権限:metrics はアプリの API には出していない。入れるのはひろみ(SQL Editor)だけ。
-- 決めごと(新しい表には RLS を付ける)に合わせて RLS をオンにする(ルールは作らない=作った人以外は行を読めない)。
-- 指標は「作った人の権限で動く関数」から読むので、Looker Studio の集計には影響しない。
alter table metrics.on_sale_counts enable row level security;

-- 最初の数:事前検証のときの、販売中のピローミスト 12(09・05)
insert into metrics.on_sale_counts (counted_on, product_count, memo)
values ('2026-11-06', 12, '事前検証のときの販売中のピローミスト(09 のベースライン B3)');
