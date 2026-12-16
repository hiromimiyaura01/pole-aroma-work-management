-- =====================================================================
-- 「Annex になし」の精油への判断(R17 の②。decision-log 2026-12-04・12-16)
-- 実行方法:Supabase の SQL Editor に貼って Run(1回だけ)
--
-- 流れ
--   1. 精油の画面で「Annex になし として記録する」(Annex を探したが、なかった)→ 今までどおり「未確認」
--   2. ひろみが別の資料で調べて、「上限なしで使ってよい」と判断を記録する(理由は必須・資料は任意)
--   3. 判断を記録した精油は、処方の確認で「未確認」に出なくなる
--
-- - 判断は、Annex との結びつき(改正ごとの記録 oil_annex_links)の横に置く。
--   IFRA の改正のときは、結びつきと一緒に判断し直す(手作業。decision-log 2026-12-16)
-- - 結びつきを記録し直す・外すと、判断も消える(何に対する判断か、が変わるため)
-- - 名前は「何についての判断か」が読んで分かるものにした(fix・changed の受け取り方の違いの反省。learning-log 2026-12-09)
-- =====================================================================

-- 1. 判断の列 -------------------------------------------------------------
alter table public.oil_annex_links
  add column none_decision_reason  text,          -- 判断の理由(必須)
  add column none_decision_source  text,          -- 見た資料(任意。例:購入先の成分分析表、文献)
  add column none_decided_at       timestamptz,   -- 判断した日時(空=まだ判断していない)
  add constraint oil_annex_links_none_decision_check check (
    none_decided_at is null
    or (match_type = 'none' and nullif(btrim(none_decision_reason), '') is not null)
  );

-- 2. 精油の一覧・画面用のビューに、判断を足す ---------------------------------
-- 精油の表にあとから列(submission_token)が足されているので、作り直す(消して作る)。権限も付け直す
drop view public.essential_oil_status;
create view public.essential_oil_status
with (security_invoker = true) as
select
  o.*,
  a.match_type                   as annex_match,
  a.ncs_name                     as annex_ncs_name,
  a.iso_category                 as annex_iso_category,
  a.reason                       as annex_reason,
  (select count(*) from public.oil_standard_links s
    where s.oil_id = o.id and s.amendment = 51) as standard_link_count,
  a.none_decision_reason,
  a.none_decision_source,
  a.none_decided_at
from public.essential_oils o
left join public.oil_annex_links a on a.oil_id = o.id and a.amendment = 51;

grant select on public.essential_oil_status to authenticated;

