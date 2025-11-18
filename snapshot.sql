-- snapshot: actors_scd_type
WITH last_season_scd AS (
  SELECT * FROM actors_history_scd
  WHERE current_year = 2020
    AND slot_end = 2020
),

historical_scd AS (
  SELECT
    actor_id,
    actor,
    slot_start,
    slot_end,
    quality_class::text AS quality_class,
    is_active
  FROM actors_history_scd
  WHERE current_year = 2020
    AND slot_end < 2020
),

current_season_data AS (
  SELECT *
  FROM actors
  WHERE current_year = 2021
),

unchanged_records AS (
  SELECT
    cs.actor_id,
    cs.actor,
    cs.start_year   AS slot_start,
    cs.current_year AS slot_end,
    cs.quality_class::text AS quality_class,
    cs.is_active
  FROM current_season_data cs
  JOIN last_season_scd ls
    ON ls.actor_id = cs.actor_id
  WHERE cs.quality_class::text IS NOT DISTINCT FROM ls.quality_class::text
    AND cs.is_active IS NOT DISTINCT FROM ls.is_active
),

changed_records AS (
  -- Generates two rows per actor: 
  -- 1) closing of the previous streak (from last_season_scd) 
  -- 2) new streak (from current_season_data)
  SELECT
    cs.actor_id,
    cs.actor,
    UNNEST(ARRAY[
      ROW(
        ls.quality_class::quality_class,
        ls.is_active::boolean,
        ls.slot_start::integer,
        ls.slot_end::integer
      )::actors_scd_type,
      ROW(
        cs.quality_class::quality_class,
        cs.is_active::boolean,
        cs.current_year::integer,
        cs.current_year::integer
      )::actors_scd_type
    ]) AS records
  FROM current_season_data cs
  LEFT JOIN last_season_scd ls
    ON ls.actor_id = cs.actor_id
  WHERE cs.quality_class::text IS DISTINCT FROM COALESCE(ls.quality_class::text, '')
     OR cs.is_active IS DISTINCT FROM ls.is_active
),

unnested_changed_records AS (
  -- We expand the already-typed composite actors_scd_type
  SELECT
    cr.actor_id,
    cr.actor,
    (cr.records).slot_start  AS slot_start,
    (cr.records).slot_end    AS slot_end,
    (cr.records).quality_class::text AS quality_class,
    (cr.records).is_active   AS is_active
  FROM changed_records cr
),

new_records AS (
  SELECT
    cs.actor_id,
    cs.actor,
    cs.start_year   AS slot_start,
    cs.current_year AS slot_end,
    cs.quality_class::text AS quality_class,
    cs.is_active
  FROM current_season_data cs
  LEFT JOIN last_season_scd ls
    ON ls.actor_id = cs.actor_id
  WHERE ls.actor_id IS NULL
)

-- All branches return: actor_id, actor, slot_start INT, slot_end INT, quality_class text, is_active boolean
SELECT actor_id, actor, slot_start, slot_end, quality_class, is_active FROM historical_scd
UNION ALL
SELECT actor_id, actor, slot_start, slot_end, quality_class, is_active FROM unchanged_records
UNION ALL
SELECT actor_id, actor, slot_start, slot_end, quality_class, is_active FROM unnested_changed_records
UNION ALL
SELECT actor_id, actor, slot_start, slot_end, quality_class, is_active FROM new_records
ORDER BY actor_id, slot_start;