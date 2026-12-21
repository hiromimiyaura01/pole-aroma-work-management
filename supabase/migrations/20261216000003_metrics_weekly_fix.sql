-- =====================================================================
-- 計測(R17)③ の直し:2026-11-21 10:33(日本時間)より前の保存の扱い
-- 実行方法:Supabase の SQL Editor に貼って Run(1回だけ。20261216000002 の後)
--
-- 何を直すか
--   辞書(R6)より前の保存には、行ごとの「最初に選んでおいた精油」(matched_by・initial_oil_id)の記録がない。
--   000002 はそれを「最初は不明だった」と同じに扱い、全部の行を「書き方の違い」に数えていた。
--   記録がない行は、書き方の違いかどうかも、辞書で結びついたかも分からないので、
--   書き方の違い・辞書の割合(K5)の分母から外す。数字の直し(AI の読み間違い)は今までどおり比べる。
-- 戻り値の列が増えるので、関数とビューを作り直す
-- =====================================================================

drop view metrics.reading_checks, metrics.weekly_readings, metrics.ai_error_free_streak;
drop function metrics.reading_checks_calc();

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
  n_dict_base       bigint,    -- K5 の分母:最初に選んでおいた精油の記録がある行(2026-11-21 10:33 より前の保存にはない)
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
         f.l ? 'matched_by'                                   as has_match_record,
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
         has_match_record,
         written is not null as written_line,
         (
           written is null                                                       -- 人が足した行(読み落とし)
           or (has_initial and (l ->> 'initial_amount')::numeric is distinct from (l ->> 'amount')::numeric)
           or (not has_initial and old_draft_amount is distinct from (l ->> 'amount')::numeric)
           or (has_initial and coalesce(l ->> 'initial_group', '') <> coalesce(l ->> 'note_group', ''))
           or (initial_oil_id is not null and initial_oil_id <> l ->> 'oil_id')  -- 最初に選んだ精油を変えた
         ) as ai_error,
         -- 最初に選んでおいた精油の記録がない行は、書き方の違いかどうか分からないので数えない
         (written is not null and has_match_record and initial_oil_id is null) as writing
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
  count(*) filter (where j.has_match_record and j.written_line),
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
        / nullif(sum(n_dict_base) filter (where not excluded), 0), 3)           as writing_rate,
  count(*) filter (where not excluded and n_ai_error::numeric / nullif(n_lines, 0) > 0.2)
                                                                                as n_readings_over_20pct,
  -- K5
  round(sum(n_dictionary) / nullif(sum(n_dict_base), 0), 3)                     as dictionary_rate,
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
