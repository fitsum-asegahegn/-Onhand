-- ============================================================
-- DEMO DATA — 60 days of realistic fake sales for testing Onhand
-- Run in: Supabase Dashboard → SQL Editor → New query → Run
--
-- WHAT IT DOES: adds 10 clearly-labelled "(demo)" products with ~60 days
-- of backdated sales (weekend peaks, mild growth, random noise), plus a
-- few "customer asked for X" reports. Every row is tagged is_demo = true,
-- so remove-demo-data.sql can wipe it without touching anything real.
--
-- SAFE TO RE-RUN: it deletes its own previous demo rows first.
-- It attaches the data to the FIRST owner profile it finds. If you have
-- more than one owner account, edit the "order by created_at limit 1" line.
-- ============================================================

alter table products     add column if not exists is_demo boolean not null default false;
alter table sales        add column if not exists is_demo boolean not null default false;
alter table missed_sales add column if not exists is_demo boolean not null default false;

do $$
declare
  v_owner uuid;
  v_days  int  := 60;
  v_today date := (now() at time zone 'Africa/Addis_Ababa')::date;
  p       record;
  v_pid   uuid;
  d       int;
  day0    date;
  lam     numeric;
  wk      numeric;
  n       int;
  i       int;
  ts      timestamptz;
  v_sales int := 0;
begin
  select id into v_owner from profiles where role = 'owner' order by created_at limit 1;
  if v_owner is null then
    raise exception 'No owner profile found — sign up as a shop owner in the app first.';
  end if;

  -- idempotent: clear any earlier demo run
  delete from missed_sales where is_demo and owner_id = v_owner;
  delete from sales        where owner_id = v_owner and (is_demo or product_id in (select id from products where is_demo));
  delete from products     where is_demo and owner_id = v_owner;

  -- Stock is set explicitly below, so stop the sale trigger from
  -- decrementing it 3,000+ times while we backfill history.
  alter table sales disable trigger on_sale_decrement_stock;

  for p in
    select * from (values
      --  name               unit     cost  price daily maxq stock thr barcode
      ('Sugar (demo)',        'kg',     105,  120,   6.0,  3,   14,  10, 'DEMO0001'),
      ('Cooking oil 1L (demo)','litre', 190,  215,   4.0,  2,   10,   6, 'DEMO0002'),
      ('Teff flour 5kg (demo)','pack',  520,  580,   3.0,  2,   14,   5, 'DEMO0003'),
      ('Coffee 250g (demo)',  'pack',   140,  170,   1.5,  2,    8,   4, 'DEMO0004'),
      ('Eggs (demo)',         'piece',   11,   15,  18.0,  6,  140,  30, 'DEMO0005'),
      ('Bread (demo)',        'piece',   38,   45,  25.0,  5,  260,  40, 'DEMO0006'),
      ('Bottled water (demo)','piece',   14,   20,  20.0,  4,  400,  60, 'DEMO0007'),
      ('Bar soap (demo)',     'piece',   20,   28,   5.0,  2,   90,  15, 'DEMO0008'),
      ('Salt 1kg (demo)',     'pack',    28,   38,   2.0,  2,   35,   8, 'DEMO0009'),
      ('Bubble gum (demo)',   'piece',  1.5,    3,  30.0,  6,  600, 100, 'DEMO0010')
    ) as t(name, unit, cost, price, daily, maxq, stock, thr, barcode)
  loop
    insert into products
      (owner_id, name, unit, cost_price, selling_price, barcode,
       current_stock, low_stock_threshold, is_demo, created_at)
    values
      (v_owner, p.name, p.unit, p.cost, p.price, p.barcode,
       p.stock, p.thr, true, now() - make_interval(days => v_days))
    returning id into v_pid;

    for d in 0 .. v_days - 1 loop
      day0 := v_today - d;
      -- Fri/Sat busier, Sun quieter; ~18% growth across the 60 days
      wk  := case extract(dow from day0)::int when 6 then 1.3 when 5 then 1.15 when 0 then 0.8 else 1.0 end;
      lam := p.daily * wk * (1 + 0.003 * (v_days - d));
      -- number of separate sales that day: mean = lam / avg qty, with noise
      n := greatest(0, round(
             lam / ((1 + p.maxq) / 2.0)
             + (random() + random() + random() - 1.5) * sqrt(lam / ((1 + p.maxq) / 2.0)) * 2.0
           ))::int;

      for i in 1 .. n loop
        -- shop open 08:00–20:00 Addis time
        ts := (day0::timestamp + interval '8 hours' + random() * interval '12 hours')
              at time zone 'Africa/Addis_Ababa';
        continue when ts > now();       -- nothing in the future (today is partial)
        insert into sales
          (owner_id, product_id, sold_by, quantity,
           unit_price_at_sale, cost_price_at_sale, sold_at, is_demo)
        values
          (v_owner, v_pid, v_owner, 1 + floor(random() * p.maxq),
           p.price, p.cost, ts, true);
        v_sales := v_sales + 1;
      end loop;
    end loop;
  end loop;

  alter table sales enable trigger on_sale_decrement_stock;

  -- "What Customers Wanted" examples
  insert into missed_sales (owner_id, product_name_free_text, reported_by, created_at, is_demo)
  select v_owner, m.name, v_owner, now() - (random() * 30) * interval '1 day', true
  from (values ('Teff flour 10kg', 4), ('Milk 1L', 3), ('Pasta', 2),
               ('Cooking oil 5L', 2), ('Tomato paste', 1)) as m(name, cnt),
       generate_series(1, 5) g
  where g <= m.cnt;

  raise notice 'Demo data created: % sales rows across 10 products.', v_sales;
end $$;
