-- Rows in the 20261207 (v1) shape, so the hard-link migration's data conversion is exercised.
-- Run after 20261207_quantivita_shared_db.sql and before 20261220_quantivita_hard_link.sql.
insert into auth.users values ('00000000-0000-0000-0000-00000000000a');
insert into quantivita_accounts(id, progressa_user_id) values
  ('qv_linked', '00000000-0000-0000-0000-00000000000a'),
  ('qv_unlinked', null);
insert into health_daily_entries(quantivita_account_id, date, steps, hrv_ms, sleep_minutes) values
  ('qv_linked', '2026-12-01', 9000, 55.5, 420),
  ('qv_unlinked', '2026-12-01', 1234, null, null);
insert into quantivita_integrations(quantivita_account_id, provider, access_token_encrypted, metadata) values
  ('qv_linked', 'strava', 'iv.tag.ct', '{"athleteId": 42}'),
  ('qv_unlinked', 'strava', 'iv.tag.other', '{}');
insert into workouts(id, user_id, quantivita_account_id, quantivita_workout_id, source) values
  ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-00000000000a', 'qv_linked', 'HK-1', 'healthkit');
