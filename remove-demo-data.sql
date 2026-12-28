-- ============================================================
-- REMOVE DEMO DATA — deletes everything seed-demo-data.sql created.
-- Run in: Supabase Dashboard → SQL Editor → New query → Run
--
-- Only rows tagged is_demo = true (plus any sale of a demo product, which
-- must go first because sales.product_id is ON DELETE RESTRICT).
-- Your real products, sales, and reports are not touched.
-- ============================================================
delete from missed_sales where is_demo;
delete from sales where is_demo or product_id in (select id from products where is_demo);
delete from products where is_demo;
