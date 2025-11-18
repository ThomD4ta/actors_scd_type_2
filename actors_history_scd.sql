-- Step 6. Create an SCD table actors_history_scd 
-- Add an SCD for quality_class based on the films each actor participates in

-- 1) Unnest films; protect against films IS NULL
WITH unnested_raw AS (
  SELECT
    a.actor,
    a.actor_id,
	-- We DO NOT use a.is_active here as year-level is_active. We omit it due to indicator/streak logic issues in the snapshot
	f AS film_info,
    (f).film    AS film_title,
    (f).votes   AS votes,
    (f).rating  AS rating,
    (f).film_id AS film_id,
    (f).year    AS film_year
  FROM actors a
  CROSS JOIN LATERAL unnest(COALESCE(a.films, ARRAY[]::film_info[])) AS f
),

-- 2) Deduplicate by actor + film_id keeping a deterministic order by film_year, film_title
unnested_actors AS (
  SELECT DISTINCT ON (actor_id, film_id)
    actor,
    actor_id,
    film_info,
    film_title,
    votes,
    rating,
    film_id,
    film_year
  FROM unnested_raw
  ORDER BY actor_id, film_id, film_year, film_title
),

-- 3) Aggregate by actor + year (if multiple films in a year, aggregate them)
per_actor_year AS (
  SELECT
    actor_id,
    MIN(actor)                  AS actor,
    film_year                   AS year,
    COUNT(*)                    AS films_count,
    AVG(rating)                 AS avg_rating_year,
    SUM(COALESCE(rating,0))     AS sum_rating_year
  FROM unnested_actors
  GROUP BY actor_id, film_year
),

-- 4) Calculate cumulative average rating per actor ordered by year
per_actor_year_cumulative AS (
  SELECT
    pay.*,
    ROUND(
      AVG(COALESCE(avg_rating_year, NULL)) OVER (
        PARTITION BY actor_id
        ORDER BY year
      )
    ::numeric, 2) AS avg_rating_to_date
  FROM per_actor_year pay
),

-- 5) Debut per actor (minimum year in unnested)
actor_debut AS (
  SELECT actor_id, MIN(year) AS debut_year, MIN(actor) AS actor
  FROM per_actor_year
  GROUP BY actor_id
),

-- 6) Generate all years per actor from debut up to 2021
actor_years AS (
  SELECT ad.actor_id, ad.actor, gs AS year
  FROM actor_debut ad
  CROSS JOIN LATERAL generate_series(ad.debut_year, 2021) AS gs
),

-- 7) Join the series of years with the year-level aggregates (left join to include years without films)
agg_by_actor_year AS (
  SELECT
    ay.actor_id,
    ay.actor,
    ay.year,
    pay.films_count,
    pay.avg_rating_year,
    pay.avg_rating_to_date,
    (pay.films_count IS NOT NULL AND pay.films_count > 0) AS has_film_this_year
  FROM actor_years ay
  LEFT JOIN per_actor_year_cumulative pay
    ON pay.actor_id = ay.actor_id AND pay.year = ay.year
),

-- 8) Derive quality_class (actor-level) and is_active per year
with_class AS (
  SELECT
    agg.*,
	-- quality_class derivada a partir del avg acumulado
    CASE
      WHEN agg.avg_rating_to_date > 8 THEN 'star'
      WHEN agg.avg_rating_to_date > 7 THEN 'good'
      WHEN agg.avg_rating_to_date > 6 THEN 'average'
      ELSE 'bad'
    END::quality_class AS quality_class,
    (agg.has_film_this_year) AS is_active
  FROM agg_by_actor_year agg
),

-- 9) Previous values to detect year-over-year changes
with_previous AS (
  SELECT
    wc.*,
    LAG(wc.quality_class, 1) OVER (PARTITION BY wc.actor_id ORDER BY wc.year)      AS previous_quality_class,
    LAG(wc.is_active, 1)       OVER (PARTITION BY wc.actor_id ORDER BY wc.year)      AS previous_is_active
  FROM with_class wc
),

-- 10) NULL-safe change indicator
with_indicators AS (
  SELECT
    wp.*,
    CASE
      WHEN wp.quality_class IS DISTINCT FROM wp.previous_quality_class THEN 1
      WHEN wp.is_active IS DISTINCT FROM wp.previous_is_active THEN 1
      ELSE 0
    END AS change_indicator
  FROM with_previous wp
),

-- 11) Streak identifier by accumulating changes
with_streaks AS (
  SELECT
    wi.*,
    SUM(wi.change_indicator) OVER (PARTITION BY wi.actor_id ORDER BY wi.year ROWS UNBOUNDED PRECEDING) AS streak_identifier
  FROM with_indicators wi
),

-- 12) Collapse by streak: one record per actor + streak (slot) 
-- A: collapse by streak (slot) -> produces any_active_in_slot
slots AS (
  SELECT
    actor_id,
    actor,
    MIN(year)                         AS slot_start,
    MAX(year)                         AS slot_end,
    MAX(quality_class)                AS quality_class, 			-- mismo valor dentro del slot
    MIN(previous_quality_class)       AS previous_quality_class,    -- constante dentro del slot
    BOOL_OR(is_active)                AS any_active_in_slot,		-- true si algún año del slot tuvo film
	COUNT(*)                          AS years_in_slot,

    streak_identifier
  FROM with_streaks
  GROUP BY actor_id, actor, streak_identifier
),

-- B: now we calculate previous_is_active correctly as the any_active_in_slot of the previous slot
slots_with_prev AS (
  SELECT
    s.*,
    LAG(s.any_active_in_slot) OVER (PARTITION BY s.actor_id ORDER BY s.slot_start) AS previous_is_active
  FROM slots s
)

SELECT
  actor_id,
  actor,
  slot_start,
  slot_end,
  years_in_slot,
  quality_class,
  previous_quality_class,
  any_active_in_slot    AS is_active,           -- flag del slot actual
  previous_is_active,                            -- flag del slot anterior (correcto)
  streak_identifier,
  2021 AS current_year
FROM slots_with_prev
ORDER BY actor_id, slot_start;

-- Choose a representative film_id for the slot: the film at slot_end (if multiple choose MIN(film_id) for determinism)
slot_film AS (
  SELECT DISTINCT ON (s.actor_id, s.slot_start)
    s.actor_id,
    s.slot_start,
    ua.film_id
  FROM slots_with_prev s
  LEFT JOIN unnested_actors ua
    ON ua.actor_id = s.actor_id AND ua.film_year = s.slot_end
  ORDER BY s.actor_id, s.slot_start, ua.film_id
)

INSERT INTO actors_history_scd (
  actor,
  actor_id,
  slot_start,
  slot_end,
  quality_class,
  is_active,
  current_year
)
SELECT
  s.actor,
  s.actor_id,
  -- sf.film_id,                     -- puede ser NULL si no hay film en slot_end
  s.slot_start,
  s.slot_end,
  s.quality_class::quality_class, -- casteo si tu type está definido
  s.any_active_in_slot,
  2020 AS current_year                             -- pipeline current year (hardcode; o usa parámetro)
FROM slots_with_prev s
LEFT JOIN slot_film sf
  ON sf.actor_id = s.actor_id AND sf.slot_start = s.slot_start
;