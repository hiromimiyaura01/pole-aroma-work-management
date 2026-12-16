-- =====================================================================
-- 計測(R17)③:週1回の指標(K3・K4・K5・K9)
-- 実行方法:Supabase の SQL Editor に貼って Run(1回だけ)
-- 数え方:docs/notes/2026-12-16_r17-metrics-design.md、decision-log 2026-12-16
--
-- 材料:写真の読み取りの記録 formula_readings(保存したものだけ)
--   draft       = AI の下書き(そのまま)
--   final_lines = 人が確認・修正して保存した配合行。行ごとに、最初に画面に出した値も残している
--                 initial_oil_id(最初に選んでおいた精油)・matched_by(その理由:辞書/名前/なし)
--                 initial_amount・initial_group(最初に入れておいた数字・グループ。2026-12-16 から)
--
-- K3 の分け方(1行ずつ)
--   AI の読み間違い:数字が違う/グループが違う/最初に選んでおいた精油を人が変えた/人が足した行(読み落とし)
--   書き方の違い  :精油が「不明」だった行(辞書にも名前にも当たらなかった)で、人が精油を選んだ。ほかは直していない
--   直していない  :上のどちらでもない
--   両方にあたる行は「AI の読み間違い」に数える。人が消した行は数えない(Evals と同じ)
--   ※ 2026-12-16 より前の保存は initial_amount・initial_group がない。
--     数字は、下書きの中から「ノートでの書き方が同じ行」を探して比べる。グループは比べない
--   ※ 保存のときに処方を調整した読み取り(eval_excluded)は、直した行が AI の誤りとは限らないので K3・K4 から外す
--
-- 権限:北極星と同じく、集計は「作った人の権限で動く関数」で行い、Looker Studio には集計の結果だけを渡す
-- =====================================================================

-- 1. 名前と数字をならす(アプリの normalizeName・parseAmount と同じ考え方)-------------
create function metrics.normalize_name(s text)
returns text
language sql
immutable
set search_path = ''
as $$
  select regexp_replace(lower(normalize(coalesce(s, ''), NFKC)),
                        '[\s.・、。,_\-{}()\[\]「」『』【】〔〕<>|]', '', 'g')
$$;

create function metrics.parse_amount(s text)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case
    when replace(btrim(normalize(coalesce(s, ''), NFKC)), ',', '.') ~ '^\d+(\.\d+)?$'
      then nullif(replace(btrim(normalize(s, NFKC)), ',', '.')::numeric, 0)
  end
$$;

-- 2. 読み取り1回ごとの集計(K3・K4・K5・K9 の元)---------------------------------
create function metrics.reading_checks_calc()
returns table (
  reading_id        uuid,
  saved_at          timestamptz,
  formula_id        text,
  model             text,
  excluded          boolean,   -- 保存のときに処方を調整した(K3・K4 から外す)
  n_lines           bigint,    -- 保存した行
  n_ai_error        bigint,    -- K3:AI の読み間違い
  n_writing         bigint,    -- K3:書き方の違い
  n_dictionary      bigint,    -- K5:辞書で自動で結びついた行
  duration_ms       int,       -- K9:Claude API の応答にかかった時間
  cost_yen          numeric    -- K9:費用の目安(1ドル150円)
)
language sql
stable
security definer
set search_path = ''
as $$
with r as (
  select fr.id, fr.saved_at, fr.saved_formula_id, fr.model, fr.eval_excluded,
         fr.final_lines, fr.draft, coalesce(fr.picked_index, 0) as picked_index,
         fr.duration_ms, fr.input_tokens, fr.output_tokens
  from public.formula_readings fr
  where fr.status = 'saved' and fr.final_lines is not null
),
lines as (
  select r.id as reading_id,
         f.l,
         nullif(f.l ->> 'written', '')                        as written,
         f.l ? 'initial_amount'                               as has_initial,
         nullif(f.l ->> 'initial_oil_id', '')                 as initial_oil_id,
         -- 2026-12-16 より前の保存:下書きの中から、書き方が同じ行の数字を探す
         (select metrics.parse_amount(d ->> 'amount')
            from jsonb_array_elements(r.draft -> 'formulas' -> r.picked_index -> 'lines') d
           where metrics.normalize_name(d ->> 'name') = metrics.normalize_name(f.l ->> 'written')
           limit 1)                                           as old_draft_amount
  from r
  cross join lateral jsonb_array_elements(r.final_lines) as f(l)
),
judged as (
  select reading_id,
         l ->> 'matched_by' = 'dictionary' as by_dictionary,
         (
           written is null                                                       -- 人が足した行(読み落とし)
           or (has_initial and (l ->> 'initial_amount')::numeric is distinct from (l ->> 'amount')::numeric)
           or (not has_initial and old_draft_amount is distinct from (l ->> 'amount')::numeric)
           or (has_initial and coalesce(l ->> 'initial_group', '') <> coalesce(l ->> 'note_group', ''))
           or (initial_oil_id is not null and initial_oil_id <> l ->> 'oil_id')  -- 最初に選んだ精油を変えた
         ) as ai_error,
         (written is not null and initial_oil_id is null) as writing
  from lines
)
select
  r.id,
  r.saved_at,
  r.saved_formula_id,
  r.model,
  r.eval_excluded,
  count(j.*),
  count(*) filter (where j.ai_error),
  count(*) filter (where j.writing and not j.ai_error),
  count(*) filter (where j.by_dictionary),
  r.duration_ms,
  -- 料金表(1M トークンあたり。確認日 2026-11-21。decision-log 2026-11-21 の前提 6)。請求額ではなく目安
  round((coalesce(r.input_tokens, 0) * case
           when r.model like '%opus%'   then 4    when r.model like '%sonnet%' then 2
           when r.model like '%haiku%'  then 0.10 end
       + coalesce(r.output_tokens, 0) * case
           when r.model like '%opus%'   then 20   when r.model like '%sonnet%' then 10
           when r.model like '%haiku%'  then 0.50 end) / 1000000 * 150, 2)
