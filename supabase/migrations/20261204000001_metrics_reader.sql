-- =====================================================================
-- 計測(R17)の土台:Looker Studio 専用の「見るだけ」の入口
-- 実行方法:Supabase の SQL Editor に貼って Run(1回だけ)
--
-- しくみ
--   - 指標のビューは、新しい置き場所(スキーマ)metrics にまとめる
--   - Looker Studio は専用のユーザー looker_reader でつなぐ
--   - looker_reader が見られるのは metrics の中だけ。元の表(処方の配合など)は見られない
--     (metrics のビューは「作った人(postgres)の権限」で元の表を読み、集計した結果だけを見せる)
--   - metrics は、アプリの API(画面から使う入口)には出さない
--
-- パスワードはこのファイルに書かない。Run したあとで、別に設定する(手順書 3)
-- 手順書:docs/notes/2026-12-04_looker-studio-connection.md
-- =====================================================================

-- 1. 指標の置き場所 -------------------------------------------------------
create schema if not exists metrics;
revoke all on schema metrics from public;

-- 2. Looker Studio 専用のユーザー(見るだけ)--------------------------------
-- パスワードはまだ付けない(付けるまでは、ログインできない)
create role looker_reader with login;
alter role looker_reader set default_transaction_read_only = on;  -- 書きこみは一切できない
alter role looker_reader set statement_timeout = '30s';           -- 重い集計で止まり続けない

grant usage on schema metrics to looker_reader;
-- これから metrics に作るビューも、自動で「見るだけ」にする
alter default privileges in schema metrics grant select on tables to looker_reader;

-- 3. 接続テスト用のビュー -------------------------------------------------
-- 件数だけを返す(配合・精油の名前は出さない)。つながったら、この1行が見える
create view metrics.connection_test as
select
  now()                                              as checked_at,
  (select count(*) from public.formulas)             as formulas,
  (select count(*) from public.essential_oils)       as essential_oils,
  (select count(*) from public.formula_readings)     as readings;

grant select on metrics.connection_test to looker_reader;
