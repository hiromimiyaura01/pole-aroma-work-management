-- =====================================================================
-- 北極星(段階1):販売中の商品のうち、安全面の確認を終えた割合(09)
-- 実行方法:Supabase の SQL Editor に貼って Run(1回だけ)
--
-- 中の SQL は、ひろみが SQL Editor で書いて答え合わせしたもの(2026-12-09。1 / 12 = 8.3%)。
-- Claude は、Looker Studio から見られるように「関数」と「ビュー」の形に包んだだけ。
--   変えたところは【Claude が足した】の2か所
--
-- 数え方(decision-log 2026-12-04・12-09)
--   分子:今販売中の処方のうち、最新の改正の確認で「片付いていないもの」が0件の処方
--         片付いていないもの = 判断待ち(undecided・changed・hold)+ 直すもの(fix=未確認の精油・本文の確認が必要)
--   分母:metrics.on_sale_counts に手で入れた、販売中の商品の数(今日以前でいちばん新しい行)
--
-- なぜ関数に包むか(decision-log 2026-12-04 の前提 1)
--   formula_check_board などは「実行した人の権限で読む」ビュー。Looker Studio の見るだけのユーザーが
--   直接読むと permission denied になる。関数を「作った人の権限で動く」(security definer)にして、
--   見るだけのユーザーには集計の結果(3つの数)だけを渡す。
-- =====================================================================

-- 1. 集計する関数 ---------------------------------------------------------
create function metrics.north_star_stage1_calc()
returns table (done bigint, on_sale_products int, pct numeric)
language sql
stable
security definer
set search_path = ''          -- 関数の中では、表の名前を必ず public. / metrics. つきで書く(なりすましを防ぐ)
as $$
with on_sale as (
  select distinct formula_id
  from public.formula_sale_names
  where
    sold_from <= current_date
    and (
      sold_until is null
      or sold_until >= current_date
    )
),
remaining as (
  select formula_id,
         count(*) filter (where judgment_state in ('undecided', 'hold', 'changed', 'fix')) as remaining
  from public.formula_check_board
  where amendment = (select max(amendment) from public.ifra_amendments)
  group by formula_id
),
checked as (
  select s.formula_id,
         coalesce(r.remaining, 0)     as remaining,
         -- 【Claude が足した ①】確認の結果が1行もない処方(r.formula_id が null)は、確認済みに数えない
         r.formula_id is not null and coalesce(r.remaining, 0) = 0 as is_done
  from on_sale s
  left join remaining r on r.formula_id = s.formula_id
),
denom as (
  select product_count
  from metrics.on_sale_counts
  where counted_on <= current_date
  order by counted_on desc
  limit 1
)
select count(*) filter (where is_done)                     as done,
       (select product_count from denom)               as on_sale_products,
       -- 【Claude が足した ②】分母が0のときは、0で割らずに空(null)にする
       round(100.0 * count(*) filter (where is_done)
             / nullif((select product_count from denom), 0), 1)   as pct
from checked;
$$;

revoke execute on function metrics.north_star_stage1_calc() from public;
grant execute on function metrics.north_star_stage1_calc() to looker_reader;

-- 2. Looker Studio が読むビュー ------------------------------------------
create view metrics.north_star_stage1 as
select current_date as as_of,   -- いつの時点の数か
       done,                    -- 確認を終えた、販売中の処方の数
       on_sale_products,        -- 販売中の商品の数(分母)
       pct                      -- 割合(%)
from metrics.north_star_stage1_calc();

grant select on metrics.north_star_stage1 to looker_reader;