from r
left join judged j on j.reading_id = r.id
group by r.id, r.saved_at, r.saved_formula_id, r.model, r.eval_excluded,
         r.duration_ms, r.input_tokens, r.output_tokens;
$$;

revoke execute on function metrics.reading_checks_calc() from public;
grant execute on function metrics.reading_checks_calc() to looker_reader;

-- 3. Looker Studio が読むビュー ------------------------------------------------

-- 読み取り1回ごと(どの読み取りで直したかを見る)
create view metrics.reading_checks as
select *,
       round(n_ai_error::numeric / nullif(n_lines, 0), 3) as ai_error_rate   -- 1処方あたりの K3(0.2 を超えたら注意)
from metrics.reading_checks_calc();

-- 週ごと(K3・K5・K9)。週は月曜はじまり(日本時間)
create view metrics.weekly_readings as
select
  date_trunc('week', saved_at at time zone 'Asia/Tokyo')::date                  as week_start,
  count(*)                                                                      as n_readings,
  -- K3(保存のときに処方を調整した読み取りは除く)
  sum(n_lines)      filter (where not excluded)                                 as n_lines,
  sum(n_ai_error)   filter (where not excluded)                                 as n_ai_error,
  round(sum(n_ai_error) filter (where not excluded)
        / nullif(sum(n_lines) filter (where not excluded), 0), 3)               as ai_error_rate,
  sum(n_writing)    filter (where not excluded)                                 as n_writing,
  round(sum(n_writing) filter (where not excluded)
        / nullif(sum(n_lines) filter (where not excluded), 0), 3)               as writing_rate,
  count(*) filter (where not excluded and n_ai_error::numeric / nullif(n_lines, 0) > 0.2)
                                                                                as n_readings_over_20pct,
  -- K5
  round(sum(n_dictionary) / nullif(sum(n_lines), 0), 3)                         as dictionary_rate,
  -- K9
  round(avg(duration_ms) / 1000.0, 1)                                           as avg_read_sec,
  round(avg(cost_yen), 1)                                                       as avg_cost_yen
from metrics.reading_checks_calc()
group by 1;

-- K4:AI の読み間違いが0の読み取りが、いちばん新しいものから何回続いているか
--   連続10回で0なら、1回ていねいに見直す(09 の案)。確認が形だけになっていないかのサイン
create view metrics.ai_error_free_streak as
with ordered as (
  select n_ai_error, saved_at,
         row_number() over (order by saved_at desc) as rn
  from metrics.reading_checks_calc()
  where not excluded
)
select
  coalesce(min(rn) filter (where n_ai_error > 0) - 1, count(*)) as streak,
  count(*)                                                      as n_readings,
  max(saved_at)                                                 as last_saved_at
from ordered;

grant select on metrics.reading_checks, metrics.weekly_readings, metrics.ai_error_free_streak to looker_reader;
