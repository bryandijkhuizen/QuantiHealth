-- Checks for 20261223_vitaplate_nutrition.sql. Run after the 20261221 identity-merge
-- migration and its tests, then the 20261223 migration, then this file.
do $$
declare
  u uuid := gen_random_uuid();
  failed boolean;
begin
  insert into auth.users(id) values (u);
  insert into quantivita_vitaplate_nutrition(user_id, revision, document) values (u, 1, '{"current": null, "proposals": []}');
  insert into quantivita_vitaplate_food_days(user_id, date, entries, kcal, protein_g, carbs_g, fat_g)
    values (u, '2026-12-22', '[{"id": "a", "name": "Oats"}]', 296, 10.4, 48, 5.6);

  -- One row per person per day.
  failed := false;
  begin
    insert into quantivita_vitaplate_food_days(user_id, date) values (u, '2026-12-22');
  exception when unique_violation then failed := true;
  end;
  if not failed then raise exception 'a second row for the same day must be refused'; end if;

  failed := false;
  begin
    insert into quantivita_vitaplate_food_days(user_id, date, kcal) values (u, '2026-12-23', -1);
  exception when check_violation then failed := true;
  end;
  if not failed then raise exception 'negative energy must be refused'; end if;

  -- Nutrition is Quantivita's own data: it does not make a user count as holding Progressa data.
  if not quantivita_user_is_empty(u) then raise exception 'nutrition rows must not count as Progressa data'; end if;
  if not quantivita_user_has_quantivita_data(u) then raise exception 'nutrition rows are Quantivita data'; end if;

  -- Deleting the user removes the nutrition.
  delete from auth.users where id = u;
  if exists(select 1 from quantivita_vitaplate_nutrition where user_id = u)
     or exists(select 1 from quantivita_vitaplate_food_days where user_id = u) then
    raise exception 'user delete cascade';
  end if;
end $$;