-- 3. 確認の結果:判断した「Annex になし」の精油を、未確認から外す ---------------
-- 中身は 20261114000003 の formula_check_items と同じ。変えたのは (3) 未確認の精油 の where だけ
create or replace view public.formula_check_items
with (security_invoker = true) as
with std as (
  select
    c.formula_id,
    c.amendment,
    c.standard_key,
    sum(c.contribution_pct)                       as total_pct,
    coalesce(bool_or(c.match_type = 'approx'), false) as has_approx,
    jsonb_agg(jsonb_build_object(
      'oil_id',           c.oil_id,
      'oil_name',         c.oil_name,
      'oil_conc_pct',     c.oil_conc_pct,
      'source',           c.source,
      'match_type',       c.match_type,
      'ncs_name',         c.ncs_name,
      'iso_category',     c.iso_category,
      'match_reason',     c.match_reason,
      'constituent_name', c.constituent_name,
      'annex_pct',        c.annex_pct,
      'contribution_pct', c.contribution_pct
    ) order by c.contribution_pct desc, c.oil_name) as contributors
  from public.formula_check_contributions c
  where c.standard_key is not null and c.contribution_pct is not null
  group by c.formula_id, c.amendment, c.standard_key
),
std_limit as (
  select
    std.*,
    e.standard_name,
    e.intrinsic_property,
    e.effective_kind,
    e.effective_pct,
    e.still_needs_review,
    e.treatment,
    case when e.effective_kind = 'limit' and e.effective_pct > 0
         then std.total_pct / e.effective_pct end as ratio
  from std
  join public.ifra_limits_11b_effective e
    on e.amendment = std.amendment and e.standard_key = std.standard_key
),
items as (
  -- (1) 基準ごと
  select
    formula_id, amendment,
    'standard'::text                as item_type,
    standard_key                    as item_key,
    standard_name                   as item_name,
    intrinsic_property,
    total_pct,
    case when effective_kind = 'limit' then effective_pct end as limit_pct,
    ratio,
    case
      when still_needs_review
        or effective_kind in ('see_notebox', 'annotated', 'sum_group') then 'needs_review'
      when effective_kind = 'prohibited'                              then 'red'
      when effective_kind = 'limit' and effective_pct = 0             then 'red'
      when effective_kind = 'limit' and ratio > 1                     then 'yellow'
      when effective_kind = 'limit' and ratio >= 0.8                  then 'near'
      else 'ok'
    end                             as level,
    has_approx,
    contributors,
    treatment                       as note
  from std_limit

  union all
  -- (2) 足し算で見るグループ:「使用量 ÷ 上限」の合計が 1(=100%)を超えないか
  select
    s.formula_id, s.amendment,
    'sum_group',
    g.group_key,
    g.group_name,
    null,
    null,
    null,
    sum(s.ratio),
    case when sum(s.ratio) > 1 then 'yellow' when sum(s.ratio) >= 0.8 then 'near' else 'ok' end,
    bool_or(s.has_approx),
    jsonb_agg(jsonb_build_object(
      'standard_key',  s.standard_key,
      'standard_name', s.standard_name,
      'total_pct',     s.total_pct,
      'limit_pct',     s.effective_pct,
      'ratio',         s.ratio
    ) order by s.ratio desc),
    '出典:' || min(g.source)
  from std_limit s
  join public.ifra_sum_groups g
    on g.amendment = s.amendment and g.standard_key = s.standard_key
  where s.ratio is not null
  group by s.formula_id, s.amendment, g.group_key, g.group_name
  having count(*) >= 2

  union all
  -- (3) 未確認の精油
  select
    fo.formula_id, am.amendment,
    'oil',
    fo.oil_id::text,
    fo.oil_name,
    null,
    fo.conc_pct,
    null,
    null,
    'unconfirmed',
    false,
    jsonb_build_array(jsonb_build_object(
      'oil_id', fo.oil_id, 'oil_name', fo.oil_name,
      'oil_conc_pct', fo.conc_pct, 'oil_share', fo.oil_share)),
    case
      when l.oil_id is null        then 'Annex との結びつきが未設定'
      when l.match_type = 'none'   then 'Annex になし' || coalesce('(' || l.reason || ')', '')
      else '結びつけた Annex の精油(' || l.ncs_name || ')が、この改正の Annex に見つからない'
    end
  from public.formula_oil_concentrations fo
  cross join public.ifra_amendments am
  left join public.oil_annex_links l
    on l.oil_id = fo.oil_id and l.amendment = am.amendment
  where l.oil_id is null
     -- 【2026-12-16 変更】Annex になし でも、ひろみが「上限なしで使ってよい」と判断した精油は、未確認にしない
     or (l.match_type = 'none' and l.none_decided_at is null)
     or (l.match_type <> 'none' and not exists (
          select 1 from public.ifra_annex_constituents a
          where a.amendment = l.amendment and a.ncs_name = l.ncs_name
            and a.iso_category is not distinct from l.iso_category))

  union all
  -- (4) Annex の値を人が確かめる必要がある成分
  select
    c.formula_id, c.amendment,
    'annex_value',
    c.oil_id::text || ':' || c.constituent_cas,
    c.constituent_name,
    null,
    null,
    null,
    null,
    'needs_review',
    c.match_type = 'approx',
    jsonb_build_array(jsonb_build_object(
      'oil_id', c.oil_id, 'oil_name', c.oil_name, 'oil_conc_pct', c.oil_conc_pct,
      'match_type', c.match_type, 'ncs_name', c.ncs_name, 'iso_category', c.iso_category,
      'constituent_name', c.constituent_name, 'annex_pct', c.annex_pct)),
    case when c.standard_key is null
         then 'この成分(CAS ' || c.constituent_cas || ')が、どの基準にも結びついていない'
         else 'Annex の含有率の値が読めない' end
  from public.formula_check_contributions c
  where c.source = 'annex' and c.needs_review
)
select
  i.*,
  case i.level
    when 'red' then 1 when 'yellow' then 2 when 'near' then 3
    when 'unconfirmed' then 4 when 'needs_review' then 5 else 9
  end as level_order
from items i
join public.formulas f on f.id = i.formula_id
join public.products p on p.product_key = f.product_key
where p.ifra_category = '11B';
