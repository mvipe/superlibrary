-- =====================================================================
-- SuperLibrary — Member Portal, part 4
--
-- Run AFTER the v1, v2 and v3 scripts. Additive and safe to re-run.
--
-- Adds the two switches behind Manage Slider: whether the built-in
-- SuperLibrary slides show, and whether the library's own ones do.
-- =====================================================================

alter table libraries add column if not exists slider_default boolean not null default true;
alter table libraries add column if not exists slider_custom  boolean not null default true;

-- Members already read their own library row (policy "member reads own
-- library" from part 1), so no new policy is needed here.
